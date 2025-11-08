import 'dart:async';

import 'package:flutter/foundation.dart';

import '../models/hazard.dart';
import 'api_service.dart';
import 'camera_service.dart';
import 'location_service.dart';
import 'sensor_service.dart';
import 'tflite_service.dart';

/// InferenceManager coordinates two models: accident and road-hazard.
/// - Accident model: temporal (pre/post buffering) -- model asset: assets/accident_model.tflite
/// - Hazard model: frame-based, runs continuously or on bumps -- model asset: assets/road_hazard_model.tflite
///
/// This class buffers sampled frames, listens to sensor G-values and triggers the
/// appropriate inference pipelines and reporting.
class InferenceManager {
  final CameraService cameraService;
  final SensorService sensorService;
  final ApiService? apiService;
  final LocationService locationService;
  final String deviceId;
  // Callback to notify the app (UI/state) when a hazard is reported.
  final void Function(Hazard) onHazardReported;

  // Models
  final TFLiteService _accident = TFLiteService();
  final TFLiteService _hazard = TFLiteService();

  // sampling
  final int sampleIntervalMs;
  final int preSeconds;
  final int postSeconds;
  late final int _preCapacity;

  // (was) prevent overlapping hazard inference calls — now unused because
  // per-frame inference runs were removed in favor of on-demand/burst checks.
  // cooldown to avoid re-triggering accident handling repeatedly
  DateTime _lastAccidentHandled = DateTime.fromMillisecondsSinceEpoch(0);
  final int accidentCooldownSeconds;

  // frame buffers (frames resized to model input)
  final List<Uint8List> _ring = [];
  final List<Uint8List> _postBuffer = [];
  DateTime _lastSample = DateTime.fromMillisecondsSinceEpoch(0);

  // control
  StreamSubscription<double>? _gSub;
  bool _recordingPost = false;
  bool _handlingEvent = false;

  InferenceManager({
    required this.cameraService,
    required this.sensorService,
    required this.locationService,
    this.apiService,
    required this.deviceId,
    required this.onHazardReported,
    this.sampleIntervalMs = 500,
    this.preSeconds = 6,
    this.postSeconds = 6,
    this.accidentCooldownSeconds = 15,
  }) {
    _preCapacity = (preSeconds * (1000 ~/ sampleIntervalMs));
  }

  Future<void> start() async {
    // load models
    // Attempt to load both models. If delegate issues occur (NNAPI), retry with NNAPI disabled.
    try {
      await _accident.loadModel(modelAsset: 'assets/accident_model.tflite', labelsAsset: 'assets/accident_labels.txt');
      debugPrint('Accident model loaded: ${_accident.isLoaded}');
    } catch (e) {
      debugPrint('Accident model initial load failed: $e -- retrying with NNAPI disabled');
      try {
        await _accident.loadModel(modelAsset: 'assets/accident_model.tflite', labelsAsset: 'assets/accident_labels.txt', useNnApi: false);
        debugPrint('Accident model loaded on retry (NNAPI disabled): ${_accident.isLoaded}');
      } catch (e2) {
        debugPrint('Accident model retry failed: $e2');
      }
    }

    try {
      await _hazard.loadModel(modelAsset: 'assets/road_hazard_model.tflite', labelsAsset: 'assets/hazard_labels.txt');
      debugPrint('Hazard model loaded: ${_hazard.isLoaded}');
    } catch (e) {
      debugPrint('Hazard model initial load failed: $e -- retrying with NNAPI disabled');
      try {
        await _hazard.loadModel(modelAsset: 'assets/road_hazard_model.tflite', labelsAsset: 'assets/hazard_labels.txt', useNnApi: false);
        debugPrint('Hazard model loaded on retry (NNAPI disabled): ${_hazard.isLoaded}');
      } catch (e2) {
        debugPrint('Hazard model retry failed: $e2');
      }
    }

    // ensure camera initialized externally (AppState should init)

    // subscribe to g stream with defensive error logging so we can recover
    _gSub = sensorService.gStream.listen(
      _onG,
      onError: (e) {
        debugPrint('InferenceManager: gStream error: $e');
      },
      onDone: () {
        debugPrint('InferenceManager: gStream done');
      },
      cancelOnError: false,
    );

    // start camera sampling stream
    await cameraService.startImageStream((image) async {
      final now = DateTime.now();
      if (now.difference(_lastSample).inMilliseconds < sampleIntervalMs) return;
      _lastSample = now;

      try {
        final rgb = cameraService.yuv420toRgb(image);
        // prefer hazard model input size (both models expect 640x640)
        final modelShape = _hazard.getModelInputShape() ?? _accident.getModelInputShape();
        Uint8List prepared = rgb;
        if (modelShape != null) {
          final int dstH = modelShape[0];
          final int dstW = modelShape[1];
          prepared = _hazard.resizeRgbTo(image.width, image.height, rgb, dstW, dstH);
        }

        _ring.add(prepared);
        if (_ring.length > _preCapacity) _ring.removeAt(0);
        if (_recordingPost) _postBuffer.add(prepared);

        // Buffer frames for later processing. We intentionally do NOT run
        // per-frame hazard inference here to avoid blocking the UI thread
        // and causing ANRs. Hazard detection is performed on-demand via
        // sensor-triggered bursts (_runHazardBurst) or when UI requests a
        // single-frame check (runHazardOnLatest/runHazardOnBytes).
      } catch (e) {
        debugPrint('Sampling error: $e');
      }
    });
  }

  Future<void> stop() async {
    try {
      await cameraService.stopImageStream();
    } catch (_) {}
    await _gSub?.cancel();
  }

  Future<void> _onG(double g) async {
    // decision thresholds
    if (g >= 6.0) {
      // strong impact => accident flow
      // apply cooldown to prevent repeated handling
      final now = DateTime.now();
      if (now.difference(_lastAccidentHandled).inSeconds < accidentCooldownSeconds) {
        debugPrint('InferenceManager: strong impact ignored due to cooldown');
        return;
      }
      _lastAccidentHandled = DateTime.now();
      debugPrint('InferenceManager: strong impact g=$g -> running accident flow');
      await _handleAccidentEvent();
    } else if (g >= 3.0) {
      // moderate bump -> hazard flow: schedule a non-blocking burst check.
      // We deliberately do NOT await the burst so the sensor callback returns quickly.
      debugPrint('InferenceManager: moderate bump g=$g -> scheduling hazard check');
      unawaited(_runHazardBurst());
    }
  }

  // Per-frame hazard inference was removed to avoid UI thread blocking.
  // Use runHazardOnLatest/runHazardOnBytes or _runHazardBurst for on-demand checks.

  /// Public wrapper so other parts of the app (UI) can run a single-frame
  /// hazard inference against the hazard model managed here.
  Future<List<DetectionResult>> runHazardOnBytes(Uint8List rgbBytes, {required int width, required int height, double confidenceThreshold = 0.6}) async {
    return await _hazard.runOnImageBytes(rgbBytes: rgbBytes, width: width, height: height, confidenceThreshold: confidenceThreshold);
  }

  /// Run hazard inference on the most recently buffered frame (if any).
  Future<List<DetectionResult>> runHazardOnLatest({double confidenceThreshold = 0.6}) async {
    if (_ring.isEmpty) return const [];
    final latest = _ring.last;
    final modelShape = _hazard.getModelInputShape() ?? _accident.getModelInputShape();
    final int w = modelShape != null ? modelShape[1] : 640;
    final int h = modelShape != null ? modelShape[0] : 640;
    return runHazardOnBytes(latest, width: w, height: h, confidenceThreshold: confidenceThreshold);
  }

  Future<void> _runHazardBurst() async {
    if (_handlingEvent) return;
    _handlingEvent = true;
    try {
      // Limit the number of frames to analyze to avoid blocking the UI/ANR.
      // Sample up to maxFrames evenly from the most recent frames.
      const int maxFrames = 8;
      final allFrames = List<Uint8List>.from(_ring);
      if (allFrames.isEmpty) return;

      final int take = allFrames.length < maxFrames ? allFrames.length : maxFrames;
      // pick `take` frames evenly from the tail of the buffer
      final List<Uint8List> frames = [];
      final int startIndex = allFrames.length - take;
      for (int i = 0; i < take; i++) {
        frames.add(allFrames[startIndex + i]);
      }

      double bestScore = 0.0;
      String bestLabel = 'unknown';

      for (final f in frames) {
        try {
          final res = await _hazard.runOnImageBytes(rgbBytes: f, width: 640, height: 640, confidenceThreshold: 0.5);
          for (final r in res) {
            if (r.confidence > bestScore) {
              bestScore = r.confidence;
              bestLabel = r.label;
            }
          }
        } catch (e) {
          debugPrint('Burst frame inference error: $e');
        }

        // yield to the event loop so UI can process input and avoid long GC pauses
        await Future.delayed(const Duration(milliseconds: 20));
      }

      if (bestScore >= 0.5) {
        debugPrint('Burst hazard confirmed: $bestLabel $bestScore');
        unawaited(_reportHazard(bestLabel, bestScore));
      } else {
        debugPrint('Burst hazard not confirmed (best=$bestScore)');
      }
    } finally {
      _handlingEvent = false;
    }
  }

  Future<void> _handleAccidentEvent() async {
    if (_handlingEvent) return;
    _handlingEvent = true;
    try {
      // copy pre-buffer
      final pre = List<Uint8List>.from(_ring);
      _postBuffer.clear();
      _recordingPost = true;
      // wait for postSeconds
      await Future.delayed(Duration(seconds: postSeconds));
      _recordingPost = false;
      final post = List<Uint8List>.from(_postBuffer);

      final frames = <Uint8List>[]
        ..addAll(pre)
        ..addAll(post);
      debugPrint('Accident: processing ${frames.length} frames (pre:${pre.length}, post:${post.length})');

      // run accident model across frames and aggregate
      double bestScore = 0.0;
      for (final f in frames) {
        try {
          final res = await _accident.runOnImageBytes(rgbBytes: f, width: 640, height: 640, confidenceThreshold: 0.3);
          for (final r in res) {
            if (r.confidence > bestScore) bestScore = r.confidence;
          }
        } catch (e) {
          debugPrint('Accident inference error: $e');
        }
      }

      debugPrint('Accident aggregated bestScore=$bestScore');

      if (bestScore >= 0.8) {
        // report accident
        await _reportHazard('accident', bestScore, isAccident: true, frames: frames);
      } else {
        // fallback: run hazard model across frames and report if found
        double bestHaz = 0.0;
        String bestLabel = 'unknown';
        for (final f in frames) {
          final res = await _hazard.runOnImageBytes(rgbBytes: f, width: 640, height: 640, confidenceThreshold: 0.3);
          for (final r in res) {
            if (r.confidence > bestHaz) {
              bestHaz = r.confidence;
              bestLabel = r.label;
            }
          }
        }
        if (bestHaz >= 0.8) {
          await _reportHazard(bestLabel, bestHaz);
        } else {
          debugPrint('No significant hazard found after accident check');
        }
      }
    } finally {
      _handlingEvent = false;
    }
  }

  Future<void> _reportHazard(String label, double confidence, {bool isAccident = false, List<Uint8List>? frames}) async {
    final pos = await locationService.getPositionOrNull();
    final hazard = Hazard(
      hazardType: isAccident ? 'accident' : label,
      latitude: pos?.latitude ?? 0.0,
      longitude: pos?.longitude ?? 0.0,
      confidence: confidence,
      severity: confidence >= 0.9 ? 'high' : (confidence >= 0.8 ? 'medium' : 'low'),
      timestamp: DateTime.now(),
    );

    // insert locally via ApiService or callback (app should add to UI)
    if (apiService != null) {
      try {
        await apiService!.postHazard(hazard, deviceId: deviceId);
        debugPrint('Reported $label to API');
        // TODO: optionally upload frames/video as part of report in future
      } catch (e) {
        debugPrint('Failed to post hazard: $e');
      }
    } else {
      debugPrint('No API configured; local detection: ${hazard.hazardType} ${hazard.confidence}');
    }

    // Notify app/UI about the detected hazard so it can be added to the
    // hazard log and trigger popups/toasts/MQTT publishing.
    try {
      onHazardReported(hazard);
    } catch (e) {
      debugPrint('onHazardReported callback error: $e');
    }
  }
}
