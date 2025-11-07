import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:provider/provider.dart';

import '../services/app_state.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  GoogleMapController? _controller;

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final markers = appState.hazardLog.map((h) => Marker(
          markerId: MarkerId('${h.timestamp.microsecondsSinceEpoch}_${h.hazardType}'),
          position: LatLng(h.latitude, h.longitude),
          infoWindow: InfoWindow(title: h.hazardType, snippet: 'Severity: ${h.severity}'),
        ));
    return Scaffold(
      appBar: AppBar(title: const Text('Map')),
      body: GoogleMap(
        initialCameraPosition: const CameraPosition(target: LatLng(12.9716, 77.5946), zoom: 12),
        markers: Set.of(markers),
        onMapCreated: (c) => _controller = c,
        myLocationEnabled: true,
      ),
    );
  }
}


