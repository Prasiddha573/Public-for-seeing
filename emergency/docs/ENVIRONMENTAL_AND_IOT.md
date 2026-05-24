# Why this project is an environmental project, and why it is an IoT project

This note accompanies the *Real-Time Tactical Disaster Simulation* code base
under `flutter_app/` and `python_backend/`. It explains the dual identity of
the system: it is at once **an environmental-protection tool** and **an
Internet-of-Things (IoT) platform**. The two framings are not marketing
slogans — they are baked into the data model, the algorithms, and the way
each module talks to the next. Each claim below is grounded in the actual
code paths of the simulation.

## 1. Why this is an environmental project

### 1.1 The natural hazards it simulates are environmental phenomena
Every category modelled by `HazardType` is an environmental event — a
disturbance of the natural system the application is observing. The
`HazardType` enum (`flutter_app/lib/models/hazard_model.dart`) enumerates
exactly four kinds of hazards and they are all ecological:

* **Forest fire** — wildland combustion that destroys biomass, releases
  CO₂ and particulate matter, and degrades habitat. In the
  emergency-fix version a fire is no longer just a marker, it is an
  *actionable* environmental incident that a Damkal (fire-truck) unit
  can suppress, and when it does the hazard document is permanently
  removed from Firestore — an explicit recovery event.
* **Flood** — uncontrolled surface water, typically a monsoon-driven
  inundation of the Roshi Khola corridor. The hazard influence radius
  is 250 m and the road-weight penalty is `inf` (see
  `python_backend/routing/hazard.py`), reflecting the real-world fact
  that flooded roads are impassable to ambulances.
* **Landslide** — gravitational soil/rock failure on a slope. Multiplier
  is `3.0`, reflecting the elevated travel risk but not full closure.
* **Danger zone** — a catch-all environmental risk (rockfall, lightning
  swarm, unstable ridge). Multiplier `2.0`.

These are precisely the hazards that the Disaster Risk Reduction (DRR)
literature lists as the top causes of seasonal disruption in Nepal's
Bagmati Province. Because Kavrepalanchok is geographically a hill
district — bounded by the Mahabharat range to the south and the
Sun Koshi corridor to the north — landslides during monsoon and forest
fires in the dry pre-monsoon season are the dominant *recurring*
environmental hazards. The bounding box in `app_config.dart`
(27.45–27.95 N, 85.40–85.95 E) maps to this very area.

### 1.2 Environmental data is a first-class input
The application does not simulate an abstract grid. It pulls real
**OpenStreetMap** (OSM) data through the Overpass API
(`flutter_app/lib/services/overpass_service.dart`) for:

* `landuse=forest` and `natural=wood` polygons — these are the green
  layer the app is protecting. When a forest fire is reported inside
  one of them, the 🌲 emoji over its centroid morphs into 🔥 (see
  `widgets/map_widget.dart`). That visual transition *is* a real-time
  environmental status indicator.
* `amenity=hospital` nodes — environmental incidents kill and injure
  people; the system has to route casualties to the nearest healthcare
  facility, which is itself a piece of environmental infrastructure
  (the placement of hospitals reflects population density and historic
  hazard exposure).
* `boundary=administrative` ward polygons — these are the
  administrative units that own environmental-response equipment
  (ambulances and now fire-trucks). The emergency-fix release puts
  exactly **one Damkal unit per ward** so the dispatch grain matches
  the smallest unit of local environmental governance.

### 1.3 The routing engine is hazard-aware
`python_backend/routing/hazard.py` adjusts the road-graph edge weights
based on environmental conditions. A road segment whose closest
distance to a flood point is ≤ 250 m gets its weight rewritten to
`+∞`; A* / OSRM consequently *avoids* it. This is the canonical pattern
used in environmental DSS (Decision Support Systems): the environment
is not a backdrop, it actively reshapes the cost surface that planners
search over. The same code lets you re-run A* on the fly via the
`/reevaluate` endpoint — exactly the kind of live re-planning required
when conditions change (a fire spreads, water rises).

### 1.4 Damkal closes the environmental feedback loop
Before the emergency-fix release the app could *only* observe
environmental incidents. Now it can *act* on them:

* Operator selects 🔥 on the map.
* Nearest ward fire-truck is dispatched, animated along an OSRM
  road-following polyline.
* On arrival, the hazard document is **deleted** from Firestore.
* All connected clients see the fire disappear in real time.

That is a complete observe-decide-act-verify cycle on an environmental
phenomenon — the textbook definition of an environmental management
system.

### 1.5 Indirect environmental benefits
* **Carbon footprint of mis-dispatch.** A* on a road graph almost
  always produces a shorter path than naive straight-line dispatch.
  Each kilometre an ambulance or fire-truck does not have to drive is
  CO₂ that is not emitted. Routing accuracy is therefore an
  environmental performance metric.
* **Forest preservation.** Faster fire response means smaller burn
  scars. The 🌲 → 🔥 visualisation makes the cost of every minute
  visible to the dispatcher.
* **Flood resilience.** Re-weighting flooded roads means responders do
  not get trapped, which keeps boats / divers available for the next
  rescue cycle. Less duplicated effort = less fuel and less wear.

## 2. Why this is an IoT project

IoT, at its core, is "physical things sensing, networking, and acting
on the real world through software." This application matches the
classical IoT architecture on every layer.

### 2.1 The architecture is the canonical IoT stack
| IoT layer            | What it usually contains                                | Where it lives here                                                                                              |
|----------------------|----------------------------------------------------------|------------------------------------------------------------------------------------------------------------------|
| Perception / Sensing | GPS, cameras, environmental sensors                       | `flutter_app/lib/services/location_service.dart` (Geolocator), responder taps that geotag hazards                |
| Edge / Device        | Phone, gateway                                            | The Flutter mobile client running on the responder's Android phone                                               |
| Network              | Cellular, Wi-Fi, LPWAN                                    | HTTP to Flask + Firebase Realtime Auth/Firestore over LTE / Wi-Fi                                                |
| Platform / Cloud     | Brokers, databases, analytics                             | Firebase Firestore + Cloud Auth + the Flask routing micro-service                                                |
| Application          | Domain UI, decision logic                                 | Home / Casualty screens; routing service; hazard re-weighting                                                    |
| Action / Actuation   | Commands sent back to the field                           | "Dispatch ambulance" / "Dispatch Damkal" mutates Firestore which every other connected device immediately reads  |

Every responder phone is, in IoT terms, a **mobile edge node** with a
GPS sensor and a touch screen. Together they form a distributed
sensing fabric for the district.

### 2.2 Real-time bidirectional sync — the IoT control plane
Firestore is used here exactly the way an MQTT broker or AWS IoT Core
is used in a more "industrial" IoT stack:

* Each `ambulances/<id>` and `fire_trucks/<id>` document is a *device
  shadow*. It reflects the latest known position and availability of
  one physical asset.
* `watchAmbulances()` and `watchFireTrucks()`
  (`flutter_app/lib/services/firestore_service.dart`) are subscriptions
  to the device-shadow topic — every Flutter client gets a push within
  milliseconds when the shadow changes.
* Dispatching a unit is a **command** event: the dispatch screen
  *writes* a new shadow (`available: false`, `lockedFor: <id>`) and
  every other client reacts to the broadcast. There is no polling.
* During animation, intermediate positions are kept in local state
  rather than written every frame — the same pattern industrial IoT
  uses when the high-rate telemetry would saturate the cloud link.

### 2.3 Sensor fusion and "digital twin" geometry
The map widget overlays four independent data feeds in a single
spatial view:

1. OSM tiles (cartographic ground truth)
2. OSM Overpass features (roads, forests, hospitals, wards)
3. Firestore device shadows (ambulances, fire trucks)
4. Hazard observations (also Firestore-synced)

That is a textbook **digital twin** of the district: the synthetic
view in the app updates in lockstep with sensor reports from the
field. Crucially, the **road graph** (`routing/graph.py`) is the
exact same data structure the digital twin uses to *predict* what a
dispatched unit will do — predict, observe, correct: again the IoT
control loop.

### 2.4 The OSRM and A* edge act as the IoT decision engine
The new `routing_service.dart` calls OSRM first and the Flask A* graph
second. Both are remote inference services consumed by the edge device
on demand — exactly how an IoT controller would consult a cloud
optimisation function before issuing a command to an actuator (the
ambulance crew).

### 2.5 Extensibility into hardware
Every Firestore document already has the schema a hardware unit would
need to publish telemetry:

```
{ id, lat, lng, available, lockedFor, updatedAt }
```

Replace the in-app animation with an MQTT bridge that ingests
`/devices/<id>/state` from a Raspberry Pi or an LTE GPS tracker on a
real ambulance and the application keeps working without a single
line change on the consumer side. The hazard model is just as
hardware-ready:

```
{ id, type, lat, lng, reportedBy, createdAt, persistent, note }
```

An air-quality station that publishes `{ "type": "forest_fire", "lat":
…, "lng": …, "reportedBy": "aqs-banepa-01" }` would be indistinguishable
from a citizen report, because both write to the same `hazards/`
collection. That is the open-world, polymorphic data design that IoT
platforms aim for.

### 2.6 Resilience patterns that are common to IoT
* **Graceful degradation.** Overpass → bundled snapshot → straight
  line; OSRM → backend A* → Haversine. Every IoT system needs an
  offline fallback because field connectivity is unreliable.
* **Eventually consistent.** Firestore is, by design, an eventually
  consistent store; the responder UI tolerates brief divergence,
  exactly as you would expect from a fleet of intermittently connected
  devices.
* **Idempotent writes.** All upserts use the entity id as the document
  id, so re-publishing a state is safe — the same property a robust
  IoT gateway needs when retrying a delivery.

## 3. Summary

The system is environmental because every hazard it models is an
ecological event, because OSM environmental layers are first-class
inputs, because the routing engine bends around environmental risk,
and because the Damkal loop now closes the observe-act-verify circuit
on real environmental incidents.

The system is IoT because each responder phone is an edge sensor,
each ambulance and fire truck is a device shadow, Firestore is the
broker, the routing micro-service is the cloud decision engine, and
the whole thing already implements the resilience patterns (offline
fallback, eventual consistency, idempotent writes) that production
IoT platforms require.

These are not framings layered on top of the code — they describe the
code that is already there.
