import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/hazard.dart';
import '../services/app_state.dart';
import '../services/api_service.dart';
import '../services/camera_service.dart';
import '../services/location_service.dart';
import '../services/mqtt_service.dart';
import '../services/sensor_service.dart';
import '../services/tflite_service.dart';
import '../widgets/detection_overlay.dart';
import '../widgets/hazard_popup.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final CameraService _cameraService = CameraService();
  final TFLiteService _tfliteService = TFLiteService();
  final SensorService _sensorService = SensorService();
  final LocationService _locationService = LocationService();
  MqttService? _mqttService;
  late final ApiService _apiService;

  StreamSubscription<void>? _triggerSub;
  List<DetectionBox> _boxes = const [];
  bool _cameraReady = false;

  @override
  void initState() {
    super.initState();
    _apiService = ApiService(baseUrl: 'http://10.230.69.41:8000');
    _init();
  }

  Future<void> _init() async {
    final appState = context.read<AppState>();
    await _tfliteService.loadModel();
    await _cameraService.initialize();
    setState(() => _cameraReady = true);
    _sensorService.start();
    _triggerSub = _sensorService.triggerStream.listen((_) async {
      if (!appState.aiEnabled) return;
      await _runOneInference();
    });
    _setupMqtt();
  }

  Future<void> _setupMqtt() async {
    final appState = context.read<AppState>();
    _mqttService = MqttService(broker: appState.mqttBroker);
    await _mqttService!.connect(onHazard: (h) async {
      final pos = await _locationService.getPositionOrNull();
      if (pos != null) {
        final d = LocationService.distanceMeters(pos.latitude, pos.longitude, h.latitude, h.longitude);
        final hh = h.copyWith(distanceMeters: d);
        if (d <= 500) {
          if (mounted) await showHazardPopup(context, hh);
        }
        appState.addHazard(hh);
      } else {
        appState.addHazard(h);
      }
    });
  }

  Future<void> _runOneInference() async {
    if (!_cameraService.isInitialized) return;
    final controller = _cameraService.controller!;
    if (controller.value.isStreamingImages) return; // ensure single
    await _cameraService.startImageStream((CameraImage img) async {
      await _cameraService.stopImageStream();
      // Convert to RGB bytes (placeholder empty conversion)
      final Uint8List rgb = _cameraService.yuv420toRgb(img);
      final results = await _tfliteService.runOnImageBytes(
        rgbBytes: rgb,
        width: img.width,
        height: img.height,
        confidenceThreshold: context.read<AppState>().confidenceThreshold,
      );
      if (!mounted) return;
      final List<DetectionBox> boxes = results.map((r) {
        final rect = Rect.fromLTRB(r.box.left, r.box.top, r.box.right, r.box.bottom);
        return DetectionBox(rect: rect, label: r.label, confidence: r.confidence);
      }).toList();
      setState(() => _boxes = boxes);

      if (boxes.isNotEmpty) {
        final best = boxes.reduce((a, b) => a.confidence >= b.confidence ? a : b);
        final pos = await _locationService.getPositionOrNull();
        final hazard = Hazard(
          hazardType: best.label,
          latitude: pos?.latitude ?? 0,
          longitude: pos?.longitude ?? 0,
          confidence: best.confidence,
          severity: best.confidence >= 0.9 ? 'high' : best.confidence >= 0.8 ? 'medium' : 'low',
          timestamp: DateTime.now(),
        );
        final ok = await _apiService.postHazard(hazard);
        if (ok && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Hazard uploaded')));
        }
        if (mounted) context.read<AppState>().addHazard(hazard);
      }
    });
  }

  @override
  void dispose() {
    _triggerSub?.cancel();
    _sensorService.dispose();
    _mqttService?.disconnect();
    _cameraService.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(
        title: const Text('A.V.I.D. Dashboard'),
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              child: Row(
                children: [
                  Icon(appState.aiEnabled ? Icons.bolt : Icons.power_settings_new, color: appState.aiEnabled ? Colors.green : Colors.grey),
                  const SizedBox(width: 4),
                  Text(appState.aiEnabled ? 'AI ON' : 'AI OFF'),
                ],
              ),
            ),
          )
        ],
      ),
      body: !_cameraReady
          ? const Center(child: CircularProgressIndicator())
          : Stack(
              fit: StackFit.expand,
              children: [
                CameraPreview(_cameraService.controller!),
                if (_cameraService.previewSize != null)
                  DetectionOverlay(
                    detections: _boxes,
                    previewSize: _cameraService.previewSize!,
                  ),
                Positioned(
                  left: 16,
                  bottom: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                    child: Text('Detections: ${_boxes.length}', style: const TextStyle(color: Colors.white)),
                  ),
                )
              ],
            ),
      floatingActionButton: FloatingActionButton(
        onPressed: () {
          appState.toggleAi();
        },
        child: Icon(appState.aiEnabled ? Icons.pause : Icons.play_arrow),
      ),
    );
  }
}


