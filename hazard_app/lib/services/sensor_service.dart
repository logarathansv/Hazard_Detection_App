import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

class SensorService {
  static const double gForceTrigger = 3.0; // configurable
  static const Duration cooldown = Duration(seconds: 5);

  final StreamController<void> _triggerController = StreamController.broadcast();
  Stream<void> get triggerStream => _triggerController.stream;
  final StreamController<double> _gController = StreamController.broadcast();
  Stream<double> get gStream => _gController.stream;

  StreamSubscription<AccelerometerEvent>? _accelSub;
  DateTime _lastTrigger = DateTime.fromMillisecondsSinceEpoch(0);
  bool _running = false;

  void start() {
    if (_running) return;
    _running = true;
    debugPrint('SensorService: starting accelerometer stream');
    _accelSub = accelerometerEventStream().listen((e) {
      final double g = _computeG(e.x, e.y, e.z);
      final DateTime now = DateTime.now();
      if (g >= gForceTrigger && now.difference(_lastTrigger) >= cooldown) {
        _lastTrigger = now;
        _triggerController.add(null);
      }
      // always push g value for external listeners
      try {
        _gController.add(g);
      } catch (_) {}
    }, onError: (err) {
      debugPrint('SensorService: accelerometer stream error: $err');
      // attempt to recover after a short delay
      _running = false;
      Future.delayed(const Duration(seconds: 1), () {
        try {
          start();
        } catch (_) {}
      });
    }, onDone: () {
      debugPrint('SensorService: accelerometer stream done');
      _running = false;
    }, cancelOnError: true);
  }

  void stop() {
    debugPrint('SensorService: stopping accelerometer stream');
    _accelSub?.cancel();
    _accelSub = null;
    _running = false;
  }

  double _computeG(double x, double y, double z) {
    // Normalize by 9.81 to get Gs
    final double norm = sqrt(x * x + y * y + z * z);
    return norm / 9.81;
  }

  void dispose() {
    stop();
    _triggerController.close();
    _gController.close();
  }
}
