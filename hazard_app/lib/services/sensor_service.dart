import 'dart:async';
import 'dart:math';

import 'package:sensors_plus/sensors_plus.dart';

class SensorService {
  static const double gForceTrigger = 3.0; // configurable
  static const Duration cooldown = Duration(seconds: 5);

  final StreamController<void> _triggerController = StreamController.broadcast();
  Stream<void> get triggerStream => _triggerController.stream;

  StreamSubscription<AccelerometerEvent>? _accelSub;
  DateTime _lastTrigger = DateTime.fromMillisecondsSinceEpoch(0);

  void start() {
    _accelSub = accelerometerEventStream().listen((e) {
      final double g = _computeG(e.x, e.y, e.z);
      final DateTime now = DateTime.now();
      if (g >= gForceTrigger && now.difference(_lastTrigger) >= cooldown) {
        _lastTrigger = now;
        _triggerController.add(null);
      }
    });
  }

  void stop() {
    _accelSub?.cancel();
    _accelSub = null;
  }

  double _computeG(double x, double y, double z) {
    // Normalize by 9.81 to get Gs
    final double norm = sqrt(x * x + y * y + z * z);
    return norm / 9.81;
  }

  void dispose() {
    stop();
    _triggerController.close();
  }
}


