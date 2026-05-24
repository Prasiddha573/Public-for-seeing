# `emergency/` — Bug-fix overlay and Damkal feature

This folder is an **overlay**: every file inside mirrors the path it has
in the main project. Copy a file from here on top of the corresponding
file in `flutter_app/` or `python_backend/` to apply only the change you
need. None of the existing files in the main project were edited — UI
layouts, widget builders, controllers and build files are untouched, as
requested.

```
emergency/
├── README_FIXES.md                                  ← this file
├── docs/
│   └── ENVIRONMENTAL_AND_IOT.md                     ← required write-up
├── flutter_app/
│   ├── assets/data/
│   │   └── kavrepalanchok_demo.json                 ← densified OSM snapshot
│   └── lib/
│       ├── models/
│       │   ├── firetruck_model.dart                 ← NEW (Damkal model)
│       │   └── route_model.dart                     ← drops `secondary`
│       ├── services/
│       │   ├── demo_data_service.dart               ← unique lat/lng + fire trucks
│       │   ├── firestore_service.dart               ← adds fire_trucks CRUD
│       │   └── routing_service.dart                 ← OSRM → backend → straight-line
│       ├── widgets/
│       │   └── map_widget.dart                      ← no sky-blue, renders 🚒
│       └── screens/
│           ├── home/
│           │   └── report_dialog.dart               ← exact-tap lat/lng + locked Submit
│           └── casualty/
│               └── casualty_screen.dart             ← real pin tracking + Damkal button
└── python_backend/
    ├── app.py                                       ← /route returns A* only
    └── data/
        └── kavrepalanchok.json                      ← densified intersection graph
```

> Files that are **not** in this folder are unchanged and should be used
> from the main project as-is. Build files, themes, controllers, auth,
> main.dart and every existing widget builder were not touched.

---

## 1. Bug: every document in Firestore had the same lat/lng

### Root causes that were fixed

1. **Hazards (`report_dialog.dart`):** the picker initialised `_picked`
   to the default district centre. If the responder hit *Submit* without
   ever tapping the map, every hazard document ended up at the same
   default point. *Fix:* `Submit` is locked until the user actually
   taps the map once; the marker is rebound to the real tap point via
   a `ValueNotifier`, and the selected lat/lng is shown in 5-decimal
   precision above the buttons so the responder can verify it.

2. **Casualties (`casualty_screen.dart`):** the old draggable pin
   updated `_draggablePinPosition` from screen-pixel deltas — a value
   completely decoupled from the visible map. *Fix:* the pin is now
   the screen-centre crosshair, and the casualty location is read
   directly from `_mapCtrl.camera.center` at the moment *Confirm* is
   pressed. What you see is what gets stored.

3. **Ambulances (`casualty_screen.dart` + `demo_data_service.dart`):**
   `_release()` was writing the ambulance's *current* animation
   position (i.e. the hospital it had just dropped a patient at) back
   into Firestore. After a couple of dispatches every ambulance was
   parked on top of the same hospital. *Fix:* on cancel **and** on
   release the ambulance document is rewritten with the seed
   ambulance's original station coordinates, which are guaranteed
   unique by id. The same rule applies to fire trucks.

4. **More stations, all unique.** `demo_data_service.dart` now seeds
   **6 ambulances** (3 hospitals + 3 ward sub-stations) and **5 fire
   trucks** (one per ward, never at a hospital), every one with its
   own lat/lng. Firestore document ids are also unique, so re-running
   `upsertAmbulance()` cannot collapse two stations into one.

## 2. Bug: routing returned displacement and a sky-blue second line

### Why the original looked like a straight line
* The default road graph had **5 ways and ~7 distinct nodes**. A* on a
  near-empty graph produces a near-straight polyline because there is
  nothing to bend around.
* When the backend was offline, `_straightLine()` literally returned
  `[from, to]`.

### What changed
* **`flutter_app/lib/services/routing_service.dart`** — new three-tier
  resolver:
  1. **OSRM** (`router.project-osrm.org/route/v1/driving/...`) is
     tried first. OSRM returns a GeoJSON polyline that follows real
     roads. This mirrors the technique used in your earlier Google-Maps
     project (`foot` profile) — switched to `driving` because ambulances
     and fire-trucks are vehicles. Distances come back as
     `route.distance` (metres).
  2. **Local Flask backend** is tried as a fallback so the project
     still works on a corporate network with no public-internet egress.
  3. **Straight-line** is the *last* resort and is clearly tagged
     `straight_line_fallback`.
* **`python_backend/data/kavrepalanchok.json`** — densified
  intersection graph. Every named road now has many intermediate
  nodes, the Banepa Inner Road and Dhulikhel-Panauti Road share the
  exact Araniko Highway tuples where they intersect, and ward / hospital
  approach roads have been added so dispatch starts from the real
  station instead of being snapped to a far-away highway point.
* **`python_backend/app.py`** — `/route` returns only the A* polyline.
  The Dijkstra secondary still exists in the algorithms package (handy
  for validation) but is no longer shipped to the client.
* **`flutter_app/lib/widgets/map_widget.dart`** — the sky-blue
  `Polyline` is gone. Only the golden A*/OSRM primary is drawn.
* **`flutter_app/lib/models/route_model.dart`** — `secondary` always
  decodes to `[]`, so even older backend builds cannot reintroduce the
  sky-blue line.

The follow-along animation in `casualty_screen.dart` was also updated:
the number of interpolation steps now scales with the length of the
polyline so a 30-node OSRM path no longer zips past in one second.

## 3. New feature: Damkal (fire truck)

* New model `models/firetruck_model.dart` (mirrors `AmbulanceModel`).
* New Firestore collection `fire_trucks` with full CRUD in
  `firestore_service.dart`.
* New seed list `seedFireTrucks()` — one truck per ward, never at a
  hospital, every one with a unique lat/lng.
* New 🚒 marker layer in `widgets/map_widget.dart`.
* New "Damkal" button **next to** the existing "Call Ambulance" button
  in the casualty screen (the original button keeps all of its
  original behaviour and styling).

### Damkal flow

1. Operator taps **Damkal**. Button is enabled only if both a fire
   truck is available *and* at least one 🔥 hazard exists on the map.
2. Map enters "select fire" mode. Tapping any 🔥 hazard dispatches the
   nearest available fire truck along an OSRM road polyline.
3. The truck is animated to the hazard. On arrival the hazard
   document is removed from Firestore, which causes every connected
   client (including the home tab) to drop the 🔥 emoji immediately.
4. The truck is parked back at its original ward station and its
   `available` flag returns to `true`.

## 4. How to install the overlay

```bash
# from the project root
cp emergency/flutter_app/lib/models/firetruck_model.dart        flutter_app/lib/models/
cp emergency/flutter_app/lib/models/route_model.dart            flutter_app/lib/models/
cp emergency/flutter_app/lib/services/demo_data_service.dart    flutter_app/lib/services/
cp emergency/flutter_app/lib/services/firestore_service.dart    flutter_app/lib/services/
cp emergency/flutter_app/lib/services/routing_service.dart      flutter_app/lib/services/
cp emergency/flutter_app/lib/widgets/map_widget.dart            flutter_app/lib/widgets/
cp emergency/flutter_app/lib/screens/home/report_dialog.dart    flutter_app/lib/screens/home/
cp emergency/flutter_app/lib/screens/casualty/casualty_screen.dart \
   flutter_app/lib/screens/casualty/
cp emergency/flutter_app/assets/data/kavrepalanchok_demo.json   flutter_app/assets/data/

cp emergency/python_backend/app.py                              python_backend/
cp emergency/python_backend/data/kavrepalanchok.json            python_backend/data/
```

No build files, themes, controllers, auth screens, splash, main.dart,
overpass_loader.py, astar.py, dijkstra.py, graph.py or hazard.py have
to be touched. They still work exactly as before.

If you only want a subset of the fixes (for example the road-following
routing without the Damkal feature) you can copy the OSRM
`routing_service.dart` and `map_widget.dart` on their own — the files
are deliberately kept independent so partial application is supported.

## 5. Files NOT inside emergency/

If you decide the overlay is not needed at all, simply ignore this
folder. The default project keeps working with its original behaviour.
The overlay is *additive* — it never removes a feature, only replaces
files that contained the bugs described above and adds the Damkal
files.

## 6. See also

* `docs/ENVIRONMENTAL_AND_IOT.md` — the requested write-up explaining
  *why* this project counts as both an environmental project and an
  IoT project.
