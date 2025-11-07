import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';

import '../models/hazard.dart';
import 'api_service.dart';
import 'camera_service.dart';
import 'location_service.dart';
import 'sensor_service.dart';
import 'tflite_service.dart';

class AppState extends ChangeNotifier {
  bool aiEnabled = true;
  double confidenceThreshold = 0.80;
  String mqttBroker = 'broker.hivemq.com';
  final List<Hazard> hazardLog = <Hazard>[];

  // Services
  final CameraService cameraService = CameraService();
  final TFLiteService tfliteService = TFLiteService();
  ApiService? apiService;
  final LocationService locationService = LocationService();
  final SensorService sensorService = SensorService();

  DateTime _lastInference = DateTime.fromMillisecondsSinceEpoch(0);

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
    hazardLog.insert(0, h);
    notifyListeners();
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

    try {
      await tfliteService.loadModel();
      debugPrint('Model loaded: ${tfliteService.isLoaded}');
    } catch (e) {
      debugPrint('Model load failed: $e');
    }

    try {
      await cameraService.initialize();
      debugPrint('Camera initialized: ${cameraService.isInitialized}');
    } catch (e) {
      debugPrint('Camera init failed: $e');
    }

    // Start sensor triggers (optional)
    try {
      sensorService.start();
    } catch (e) {
      debugPrint('Sensor start error: $e');
    }

    // Start processing frames
    try {
      await cameraService.startImageStream((CameraImage image) async {
        if (!aiEnabled) return;
        final now = DateTime.now();
        if (now.difference(_lastInference).inMilliseconds < 500) return; // throttle
        _lastInference = now;

        try {
          debugPrint('Processing frame ${image.width}x${image.height}');
          final rgb = cameraService.yuv420toRgb(image);
          final detections = await tfliteService.runOnImageBytes(
            rgbBytes: rgb,
            width: image.width,
            height: image.height,
            confidenceThreshold: confidenceThreshold,
          );

          debugPrint('Detections count: ${detections.length}');

          final position = await locationService.getPositionOrNull();
          for (final d in detections) {
            final hazard = Hazard(
              hazardType: d.label,
              latitude: position?.latitude ?? 0.0,
              longitude: position?.longitude ?? 0.0,
              confidence: d.confidence,
              severity: d.confidence >= 0.9 ? 'high' : (d.confidence >= 0.8 ? 'medium' : 'low'),
              timestamp: DateTime.now(),
            );
            addHazard(hazard);
            debugPrint('Hazard detected: ${hazard.hazardType} confidence=${hazard.confidence}');

            if (apiService != null) {
              final ok = await apiService!.postHazard(hazard);
              debugPrint('Posted hazard to API (ok=$ok)');
            }
          }
        } catch (e) {
          debugPrint('Frame processing error: $e');
        }
      });
    } catch (e) {
      debugPrint('startImageStream failed: $e');
    }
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
  }
}
