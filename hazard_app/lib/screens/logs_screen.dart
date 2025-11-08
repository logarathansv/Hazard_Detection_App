import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../services/app_state.dart';

class LogsScreen extends StatelessWidget {
  const LogsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    return Scaffold(
      appBar: AppBar(title: const Text('Hazard Logs'), actions: [IconButton(onPressed: () => appState.clearHazards(), icon: const Icon(Icons.clear_all))]),
      body: RefreshIndicator(
        onRefresh: () async => await appState.fetchRemoteHazards(),
        child: ListView.separated(
          itemCount: appState.hazardLog.length,
          separatorBuilder: (_, __) => const Divider(height: 1),
          itemBuilder: (ctx, i) {
            final h = appState.hazardLog[i];
            return ListTile(
              leading: const Icon(Icons.warning_amber),
              title: Text('${h.hazardType}  ${(h.confidence * 100).toStringAsFixed(0)}%'),
              subtitle: Text('At ${h.latitude.toStringAsFixed(5)}, ${h.longitude.toStringAsFixed(5)}  •  ${h.timestamp}'),
              trailing: Text(h.distanceMeters == null ? '' : '${h.distanceMeters!.toStringAsFixed(0)}m'),
            );
          },
        ),
      ),
    );
  }
}
