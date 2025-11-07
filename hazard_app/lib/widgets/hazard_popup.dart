import 'package:flutter/material.dart';
import '../models/hazard.dart';

Future<void> showHazardPopup(BuildContext context, Hazard hazard) async {
  final String distanceText = hazard.distanceMeters == null
      ? ''
      : "${hazard.distanceMeters!.toStringAsFixed(0)} m";
  await showDialog(
    context: context,
    builder: (ctx) {
      return AlertDialog(
        title: const Text('⚠️ Hazard Nearby'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Type: ${hazard.hazardType}')
                ,
            Text('Severity: ${hazard.severity}')
                ,
            if (distanceText.isNotEmpty) Text('Distance: $distanceText')
                ,
            Text('Confidence: ${(hazard.confidence * 100).toStringAsFixed(0)}%')
                ,
            Text('Time: ${hazard.timestamp.toLocal()}')
                ,
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('OK'),
          ),
        ],
      );
    },
  );
}


