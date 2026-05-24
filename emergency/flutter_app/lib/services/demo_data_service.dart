import 'package:latlong2/latlong.dart';
import 'package:uuid/uuid.dart';

import '../models/ambulance_model.dart';
import '../models/firetruck_model.dart';
import '../models/hazard_model.dart';

/// Hard-coded demo data inside Kavrepalanchok district so the app boots up
/// with a populated map even before Firebase or the Python backend are
/// reachable. Every station / hazard has a UNIQUE (lat, lng) so the previous
/// "all documents share the same coordinates" bug cannot reappear.
///
/// Stations were chosen against real ward/hospital centroids in Banepa,
/// Dhulikhel, Panauti, Panchkhal and Namobuddha.
class DemoData {
  static const _uuid = Uuid();

  // ---------------------------------------------------------------------------
  // Ambulances - one per hospital (and a couple of extra at busy wards)
  // ---------------------------------------------------------------------------
  static List<AmbulanceModel> seedAmbulances() => [
        AmbulanceModel(
          id: 'amb-dhulikhel-hospital',
          stationName: 'Dhulikhel Hospital',
          lat: 27.6193,
          lng: 85.5444,
        ),
        AmbulanceModel(
          id: 'amb-scheer-memorial',
          stationName: 'Scheer Memorial Hospital, Banepa',
          lat: 27.6322,
          lng: 85.5200,
        ),
        AmbulanceModel(
          id: 'amb-panauti-phcc',
          stationName: 'Panauti PHCC',
          lat: 27.5825,
          lng: 85.5181,
        ),
        AmbulanceModel(
          id: 'amb-banepa-ward-6',
          stationName: 'Banepa Ward 6 Sub-station',
          lat: 27.6308,
          lng: 85.5193,
        ),
        AmbulanceModel(
          id: 'amb-panchkhal-ward-2',
          stationName: 'Panchkhal Ward 2 Sub-station',
          lat: 27.6736,
          lng: 85.6276,
        ),
        AmbulanceModel(
          id: 'amb-namobuddha-ward-1',
          stationName: 'Namobuddha Ward 1 Sub-station',
          lat: 27.5969,
          lng: 85.5828,
        ),
      ];

  // ---------------------------------------------------------------------------
  // Fire trucks (Damkal) - exactly one per ward (no hospital placements).
  // ---------------------------------------------------------------------------
  static List<FireTruckModel> seedFireTrucks() => const [
        FireTruckModel(
          id: 'fire-banepa-ward-6',
          stationName: 'Banepa Ward 6 Fire Post',
          lat: 27.6298,
          lng: 85.5215,
        ),
        FireTruckModel(
          id: 'fire-dhulikhel-ward-4',
          stationName: 'Dhulikhel Ward 4 Fire Post',
          lat: 27.6205,
          lng: 85.5445,
        ),
        FireTruckModel(
          id: 'fire-panauti-ward-4',
          stationName: 'Panauti Ward 4 Fire Post',
          lat: 27.5811,
          lng: 85.5195,
        ),
        FireTruckModel(
          id: 'fire-panchkhal-ward-2',
          stationName: 'Panchkhal Ward 2 Fire Post',
          lat: 27.6720,
          lng: 85.6290,
        ),
        FireTruckModel(
          id: 'fire-namobuddha-ward-1',
          stationName: 'Namobuddha Ward 1 Fire Post',
          lat: 27.5980,
          lng: 85.5840,
        ),
      ];

  // ---------------------------------------------------------------------------
  // Demo hazards
  // ---------------------------------------------------------------------------
  static List<HazardModel> seedHazards(String demoUid) => [
        HazardModel(
          id: 'demo-flood-roshi',
          type: HazardType.flood,
          lat: 27.5862,
          lng: 85.5350,
          reportedBy: demoUid,
          createdAt: DateTime.now(),
          persistent: true,
          note: 'Roshi Khola - seasonal flood corridor',
        ),
        HazardModel(
          id: 'demo-landslide-namobuddha',
          type: HazardType.landslide,
          lat: 27.5969,
          lng: 85.5828,
          reportedBy: demoUid,
          createdAt: DateTime.now(),
          persistent: true,
          note: 'Namobuddha ridge - landslide-prone',
        ),
        HazardModel(
          id: 'demo-forestfire-sun-koshi',
          type: HazardType.forestFire,
          lat: 27.7060,
          lng: 85.7320,
          reportedBy: demoUid,
          createdAt: DateTime.now(),
          persistent: true,
          note: 'Sunkoshi forest patch',
        ),
        HazardModel(
          id: 'demo-danger-mahabharat',
          type: HazardType.dangerZone,
          lat: 27.5455,
          lng: 85.6480,
          reportedBy: demoUid,
          createdAt: DateTime.now(),
          persistent: true,
          note: 'Mahabharat range - rockfall risk',
        ),
      ];

  /// Static forest centroids used to drop tree emojis (decorative).
  static List<LatLng> seedForestCentroids() => const [
        LatLng(27.7080, 85.7300),
        LatLng(27.6700, 85.6700),
        LatLng(27.5500, 85.6500),
        LatLng(27.6400, 85.5650),
      ];

  static String newId() => _uuid.v4();
}
