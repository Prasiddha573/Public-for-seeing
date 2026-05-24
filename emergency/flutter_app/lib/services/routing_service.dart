import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';

import '../config/app_config.dart';
import '../models/route_model.dart';

/// Two-tier router:
///   1. Public OSRM (router.project-osrm.org) with the *driving* profile so
///      ambulances and fire-trucks actually follow the road network. This
///      is the same technique used in the user's earlier Google-Maps based
///      project (foot-profile) - here we switch to driving because the
///      responders are vehicles.
///   2. Local Python backend (Flask + A*) as a fallback when OSRM is not
///      reachable. The backend now returns a single intersection-based
///      polyline (no more sky-blue Dijkstra overlay).
///   3. Straight-line displacement as a *last* resort, only when both fail.
class RoutingService {
  static const _osrmHost = 'https://router.project-osrm.org';

  /// Find a road-following route. The `hazards` payload is forwarded to the
  /// Python backend so A* can re-weight edges that pass through danger
  /// zones; OSRM does not understand hazards so it returns the natural road
  /// path which is fine for the visual layer.
  static Future<RouteModel> findRoute({
    required LatLng from,
    required LatLng to,
    List<Map<String, dynamic>> hazards = const [],
  }) async {
    // ---- 1) OSRM (real road geometry) -----------------------------------
    final osrm = await _tryOsrm(from, to);
    if (osrm != null) return osrm;

    // ---- 2) Python backend A* on intersection graph ---------------------
    final backend = await _tryBackend(from, to, hazards);
    if (backend != null) return backend;

    // ---- 3) Straight line displacement (only as a visible "offline" cue)
    return _straightLine(from, to);
  }

  // ---------------------------------------------------------------------
  // OSRM helper
  // ---------------------------------------------------------------------
  static Future<RouteModel?> _tryOsrm(LatLng from, LatLng to) async {
    final url = '$_osrmHost/route/v1/driving/'
        '${from.longitude},${from.latitude};'
        '${to.longitude},${to.latitude}'
        '?overview=full&geometries=geojson';
    try {
      final res = await http
          .get(Uri.parse(url))
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final routes = body['routes'] as List?;
      if (routes == null || routes.isEmpty) return null;
      final route = routes.first as Map<String, dynamic>;
      final coords = (route['geometry']?['coordinates'] as List?) ?? const [];
      if (coords.length < 2) return null;
      final points = coords
          .whereType<List>()
          .map((c) => LatLng(
                (c[1] as num).toDouble(),
                (c[0] as num).toDouble(),
              ))
          .toList(growable: false);
      final distanceM = (route['distance'] as num?)?.toDouble() ?? 0.0;
      return RouteModel(
        primary: points,
        secondary: const [],
        primaryCostKm: distanceM / 1000.0,
        secondaryCostKm: 0,
        algorithmPrimary: 'osrm_driving',
        algorithmSecondary: 'none',
      );
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------
  // Python backend helper (intersection-based A*)
  // ---------------------------------------------------------------------
  static Future<RouteModel?> _tryBackend(
    LatLng from,
    LatLng to,
    List<Map<String, dynamic>> hazards,
  ) async {
    final uri = Uri.parse('${AppConfig.backendUrl}/route');
    try {
      final response = await http
          .post(
            uri,
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'from': [from.latitude, from.longitude],
              'to': [to.latitude, to.longitude],
              'hazards': hazards,
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      final json = jsonDecode(response.body) as Map<String, dynamic>;
      final m = RouteModel.fromJson(json);
      // Force-empty the secondary so the UI never shows a sky-blue line.
      return RouteModel(
        primary: m.primary,
        secondary: const [],
        primaryCostKm: m.primaryCostKm,
        secondaryCostKm: 0,
        algorithmPrimary: m.algorithmPrimary,
        algorithmSecondary: 'none',
      );
    } catch (_) {
      return null;
    }
  }

  /// POST /nearest_ambulance - backend picks the closest available
  /// ambulance along the road graph. Returns null when the backend is
  /// unreachable so the caller can fall back to a Haversine sort.
  static Future<Map<String, dynamic>?> findNearestAmbulance({
    required LatLng casualty,
    required List<Map<String, dynamic>> ambulances,
  }) async {
    final uri = Uri.parse('${AppConfig.backendUrl}/nearest_ambulance');
    try {
      final response = await http
          .post(uri,
              headers: {'Content-Type': 'application/json'},
              body: jsonEncode({
                'casualty': [casualty.latitude, casualty.longitude],
                'ambulances': ambulances,
              }))
          .timeout(const Duration(seconds: 8));
      if (response.statusCode != 200) return null;
      return jsonDecode(response.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }
  }

  // ---------------------------------------------------------------------
  // Straight-line fallback (offline)
  // ---------------------------------------------------------------------
  static RouteModel _straightLine(LatLng from, LatLng to) {
    final dKm = const Distance().as(LengthUnit.Kilometer, from, to);
    return RouteModel(
      primary: [from, to],
      secondary: const [],
      primaryCostKm: dKm,
      secondaryCostKm: 0,
      algorithmPrimary: 'straight_line_fallback',
      algorithmSecondary: 'none',
    );
  }
}
