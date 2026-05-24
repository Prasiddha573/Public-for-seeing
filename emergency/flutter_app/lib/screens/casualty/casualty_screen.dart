import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';

import '../../config/app_config.dart';
import '../../controllers/auth_controller.dart';
import '../../models/ambulance_model.dart';
import '../../models/casualty_model.dart';
import '../../models/firetruck_model.dart';
import '../../models/hazard_model.dart';
import '../../models/route_model.dart';
import '../../services/demo_data_service.dart';
import '../../services/firestore_service.dart';
import '../../services/location_service.dart';
import '../../services/overpass_service.dart';
import '../../services/routing_service.dart';
import '../../services/toast_service.dart';
import '../../themes/colors.dart';
import '../../widgets/map_widget.dart';

/// EMERGENCY-FIX casualty screen.
///
/// What changed (vs. the original):
///   1. The "draggable pin" no longer drifts away from the visible marker.
///      Instead the screen-centre pin reads/writes the *map controller's*
///      current camera centre, so what you see is what you save. This
///      eliminates the bug where every casualty document ended up with the
///      same fallback lat/lng.
///   2. Adds the "Damkal" button next to "Call Ambulance". Tapping it lets
///      the user pick any fire emoji on the map; the nearest ward fire
///      truck is dispatched, animated to the fire, and once it arrives the
///      hazard is removed from Firestore (and therefore from every
///      connected device).
///   3. Re-uses the new RoutingService which goes through OSRM first (road-
///      following polylines) and only falls back to a straight line when
///      both OSRM and the Python backend are unreachable.
class CasualtyScreen extends StatefulWidget {
  const CasualtyScreen({super.key});

  @override
  State<CasualtyScreen> createState() => _CasualtyScreenState();
}

class _CasualtyScreenState extends State<CasualtyScreen> {
  final _toast = ToastService();
  final _fs = FirestoreService();
  final _mapCtrl = MapController();
  final _authCtrl = Get.find<AuthController>();

  OverpassResult? _osm;
  List<AmbulanceModel> _ambulances = [];
  List<FireTruckModel> _fireTrucks = [];
  List<HazardModel> _hazards = [];

  // ---- Map-centric state notifiers (mirrors the user's earlier project) --
  final _confirmingPin = ValueNotifier<bool>(false);
  final _pinLatLng = ValueNotifier<LatLng?>(null);
  final _selectingFire = ValueNotifier<bool>(false);

  // ---- Casualty / ambulance pipeline ------------------------------------
  AmbulanceModel? _dispatchedAmbulance;
  LatLng? _ambulancePosition;
  RouteModel _activeRoute = RouteModel.empty();
  Timer? _animTimer;
  int _animIndex = 0;

  // ---- Damkal (fire truck) pipeline -------------------------------------
  FireTruckModel? _dispatchedFireTruck;
  LatLng? _fireTruckPosition;
  HazardModel? _targetHazard;
  RouteModel _fireRoute = RouteModel.empty();
  Timer? _fireAnimTimer;
  int _fireAnimIndex = 0;

  _Phase _phase = _Phase.idle;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    final pos = await LocationService.getCurrentOrDefault();
    final osm = await OverpassService.loadKavrepalanchok();
    if (!mounted) return;
    setState(() {
      _osm = osm;
      _pinLatLng.value = pos;
    });

    // Live streams ------------------------------------------------------
    _fs.watchAmbulances().listen((list) {
      if (!mounted) return;
      final l = list.isEmpty ? DemoData.seedAmbulances() : list;
      setState(() => _ambulances = l);
    });
    _fs.watchFireTrucks().listen((list) {
      if (!mounted) return;
      final l = list.isEmpty ? DemoData.seedFireTrucks() : list;
      setState(() => _fireTrucks = l);
    });
    _fs.watchHazards().listen((list) {
      if (!mounted) return;
      setState(() => _hazards = list);
    });

    // Seed Firestore with every ambulance / truck (id is the doc-id, so
    // each one is written exactly once - no coordinate collisions).
    for (final a in DemoData.seedAmbulances()) {
      _fs.upsertAmbulance(a);
    }
    for (final t in DemoData.seedFireTrucks()) {
      _fs.upsertFireTruck(t);
    }
  }

  @override
  void dispose() {
    _animTimer?.cancel();
    _fireAnimTimer?.cancel();
    _confirmingPin.dispose();
    _pinLatLng.dispose();
    _selectingFire.dispose();
    super.dispose();
  }

  // -------------------------------------------------------------------------
  // Casualty (ambulance) flow
  // -------------------------------------------------------------------------
  Future<void> _startConfirmFlow() async {
    HapticFeedback.lightImpact();
    _confirmingPin.value = true;
    setState(() => _phase = _Phase.confirming);
    // Centre the map on the current pin so the screen-centre crosshair
    // and the lat/lng are aligned right from the start.
    if (_pinLatLng.value != null) {
      _mapCtrl.move(_pinLatLng.value!, _mapCtrl.camera.zoom);
    }
    _toast.showInfoMessage('Move the map - the centre dot is the casualty');
  }

  Future<void> _onConfirm() async {
    final point = _mapCtrl.camera.center;
    _pinLatLng.value = point;
    HapticFeedback.mediumImpact();
    _confirmingPin.value = false;
    setState(() => _phase = _Phase.dispatching);

    final casualtyId = DemoData.newId();
    final casualty = CasualtyModel(
      id: casualtyId,
      lat: point.latitude,
      lng: point.longitude,
      reportedBy: _authCtrl.profile.value?.uid ?? 'unknown',
      createdAt: DateTime.now(),
    );
    await _fs.upsertCasualty(casualty);

    final amb = await _pickNearestAmbulance(point);
    if (amb == null) {
      _toast.showErrorMessage('No ambulance is currently available');
      setState(() => _phase = _Phase.idle);
      return;
    }

    final locked = amb.copyWith(available: false, lockedFor: casualtyId);
    await _fs.upsertAmbulance(locked);

    final route = await RoutingService.findRoute(
      from: amb.latLng,
      to: point,
      hazards: _hazards
          .map((h) => {
                'lat': h.lat,
                'lng': h.lng,
                'type': h.type.firestoreKey,
              })
          .toList(),
    );

    setState(() {
      _dispatchedAmbulance = locked;
      _ambulancePosition = amb.latLng;
      _activeRoute = route;
      _phase = _Phase.movingToCasualty;
      _animIndex = 0;
    });
    _startAmbulanceAnim();
    _toast.showInfoMessage('Ambulance dispatched from ${amb.stationName}');
  }

  Future<AmbulanceModel?> _pickNearestAmbulance(LatLng casualty) async {
    final available = _ambulances.where((a) => a.available).toList();
    if (available.isEmpty) return null;
    final payload = available
        .map((a) => {'id': a.id, 'lat': a.lat, 'lng': a.lng})
        .toList();
    final result = await RoutingService.findNearestAmbulance(
      casualty: casualty,
      ambulances: payload,
    );
    if (result != null && result['ambulance_id'] != null) {
      final id = result['ambulance_id'] as String;
      return available.firstWhere((a) => a.id == id,
          orElse: () => _haversineNearest(available, casualty));
    }
    return _haversineNearest(available, casualty);
  }

  AmbulanceModel _haversineNearest(
      List<AmbulanceModel> list, LatLng to) {
    const d = Distance();
    list.sort((a, b) => d
        .as(LengthUnit.Meter, a.latLng, to)
        .compareTo(d.as(LengthUnit.Meter, b.latLng, to)));
    return list.first;
  }

  void _startAmbulanceAnim() {
    _animTimer?.cancel();
    final fps = AppConfig.ambulanceFps;
    _animTimer =
        Timer.periodic(Duration(milliseconds: 1000 ~/ fps), (timer) {
      if (!mounted) return;
      final path = _activeRoute.primary;
      if (path.length < 2) {
        timer.cancel();
        return;
      }
      _animIndex++;
      // Stretch the animation in proportion to path length so a long
      // road-following polyline does not zip past in a second.
      final steps = (path.length * 3).clamp(30, 240);
      final t = (_animIndex / steps).clamp(0.0, 1.0);
      final pos = _interpolate(path, t);
      setState(() => _ambulancePosition = pos);
      if (t >= 1.0) {
        timer.cancel();
        _onAmbulanceArrived();
      }
    });
  }

  Future<void> _onAmbulanceArrived() async {
    HapticFeedback.heavyImpact();
    if (_phase == _Phase.movingToCasualty) {
      final hosp = _nearestHospital(_pinLatLng.value!);
      if (hosp == null) {
        await _releaseAmbulance();
        return;
      }
      final route2 = await RoutingService.findRoute(
        from: _pinLatLng.value!,
        to: hosp,
        hazards: _hazards
            .map((h) => {
                  'lat': h.lat,
                  'lng': h.lng,
                  'type': h.type.firestoreKey,
                })
            .toList(),
      );
      setState(() {
        _activeRoute = route2;
        _phase = _Phase.movingToHospital;
        _animIndex = 0;
      });
      _startAmbulanceAnim();
      _toast.showInfoMessage('Transporting to nearest hospital');
    } else if (_phase == _Phase.movingToHospital) {
      await _releaseAmbulance();
    }
  }

  Future<void> _cancelDispatch() async {
    HapticFeedback.lightImpact();
    _animTimer?.cancel();
    if (_dispatchedAmbulance != null) {
      // Park the ambulance back at its original station (not at the last
      // animation tick) so its document keeps a sensible lat/lng.
      final original = DemoData.seedAmbulances().firstWhere(
        (a) => a.id == _dispatchedAmbulance!.id,
        orElse: () => _dispatchedAmbulance!,
      );
      final freed = _dispatchedAmbulance!.copyWith(
        lat: original.lat,
        lng: original.lng,
        available: true,
      );
      await _fs.upsertAmbulance(freed);
    }
    setState(() {
      _dispatchedAmbulance = null;
      _activeRoute = RouteModel.empty();
      _ambulancePosition = null;
      _phase = _Phase.idle;
    });
    _confirmingPin.value = false;
    _toast.showInfoMessage('Dispatch cancelled');
  }

  Future<void> _releaseAmbulance() async {
    final amb = _dispatchedAmbulance;
    if (amb != null) {
      // Always park back at the original station so coordinates remain
      // unique across documents (fixes the "all ambulances same lat/lng"
      // bug that occurred when releases happened at the hospital).
      final original = DemoData.seedAmbulances().firstWhere(
        (a) => a.id == amb.id,
        orElse: () => amb,
      );
      final freed = original.copyWith(available: true);
      await _fs.upsertAmbulance(freed);
    }
    setState(() {
      _dispatchedAmbulance = null;
      _activeRoute = RouteModel.empty();
      _ambulancePosition = null;
      _phase = _Phase.idle;
    });
    HapticFeedback.heavyImpact();
    _toast.showSuccessMessage('Casualty completed - ambulance back in service');
  }

  // -------------------------------------------------------------------------
  // Damkal (fire truck) flow
  // -------------------------------------------------------------------------
  void _startFireSelection() {
    if (_hazards.where((h) => h.type == HazardType.forestFire).isEmpty) {
      _toast.showInfoMessage('No fire hazards on the map');
      return;
    }
    HapticFeedback.lightImpact();
    _selectingFire.value = true;
    setState(() => _phase = _Phase.selectingFire);
    _toast.showInfoMessage('Tap a 🔥 on the map to dispatch Damkal');
  }

  Future<void> _onFireHazardTap(HazardModel h) async {
    if (!_selectingFire.value) return;
    if (h.type != HazardType.forestFire) {
      _toast.showInfoMessage('Pick a fire hazard (🔥)');
      return;
    }
    HapticFeedback.mediumImpact();
    _selectingFire.value = false;

    final truck = _pickNearestFireTruck(h.latLng);
    if (truck == null) {
      _toast.showErrorMessage('No fire truck is currently available');
      setState(() => _phase = _Phase.idle);
      return;
    }
    final locked = truck.copyWith(available: false, lockedFor: h.id);
    await _fs.upsertFireTruck(locked);

    final route = await RoutingService.findRoute(
      from: truck.latLng,
      to: h.latLng,
      // Fires are *not* an obstacle to a fire truck - everything else still
      // is, so filter out the target hazard from the re-weight payload.
      hazards: _hazards
          .where((other) => other.id != h.id)
          .map((other) => {
                'lat': other.lat,
                'lng': other.lng,
                'type': other.type.firestoreKey,
              })
          .toList(),
    );

    setState(() {
      _dispatchedFireTruck = locked;
      _fireTruckPosition = truck.latLng;
      _targetHazard = h;
      _fireRoute = route;
      _phase = _Phase.movingToFire;
      _fireAnimIndex = 0;
    });
    _startFireTruckAnim();
    _toast.showInfoMessage('Damkal dispatched from ${truck.stationName}');
  }

  FireTruckModel? _pickNearestFireTruck(LatLng fire) {
    final available = _fireTrucks.where((t) => t.available).toList();
    if (available.isEmpty) return null;
    const d = Distance();
    available.sort((a, b) => d
        .as(LengthUnit.Meter, a.latLng, fire)
        .compareTo(d.as(LengthUnit.Meter, b.latLng, fire)));
    return available.first;
  }

  void _startFireTruckAnim() {
    _fireAnimTimer?.cancel();
    final fps = AppConfig.ambulanceFps;
    _fireAnimTimer =
        Timer.periodic(Duration(milliseconds: 1000 ~/ fps), (timer) {
      if (!mounted) return;
      final path = _fireRoute.primary;
      if (path.length < 2) {
        timer.cancel();
        return;
      }
      _fireAnimIndex++;
      final steps = (path.length * 3).clamp(30, 240);
      final t = (_fireAnimIndex / steps).clamp(0.0, 1.0);
      final pos = _interpolate(path, t);
      setState(() => _fireTruckPosition = pos);
      if (t >= 1.0) {
        timer.cancel();
        _onFireTruckArrived();
      }
    });
  }

  Future<void> _onFireTruckArrived() async {
    HapticFeedback.heavyImpact();
    // Remove the fire hazard from Firestore - it propagates to every
    // listening client immediately.
    if (_targetHazard != null) {
      await _fs.removeHazard(_targetHazard!.id);
    }
    // Release the truck back to its station.
    final truck = _dispatchedFireTruck;
    if (truck != null) {
      final original = DemoData.seedFireTrucks().firstWhere(
        (t) => t.id == truck.id,
        orElse: () => truck,
      );
      final freed = original.copyWith(available: true);
      await _fs.upsertFireTruck(freed);
    }
    setState(() {
      _dispatchedFireTruck = null;
      _fireTruckPosition = null;
      _targetHazard = null;
      _fireRoute = RouteModel.empty();
      _phase = _Phase.idle;
    });
    _toast.showSuccessMessage('Fire extinguished by Damkal');
  }

  // -------------------------------------------------------------------------
  // Shared helpers
  // -------------------------------------------------------------------------
  LatLng? _nearestHospital(LatLng from) {
    final pts = (_osm?.hospitals ?? const [])
        .map((f) => _centroid(f.geometry))
        .toList();
    if (pts.isEmpty) return null;
    const d = Distance();
    pts.sort((a, b) => d
        .as(LengthUnit.Meter, a, from)
        .compareTo(d.as(LengthUnit.Meter, b, from)));
    return pts.first;
  }

  LatLng _centroid(List<LatLng> pts) {
    if (pts.isEmpty) {
      return LatLng(AppConfig.defaultLat, AppConfig.defaultLng);
    }
    double s = 0, t = 0;
    for (final p in pts) {
      s += p.latitude;
      t += p.longitude;
    }
    return LatLng(s / pts.length, t / pts.length);
  }

  LatLng _interpolate(List<LatLng> path, double t) {
    if (path.length < 2) return path.first;
    const d = Distance();
    final lengths = <double>[];
    double total = 0;
    for (int i = 0; i < path.length - 1; i++) {
      final l = d.as(LengthUnit.Meter, path[i], path[i + 1]);
      lengths.add(l);
      total += l;
    }
    final target = total * t;
    double acc = 0;
    for (int i = 0; i < lengths.length; i++) {
      if (acc + lengths[i] >= target) {
        final frac = (target - acc) / lengths[i];
        final a = path[i];
        final b = path[i + 1];
        return LatLng(a.latitude + (b.latitude - a.latitude) * frac,
            a.longitude + (b.longitude - a.longitude) * frac);
      }
      acc += lengths[i];
    }
    return path.last;
  }

  // -------------------------------------------------------------------------
  // UI
  // -------------------------------------------------------------------------
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.grey.shade50,
      appBar: _buildAppBar(),
      body: Stack(
        children: [
          _buildFullScreenMap(),
          // Screen-centre crosshair while confirming the casualty pin.
          ValueListenableBuilder<bool>(
            valueListenable: _confirmingPin,
            builder: (_, on, __) => on ? _buildCentreCrosshair() : const SizedBox.shrink(),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 20,
            child: Center(child: _buildBottomButtons()),
          ),
        ],
      ),
    );
  }

  PreferredSizeWidget _buildAppBar() {
    return AppBar(
      backgroundColor: Colors.white,
      elevation: 0,
      centerTitle: true,
      title: Text(
        'Casualty Response',
        style: GoogleFonts.quicksand(
          fontSize: 18,
          fontWeight: FontWeight.w800,
          color: AppColors.textColor,
        ),
      ),
      leading: IconButton(
        icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
        onPressed: () => Get.back(),
        color: AppColors.textColor,
      ),
    );
  }

  Widget _buildFullScreenMap() {
    return TacticalMap(
      controller: _mapCtrl,
      center: _pinLatLng.value ??
          LatLng(AppConfig.defaultLat, AppConfig.defaultLng),
      initialZoom: AppConfig.defaultZoom,
      roadLines: _osm == null
          ? const []
          : _osm!.roads.map((f) => f.geometry).toList(),
      forestCentroids: _osm == null
          ? DemoData.seedForestCentroids()
          : _osm!.forests.map((f) => _centroid(f.geometry)).toList(),
      hospitals: _osm == null
          ? const []
          : _osm!.hospitals.map((f) => _centroid(f.geometry)).toList(),
      wards: _osm == null
          ? const []
          : _osm!.wards.map((f) => _centroid(f.geometry)).toList(),
      hazards: _hazards,
      ambulances: _ambulances
          .map((a) {
            if (_dispatchedAmbulance != null &&
                a.id == _dispatchedAmbulance!.id &&
                _ambulancePosition != null) {
              return a.copyWith(
                lat: _ambulancePosition!.latitude,
                lng: _ambulancePosition!.longitude,
                available: false,
              );
            }
            return a;
          })
          .toList(growable: false),
      fireTrucks: _fireTrucks
          .map((t) {
            if (_dispatchedFireTruck != null &&
                t.id == _dispatchedFireTruck!.id &&
                _fireTruckPosition != null) {
              return t.copyWith(
                lat: _fireTruckPosition!.latitude,
                lng: _fireTruckPosition!.longitude,
                available: false,
              );
            }
            return t;
          })
          .toList(growable: false),
      primaryRoute: _phase == _Phase.movingToFire
          ? _fireRoute.primary
          : _activeRoute.primary,
      showRoutes: _phase != _Phase.idle && _phase != _Phase.confirming,
      showAmbulances: true,
      showFireTrucks: true,
      onHazardTap: _onFireHazardTap,
      onTap: null,
    );
  }

  Widget _buildCentreCrosshair() {
    return IgnorePointer(
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              decoration: BoxDecoration(
                boxShadow: [
                  BoxShadow(
                    color: Colors.blue.withOpacity(0.5),
                    blurRadius: 20,
                    spreadRadius: 5,
                  ),
                ],
              ),
              child: const Icon(
                Icons.location_on_rounded,
                size: 36,
                color: Colors.blue,
              ),
            ),
            Container(
              margin: const EdgeInsets.only(top: 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.7),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Text(
                'Move map to position',
                style: GoogleFonts.quicksand(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomButtons() {
    final hasAvailableAmbulances = _ambulances.any((a) => a.available);
    final hasAvailableTrucks = _fireTrucks.any((t) => t.available);
    final hasFires = _hazards.any((h) => h.type == HazardType.forestFire);

    // While confirming pin location
    if (_phase == _Phase.confirming) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _buildSmallButton(
            icon: Icons.close_rounded,
            label: 'Cancel',
            onTap: () {
              _confirmingPin.value = false;
              setState(() => _phase = _Phase.idle);
            },
            isPrimary: false,
          ),
          const SizedBox(width: 10),
          _buildSmallButton(
            icon: Icons.check_circle_rounded,
            label: 'Confirm',
            onTap: _onConfirm,
            isPrimary: true,
          ),
        ],
      );
    }

    // While selecting a fire for Damkal
    if (_phase == _Phase.selectingFire) {
      return _buildSmallButton(
        icon: Icons.close_rounded,
        label: 'Cancel Damkal',
        onTap: () {
          _selectingFire.value = false;
          setState(() => _phase = _Phase.idle);
        },
        isPrimary: false,
      );
    }

    // While dispatch is in progress
    if (_phase != _Phase.idle) {
      return _buildSmallButton(
        icon: _getStatusIcon(),
        label: _getStatusText(),
        onTap: _phase == _Phase.dispatching ? _cancelDispatch : null,
        isPrimary: true,
      );
    }

    // Default idle state - two side-by-side action buttons.
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _buildSmallButton(
          icon: Icons.emergency_rounded,
          label: hasAvailableAmbulances ? 'Call Ambulance' : 'No Ambulances',
          onTap: hasAvailableAmbulances ? _startConfirmFlow : null,
          isPrimary: hasAvailableAmbulances,
        ),
        const SizedBox(width: 10),
        _buildDamkalButton(
          enabled: hasAvailableTrucks && hasFires,
        ),
      ],
    );
  }

  Widget _buildDamkalButton({required bool enabled}) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: enabled ? _startFireSelection : null,
        borderRadius: BorderRadius.circular(25),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: enabled ? AppColors.warningOrange : Colors.grey.shade300,
            borderRadius: BorderRadius.circular(25),
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: AppColors.warningOrange.withOpacity(0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : [],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('🚒', style: TextStyle(fontSize: 16)),
              const SizedBox(width: 6),
              Text(
                'Damkal',
                style: GoogleFonts.quicksand(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: enabled ? Colors.white : Colors.grey.shade600,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSmallButton({
    required IconData icon,
    required String label,
    required VoidCallback? onTap,
    required bool isPrimary,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(25),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          decoration: BoxDecoration(
            color: isPrimary ? AppColors.errorRed : Colors.white,
            borderRadius: BorderRadius.circular(25),
            border: !isPrimary
                ? Border.all(color: Colors.grey.shade300, width: 1.2)
                : null,
            boxShadow: isPrimary && onTap != null
                ? [
                    BoxShadow(
                      color: AppColors.errorRed.withOpacity(0.3),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    ),
                  ]
                : [],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                color: isPrimary ? Colors.white : Colors.grey.shade700,
                size: 16,
              ),
              const SizedBox(width: 6),
              Text(
                label,
                style: GoogleFonts.quicksand(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: isPrimary ? Colors.white : Colors.grey.shade700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _getStatusText() {
    switch (_phase) {
      case _Phase.dispatching:
        return 'Dispatching...';
      case _Phase.movingToCasualty:
        return 'Ambulance en route';
      case _Phase.movingToHospital:
        return 'To hospital';
      case _Phase.movingToFire:
        return 'Damkal en route';
      case _Phase.selectingFire:
        return 'Pick a 🔥';
      default:
        return 'In Progress';
    }
  }

  IconData _getStatusIcon() {
    switch (_phase) {
      case _Phase.dispatching:
        return Icons.schedule_rounded;
      case _Phase.movingToCasualty:
        return Icons.directions_car_rounded;
      case _Phase.movingToHospital:
        return Icons.local_hospital_rounded;
      case _Phase.movingToFire:
        return Icons.local_fire_department_rounded;
      case _Phase.selectingFire:
        return Icons.touch_app_rounded;
      default:
        return Icons.emergency_rounded;
    }
  }
}

enum _Phase {
  idle,
  confirming,
  dispatching,
  movingToCasualty,
  movingToHospital,
  selectingFire,
  movingToFire,
}
