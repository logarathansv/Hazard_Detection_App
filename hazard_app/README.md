# Hazard Detection App (hazard_app)

A Flutter mobile application for on-device road hazard and accident detection.
This repository contains the frontend mobile app used in the hackathon demo. The
app performs camera-based inference using two TFLite models, listens to
accelerometer events to detect impacts, shows hazards on a map (Google Maps or
an OpenStreetMap-based mock map), and broadcasts detections to nearby devices
via MQTT.

---

## Key features

-   On-device machine learning inference using TFLite
    -   Separate models for road-hazard detection (potholes/cracks/manholes) and
        accident detection (run on strong G-force triggers).
-   Sensor-driven accident triggering using the device accelerometer (G-magnitude)
-   Map view showing detected hazards:
    -   Real Google map mode (requires Google Maps API/configuration)
    -   Mock mode using OpenStreetMap tiles (`flutter_map`) for offline/demo use
-   Demo controls (mock-detection buttons) for hackathon presentations
-   Session-only detection counts and in-UI popups when new detections are made
-   Broadcast detections to nearby devices using MQTT
-   Robustness improvements: NNAPI fallback, buffered/burst inference to avoid
    UI stalls, resilient sensor subscriptions

## Tech stack

-   Flutter (Dart)
-   tflite_flutter for on-device model inference
-   sensors_plus for accelerometer access
-   camera for camera preview and frame capture
-   geolocator (or custom LocationService wrapper) for location lookups
-   google_maps_flutter for production map mode
-   flutter_map + latlong2 for OpenStreetMap mock mode
-   mqtt_client for MQTT publish/subscriptions
-   http package for REST backend calls

## Repository layout (important files)

-   `lib/main.dart` — app entry point
-   `lib/screens/home_screen.dart` — home UI, camera preview, detection controls
-   `lib/screens/map_screen.dart` — map UI (GoogleMap and flutter_map mock-mode)
-   `lib/services/inference_manager.dart` — orchestrates camera, buffering,
    and both TFLite models (hazard + accident)
-   `lib/services/tflite_service.dart` — TFLite interpreter wrapper (NNAPI toggle)
-   `lib/services/sensor_service.dart` — accelerometer subscriptions and triggers
-   `lib/services/mqtt_service.dart` — MQTT publish/subscribe helpers
-   `lib/services/app_state.dart` — central app state, detection stream, hazard log
-   `lib/models/hazard.dart` — Hazard model, JSON parsing and payload formatting
-   `assets/` — contains TFLite models and label files:
    -   `accident_model.tflite`
    -   `road_hazard_model.tflite`
    -   `accident_labels.txt`
    -   `hazard_labels.txt`

## How it works (high level)

1. The app initializes camera, sensors, and loads both TFLite models. The
   hazard model is used for frame-based detection (on-demand/bursts). The
   accident model is run only after a strong G trigger from the accelerometer.
2. Camera frames are buffered; the inference manager runs short bursts of
   hazard inferences to avoid per-frame synchronous inference (prevents UI
   stalls). The accident model is run on buffered frames surrounding a G-event
   (pre/post buffer).
3. When a detection is confirmed, the app:
    - Adds a `Hazard` entry to the local hazard log (session persisted in-memory)
    - Shows a popup snackbar/dialog to the user with distance and action
    - Publishes the detection over MQTT (topic `hazards/alerts/<type>`) so
      nearby devices can receive it
    - Optionally sends the detection to a backend REST API (if configured)
4. The Map screen displays hazards from the local hazard log. Toggle the mock
   map (OpenStreetMap) from the app bar for demos without Google Maps keys.

## Quick start (development)

Prerequisites:

-   Flutter SDK (follow https://flutter.dev/docs/get-started/install)
-   A connected device or emulator with camera & sensors (emulator may not
    simulate accelerometer well)

From the project root (`hazard_app/`) run:

```cmd
flutter pub get
flutter run
```

Notes:

-   If you added/changed dependencies (e.g., `flutter_map`, `latlong2`) be sure
    to run `flutter pub get` before building.
-   On Android, the app will request camera and location permissions at runtime.
    Grant them when prompted.

## Demo / Hackathon checklist

-   Start the app on a device with camera access.
-   Open the Home screen to show camera preview. Use mock detection buttons to
    simulate pothole/crack/accident if needed.
-   Trigger a simulated accident by pressing the mock 'Accident' button or
    physically generate an impact (be careful) to invoke the accident model.
-   Observe the popup notifying detection and that the app publishes via MQTT.
-   Switch to Map screen and toggle mock map to view OpenStreetMap tiles and
    mock markers (use the "Mock Chennai hazards" button to populate sample
    hazards).
-   Record short clips for the presentation: Home detection, Map toggle, MQTT
    publish (show broker/logs if available).

## Configuration & runtime notes

-   Models: stored in `assets/`. Replacing the model files requires matching
    input shapes and possibly adjusting preprocessing in the inference code.
-   NNAPI delegate: the app attempts to use NNAPI for acceleration and falls
    back to CPU if NNAPI causes interpreter errors. If you see delegate errors
    in logs, the fallback path will retry with NNAPI disabled.
-   Map mode: Toggle mock map in the Map screen app bar. `flutter_map` uses
    OpenStreetMap tiles and does not need a Google API key — good for demos.
-   MQTT broker: configure connection parameters in `lib/services/mqtt_service.dart`.
    For local testing, use a public broker or a local Mosquitto instance.

## Troubleshooting

-   UI freezes / repeated TFLite logs: this happens if per-frame synchronous
    inference runs. The codebase uses buffered sampling + burst inference to
    avoid blocking the UI thread. If you still see repeated model logs,
    check `lib/services/inference_manager.dart` for guards like `handlingEvent`.
-   Missing `flutter_map` imports or build errors after dependency edits:
    run `flutter pub get` then `flutter clean` and rebuild.
-   MQTT publish not received: check your broker URL/port, and ensure devices are
    subscribed to the same topic. The app publishes to `hazards/alerts/<type>`.

## Tests

-   There is a basic widget test in `test/widget_test.dart`. Add unit tests for
    services if you change important logic (e.g., inference/buffering/sensor
    thresholds).

## Notes & future work

-   For high-frequency production-grade inference consider moving model runs to
    a background isolate to avoid any main-thread stalls.
-   Persist hazard log (local DB) for cross-session history and sync with
    backend for long-term storage.
-   Improve MQTT handling to ignore self-published messages and handle QoS
    edge-cases.

## Contributing

Open an issue or submit a PR. Keep changes scoped and add tests where possible.

---

If you want, I can also generate a short README section specific to running
with Google Maps (including where to add the API key) or a sample `mosquitto`
docker-compose snippet for an MQTT broker used in demos.
