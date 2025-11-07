import 'dart:convert';

import 'package:mqtt_client/mqtt_client.dart';
import 'package:mqtt_client/mqtt_server_client.dart';

import '../models/hazard.dart';

typedef HazardCallback = void Function(Hazard hazard);

class MqttService {
  final String broker;
  final int port;
  final String topic;

  MqttServerClient? _client;

  MqttService({
    required this.broker,
    this.port = 1883,
    this.topic = 'hazards/alerts/#',
  });

  Future<void> connect({HazardCallback? onHazard}) async {
    final client = MqttServerClient(broker, 'avid_${DateTime.now().millisecondsSinceEpoch}');
    client.port = port;
    client.keepAlivePeriod = 20;
    client.logging(on: false);
    client.onConnected = () {};
    client.onDisconnected = () {};
    client.onSubscribed = (t) {};
    client.secure = false;

    _client = client;
    try {
      await client.connect();
      client.subscribe(topic, MqttQos.atLeastOnce);
      client.updates?.listen((events) {
        for (final e in events) {
          final recMess = e.payload as MqttPublishMessage;
          final pt = MqttPublishPayload.bytesToStringAsString(recMess.payload.message);
          try {
            final Map<String, dynamic> map = jsonDecode(pt) as Map<String, dynamic>;
            final hazard = Hazard.fromJson(map);
            if (onHazard != null) onHazard(hazard);
          } catch (_) {
            // ignore invalid
          }
        }
      });
    } catch (_) {
      try {
        client.disconnect();
      } catch (_) {}
    }
  }

  void disconnect() {
    _client?.disconnect();
    _client = null;
  }
}


