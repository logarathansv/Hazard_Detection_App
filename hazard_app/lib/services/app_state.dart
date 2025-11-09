import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/hazard.dart';
import 'api_service.dart';
import 'camera_service.dart';
import 'inference_manager.dart';
import 'location_service.dart';
import 'sensor_service.dart';
// tflite_service is used through InferenceManager; avoid direct import here

class AppState extends ChangeNotifier {
  bool aiEnabled = true;
  double confidenceThreshold = 0.80;
  String mqttBroker = 'broker.hivemq.com';
  final List<Hazard> hazardLog = <Hazard>[];

  // Services
  final CameraService cameraService = CameraService();
  ApiService? apiService;
  final LocationService locationService = LocationService();
  final SensorService sensorService = SensorService();
  String deviceId = 'device_${DateTime.now().millisecondsSinceEpoch}';
  Timer? _pollTimer;
  InferenceManager? inferenceManager;
  // Stream to notify UI about new local detections so UI can show popups/toasts
  final StreamController<Hazard> _detectionController = StreamController<Hazard>.broadcast();
  Stream<Hazard> get detectionStream => _detectionController.stream;
  bool _fetchingRemote = false;
  DateTime? _sessionStart;
  int _sessionCount = 0;

  /// Number of hazards detected during the current session (since startMonitoring)
  int get sessionHazardCount {
    // Prefer a tracked session counter for performance and to avoid timing
    // issues with async enrichment. Fallback to computing from the hazardLog
    // if session wasn't initialized.
    if (_sessionStart == null) {
      final start = DateTime.fromMillisecondsSinceEpoch(0);
      return hazardLog.where((h) => h.timestamp.isAfter(start) || h.timestamp.isAtSameMomentAs(start)).length;
    }
    return _sessionCount;
  }

  // DateTime _lastInference unused (kept for compatibility)
  // Sampling and buffering are handled by `InferenceManager` now.
  final int sampleIntervalMs = 200; // sample every 200ms (~5 FPS)
  final int bufferSeconds = 5; // keep 5s of pre-trigger frames (informational)

  void toggleAi() {
    aiEnabled = !aiEnabled;
    notifyListeners();
  }

  void setConfidence(double v) {
    confidenceThreshold = v;
    notifyListeners();
  }

  void setMqttBroker(String broker) {
    mqttBroker = broker;
    notifyListeners();
  }

  void addHazard(Hazard h) {
    // Insert immediately so UI lists update. We'll compute distance async
    // (if missing) and notify the detection stream once we have distance info.
    hazardLog.insert(0, h);
    // Update session counter if this hazard belongs to the current session.
    try {
      if (_sessionStart == null || h.timestamp.isAfter(_sessionStart!) || h.timestamp.isAtSameMomentAs(_sessionStart!)) {
        _sessionCount++;
      }
    } catch (_) {}
    notifyListeners();

    // If hazard already has distance info (e.g., from MQTT or caller), notify now.
    if (h.distanceMeters != null) {
      try {
        _detectionController.add(h);
      } catch (_) {}
    } else {
      // Fire-and-forget: compute distance asynchronously and update the stored hazard,
      // then notify listeners and the detection stream with the enriched hazard.
      Future(() async {
        try {
          final pos = await locationService.getPositionOrNull();
          if (pos != null) {
            final d = LocationService.distanceMeters(pos.latitude, pos.longitude, h.latitude, h.longitude);
            final enriched = h.copyWith(distanceMeters: d);
            // find the inserted hazard by matching timestamp/hazardType/coords
            final idx = hazardLog.indexWhere((e) => e.timestamp == h.timestamp && e.hazardType == h.hazardType && e.latitude == h.latitude && e.longitude == h.longitude);
            if (idx != -1) {
              hazardLog[idx] = enriched;
              notifyListeners();
            }
            try {
              _detectionController.add(enriched);
            } catch (_) {}
          } else {
            // no position available; still notify with original hazard
            try {
              _detectionController.add(h);
            } catch (_) {}
          }
        } catch (e) {
          // best-effort: notify with original hazard
          try {
            _detectionController.add(h);
          } catch (_) {}
        }
      });
    }

    // fetch remote hazards once on new detection to refresh nearby data
    if (apiService != null && !_fetchingRemote) {
      _fetchingRemote = true;
      fetchRemoteHazards().whenComplete(() => _fetchingRemote = false);
    }
  }

  void clearHazards() {
    hazardLog.clear();
    notifyListeners();
  }

  /// Start monitoring: load model, initialize camera and start processing frames.
  /// If [apiBaseUrl] is provided, ApiService will be created and used to post hazards.
  Future<void> startMonitoring({String? apiBaseUrl}) async {
    debugPrint('AppState: startMonitoring');
    if (apiBaseUrl != null && apiBaseUrl.isNotEmpty) {
      apiService = ApiService(baseUrl: apiBaseUrl);
    }

    // Initialize camera (InferenceManager will start the image stream)
    try {
      await cameraService.initialize();
      debugPrint('Camera initialized: ${cameraService.isInitialized}');
    } catch (e) {
      debugPrint('Camera init failed: $e');
    }

    // mark session start so UI can show session-only counts
    _sessionStart = DateTime.now();

    // start inference manager (it will load both models)
    inferenceManager = InferenceManager(
      cameraService: cameraService,
      sensorService: sensorService,
      locationService: locationService,
      apiService: apiService,
      deviceId: deviceId,
      onHazardReported: (h) => addHazard(h),
    );
    await inferenceManager!.start();

    // Start sensor system (InferenceManager will subscribe to the G-stream)
    try {
      sensorService.start();
    } catch (e) {
      debugPrint('Sensor start error: $e');
    }

    // Do not poll continuously. Instead, remote hazards will be fetched on-demand
    // when a local detection occurs (see addHazard).

    // compute buffer capacity (kept for backward compatibility but actual
    // sampling/buffering is performed by InferenceManager)
  }

  Future<void> stopMonitoring() async {
    debugPrint('AppState: stopMonitoring');
    try {
      await cameraService.stopImageStream();
    } catch (e) {
      debugPrint('stopImageStream error: $e');
    }
    try {
      await cameraService.dispose();
    } catch (e) {
      debugPrint('camera dispose error: $e');
    }
    try {
      sensorService.stop();
    } catch (e) {
      debugPrint('sensor stop error: $e');
    }
    try {
      _pollTimer?.cancel();
      _pollTimer = null;
    } catch (_) {}

    try {
      await _detectionController.close();
    } catch (_) {}
  }

  /// Fetch hazards from backend and merge into local hazardLog (dedupe by simple key)
  Future<void> fetchRemoteHazards() async {
    if (apiService == null) return;
    try {
      final List<Hazard> rem = await apiService!.getHazards();
      if (rem.isEmpty) return;
      final Set<String> existingKeys = hazardLog.map((h) => '${h.hazardType}_${h.latitude.toStringAsFixed(5)}_${h.longitude.toStringAsFixed(5)}_${h.confidence.toStringAsFixed(3)}').toSet();
      for (final h in rem.reversed) {
        final key = '${h.hazardType}_${h.latitude.toStringAsFixed(5)}_${h.longitude.toStringAsFixed(5)}_${h.confidence.toStringAsFixed(3)}';
        if (!existingKeys.contains(key)) {
          hazardLog.insert(0, h);
          existingKeys.add(key);
        }
      }
      notifyListeners();
    } catch (e) {
      debugPrint('fetchRemoteHazards error: $e');
    }
  }

  // Trigger handling is now done inside `InferenceManager` which has the
  // buffered pre/post frames and sensor subscriptions. Left here for
  // historical context but intentionally removed to avoid duplicate
  // processing.
}
