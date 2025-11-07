import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_state.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final TextEditingController brokerCtrl = TextEditingController(text: appState.mqttBroker);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('Confidence Threshold'),
          Slider(
            min: 0.5,
            max: 1.0,
            divisions: 50,
            value: appState.confidenceThreshold,
            label: appState.confidenceThreshold.toStringAsFixed(2),
            onChanged: (v) => appState.setConfidence(v),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: brokerCtrl,
            decoration: const InputDecoration(labelText: 'MQTT Broker', border: OutlineInputBorder()),
            onSubmitted: (v) => appState.setMqttBroker(v.trim()),
          ),
          const SizedBox(height: 16),
          SwitchListTile(
            title: const Text('Edge AI Mode'),
            value: appState.aiEnabled,
            onChanged: (_) => appState.toggleAi(),
          ),
          const SizedBox(height: 16),
          ElevatedButton.icon(
            onPressed: () => appState.clearHazards(),
            icon: const Icon(Icons.delete_sweep),
            label: const Text('Clear detection logs'),
          )
        ],
      ),
    );
  }
}


