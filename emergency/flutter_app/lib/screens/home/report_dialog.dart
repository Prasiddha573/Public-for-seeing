import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';

import '../../models/hazard_model.dart';
import '../../themes/colors.dart';

class ReportResult {
  final HazardType type;
  final LatLng point;
  final String? note;
  ReportResult({required this.type, required this.point, this.note});
}

/// Report a hazard.
///
/// EMERGENCY FIX:
///   * The marker is now bound through a ValueNotifier so the pin moves
///     to exactly the lat/lng the user taps - the same pattern the user
///     adopted in their earlier project (state-variables-dedicated-to-
///     the-map approach).
///   * Submit is disabled until the user has actually tapped the map
///     once, which guarantees a real lat/lng is sent to Firestore. This
///     prevents every hazard ending up at the default district centre.
class ReportDialog extends StatefulWidget {
  final LatLng initialCenter;
  const ReportDialog({super.key, required this.initialCenter});

  @override
  State<ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<ReportDialog> {
  HazardType _type = HazardType.flood;
  late final ValueNotifier<LatLng> _picked;
  final ValueNotifier<bool> _confirmedTap = ValueNotifier<bool>(false);
  final _noteCtrl = TextEditingController();
  final _mapCtrl = MapController();

  @override
  void initState() {
    super.initState();
    _picked = ValueNotifier<LatLng>(widget.initialCenter);
  }

  @override
  void dispose() {
    _picked.dispose();
    _confirmedTap.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  void _handleTap(LatLng point) {
    _picked.value = point;
    _confirmedTap.value = true;
  }

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context).size;
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 24),
      backgroundColor: Colors.white,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: SizedBox(
        height: media.height * 0.82,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Report a hazard',
                style: GoogleFonts.quicksand(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: AppColors.textColor,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Tap on the map to set the hazard location',
                style: GoogleFonts.quicksand(
                  fontSize: 12,
                  color: Colors.grey.shade600,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: HazardType.values
                    .map((t) => ChoiceChip(
                          label:
                              Text('${t.emoji}  ${t.label}'),
                          selected: _type == t,
                          onSelected: (_) =>
                              setState(() => _type = t),
                          selectedColor: AppColors.primaryPurple
                              .withOpacity(0.18),
                          labelStyle: GoogleFonts.quicksand(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: _type == t
                                ? AppColors.primaryPurple
                                : AppColors.textColor,
                          ),
                        ))
                    .toList(),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: ValueListenableBuilder<LatLng>(
                    valueListenable: _picked,
                    builder: (_, picked, __) => FlutterMap(
                      mapController: _mapCtrl,
                      options: MapOptions(
                        initialCenter: picked,
                        initialZoom: 13,
                        onTap: (tapPos, point) => _handleTap(point),
                      ),
                      children: [
                        TileLayer(
                          urlTemplate:
                              'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
                          userAgentPackageName:
                              'com.example.tactical_disaster_simulation',
                        ),
                        MarkerLayer(markers: [
                          Marker(
                            point: picked,
                            width: 44,
                            height: 44,
                            child: Text(_type.emoji,
                                style: const TextStyle(fontSize: 32)),
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              ValueListenableBuilder<LatLng>(
                valueListenable: _picked,
                builder: (_, p, __) => Text(
                  'Selected: ${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}',
                  style: GoogleFonts.quicksand(
                    fontSize: 11,
                    color: Colors.grey.shade700,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(height: 6),
              TextField(
                controller: _noteCtrl,
                decoration: InputDecoration(
                  hintText: 'Optional note',
                  hintStyle: GoogleFonts.quicksand(
                      fontSize: 12, fontWeight: FontWeight.w600),
                  filled: true,
                  fillColor: const Color(0xFFF6F6F6),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 12),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Get.back(),
                      child: const Text('Cancel'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _confirmedTap,
                      builder: (_, confirmed, __) => ElevatedButton(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primaryPurple,
                          foregroundColor: Colors.white,
                        ),
                        onPressed: confirmed
                            ? () => Get.back(
                                result: ReportResult(
                                  type: _type,
                                  point: _picked.value,
                                  note: _noteCtrl.text.trim().isEmpty
                                      ? null
                                      : _noteCtrl.text.trim(),
                                ),
                              )
                            : null,
                        child: Text(confirmed ? 'Submit' : 'Tap map first'),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
