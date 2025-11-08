import 'dart:async';

// dart:typed_data removed - not used directly here

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../models/hazard.dart';
// api_service is used through AppState when needed
import '../services/app_state.dart';
import '../services/location_service.dart';
import '../services/mqtt_service.dart';
import '../widgets/detection_overlay.dart';
import '../widgets/hazard_popup.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  MqttService? _mqttService;
  List<DetectionBox> _boxes = const [];
  bool _cameraReady = false;
  StreamSubscription<Hazard>? _detectionSub;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _mockDetect(BuildContext context, String type) async {
    final appState = context.read<AppState>();
    final pos = await appState.locationService.getPositionOrNull();
    final latitude = pos?.latitude ?? 12.9716;
    final longitude = pos?.longitude ?? 80.2520; // default near Chennai

    final hazard = Hazard(
      hazardType: type,
      latitude: latitude + (type == 'accident' ? 0.001 : (type == 'pothole' ? 0.0005 : 0.0)),
      longitude: longitude + (type == 'pothole' ? 0.001 : (type == 'crack' ? 0.0007 : 0.0)),
      confidence: type == 'accident' ? 0.95 : (type == 'pothole' ? 0.85 : 0.7),
      severity: type == 'accident' ? 'high' : (type == 'pothole' ? 'medium' : 'low'),
      timestamp: DateTime.now(),
    );

    // compute distance if we have a current position and include it immediately
    Hazard toAdd = hazard;
    if (pos != null) {
      final d = LocationService.distanceMeters(pos.latitude, pos.longitude, hazard.latitude, hazard.longitude);
      toAdd = hazard.copyWith(distanceMeters: d);
    }

    // Add locally and attempt to post; detectionStream will show popup (with distance)
    appState.addHazard(toAdd);

    // Try post if API configured
    final ok = await appState.apiService?.postHazard(toAdd, deviceId: appState.deviceId) ?? false;
    if (!ok) {
      // show offline/local saved toast
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved locally (no backend)')));
    }
  }

  Future<void> _init() async {
    final appState = context.read<AppState>();
    // Start centralized monitoring which will initialize camera and models.
    await appState.startMonitoring(apiBaseUrl: 'http://192.168.43.185:8000');
    setState(() => _cameraReady = appState.cameraService.isInitialized);
    _setupMqtt();
    // subscribe to local detection events to show popup/toast and simulate sending
    _detectionSub = appState.detectionStream.listen((h) async {
      if (!mounted) return;
      final String dist = h.distanceMeters == null ? '' : ' (${h.distanceMeters!.toStringAsFixed(0)} m)';
      // brief dialog to inform user and simulate sending to nearby vehicles with actions
      final reroute = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Hazard detected'),
          content: Text('Detected ${h.hazardType}$dist — sending message to nearby vehicles.'),
          actions: [
            TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('Ignore')),
            TextButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('Reroute')),
          ],
        ),
      );
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Detected ${h.hazardType} — notifying nearby vehicles$dist')));
      if (reroute == true) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Rerouting...')));
      }
    });
  }

  Future<void> _setupMqtt() async {
    final appState = context.read<AppState>();
    _mqttService = MqttService(broker: appState.mqttBroker);
    await _mqttService!.connect(onHazard: (h) async {
      final pos = await appState.locationService.getPositionOrNull();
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

  @override
  void dispose() {
    // Centralized services (camera, sensors) are owned by AppState/InferenceManager.
    _mqttService?.disconnect();
    _detectionSub?.cancel();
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
                CameraPreview(context.read<AppState>().cameraService.controller!),
                if (context.read<AppState>().cameraService.previewSize != null)
                  DetectionOverlay(
                    detections: _boxes,
                    previewSize: context.read<AppState>().cameraService.previewSize!,
                  ),
                Positioned(
                  left: 16,
                  bottom: 16,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(8)),
                    child: Text('Detections (session): ${appState.sessionHazardCount}', style: const TextStyle(color: Colors.white)),
                  ),
                ),
                // Mock controls
                Positioned(
                  right: 16,
                  bottom: 16,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FloatingActionButton.small(
                        heroTag: 'mock_pothole',
                        onPressed: () => _mockDetect(context, 'pothole'),
                        backgroundColor: Colors.orange,
                        child: const Icon(Icons.crop_square),
                      ),
                      const SizedBox(height: 8),
                      FloatingActionButton.small(
                        heroTag: 'mock_crack',
                        onPressed: () => _mockDetect(context, 'crack'),
                        backgroundColor: Colors.brown,
                        child: const Icon(Icons.grass),
                      ),
                      const SizedBox(height: 8),
                      FloatingActionButton.small(
                        heroTag: 'mock_accident',
                        onPressed: () => _mockDetect(context, 'accident'),
                        backgroundColor: Colors.red,
                        child: const Icon(Icons.car_crash),
                      ),
                    ],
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
