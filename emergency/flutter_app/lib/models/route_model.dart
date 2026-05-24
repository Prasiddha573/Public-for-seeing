import 'package:latlong2/latlong.dart';

/// Route response from the routing layer.
///
/// CHANGED in the emergency fix:
///   - The legacy `secondary` field is preserved for binary compatibility
///     but is always empty when populated by the new RoutingService.
///   - The sky-blue Dijkstra overlay is therefore never rendered.
class RouteModel {
  final List<LatLng> primary;
  final List<LatLng> secondary; // kept for compatibility - always []
  final double primaryCostKm;
  final double secondaryCostKm;
  final String algorithmPrimary;
  final String algorithmSecondary;

  RouteModel({
    required this.primary,
    required this.secondary,
    required this.primaryCostKm,
    required this.secondaryCostKm,
    this.algorithmPrimary = 'osrm_driving',
    this.algorithmSecondary = 'none',
  });

  static RouteModel empty() => RouteModel(
        primary: const [],
        secondary: const [],
        primaryCostKm: 0,
        secondaryCostKm: 0,
      );

  factory RouteModel.fromJson(Map<String, dynamic> json) {
    List<LatLng> decode(List? raw) {
      if (raw == null) return const [];
      return raw
          .whereType<List>()
          .map((pair) => LatLng(
                (pair[0] as num).toDouble(),
                (pair[1] as num).toDouble(),
              ))
          .toList();
    }

    return RouteModel(
      primary: decode(json['primary'] as List?),
      // Always discard the legacy secondary path so the sky-blue line is
      // gone from the UI even if an older backend still returns one.
      secondary: const [],
      primaryCostKm: ((json['primary_cost_km'] ?? 0) as num).toDouble(),
      secondaryCostKm: 0,
      algorithmPrimary: (json['algorithm_primary'] ?? 'osrm_driving') as String,
      algorithmSecondary: 'none',
    );
  }
}
