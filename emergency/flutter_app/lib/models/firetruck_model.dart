import 'package:latlong2/latlong.dart';

/// Fire truck (Damkal) stationed at a ward office.
/// Mirrors AmbulanceModel so the dispatch / animation pipeline is identical.
class FireTruckModel {
  final String id;
  final String stationName; // ward name
  final double lat;
  final double lng;
  final bool available;
  final String? lockedFor; // hazard id while dispatched

  FireTruckModel({
    required this.id,
    required this.stationName,
    required this.lat,
    required this.lng,
    this.available = true,
    this.lockedFor,
  });

  LatLng get latLng => LatLng(lat, lng);

  FireTruckModel copyWith({
    double? lat,
    double? lng,
    bool? available,
    String? lockedFor,
  }) =>
      FireTruckModel(
        id: id,
        stationName: stationName,
        lat: lat ?? this.lat,
        lng: lng ?? this.lng,
        available: available ?? this.available,
        lockedFor: lockedFor,
      );

  Map<String, dynamic> toFirestoreMap() => {
        'id': id,
        'stationName': stationName,
        'lat': lat,
        'lng': lng,
        'available': available,
        'lockedFor': lockedFor,
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      };

  factory FireTruckModel.fromMap(Map<String, dynamic> data) => FireTruckModel(
        id: (data['id'] ?? '') as String,
        stationName: (data['stationName'] ?? '') as String,
        lat: (data['lat'] as num).toDouble(),
        lng: (data['lng'] as num).toDouble(),
        available: (data['available'] ?? true) as bool,
        lockedFor: data['lockedFor'] as String?,
      );
}
