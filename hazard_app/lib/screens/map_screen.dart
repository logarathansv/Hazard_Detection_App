import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart' as gmaps;
import 'package:latlong2/latlong.dart' as ll;
import 'package:provider/provider.dart';

import '../models/hazard.dart';
import '../services/app_state.dart';
import '../services/location_service.dart';

class MapScreen extends StatefulWidget {
  const MapScreen({super.key});

  @override
  State<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends State<MapScreen> {
  // The controller is retained for potential future map interactions. Silence
  // the analyzer warning about an unused private field since we keep the
  // reference for onMapCreated.
  // ignore: unused_field
  gmaps.GoogleMapController? _controller;
  bool _hasLocationPermission = false;
  final LocationService _loc = LocationService();
  bool _useMockMap = true;

  @override
  void initState() {
    super.initState();
    _checkPermission();
  }

  Future<void> _checkPermission() async {
    final ok = await _loc.ensurePermission();
    if (mounted) setState(() => _hasLocationPermission = ok);
  }

  @override
  Widget build(BuildContext context) {
    final appState = context.watch<AppState>();
    final Set<gmaps.Marker> markers = appState.hazardLog.map((h) {
      double hue = gmaps.BitmapDescriptor.hueYellow;
      if (h.hazardType.toLowerCase() == 'accident' || h.severity.toLowerCase() == 'high') hue = gmaps.BitmapDescriptor.hueRed;
      if (h.hazardType.toLowerCase() == 'pothole') hue = gmaps.BitmapDescriptor.hueOrange;
      if (h.hazardType.toLowerCase() == 'crack') hue = gmaps.BitmapDescriptor.hueRose;
      return gmaps.Marker(
        markerId: gmaps.MarkerId('${h.timestamp.microsecondsSinceEpoch}_${h.hazardType}'),
        position: gmaps.LatLng(h.latitude, h.longitude),
        icon: gmaps.BitmapDescriptor.defaultMarkerWithHue(hue),
        infoWindow: gmaps.InfoWindow(title: h.hazardType, snippet: 'Severity: ${h.severity}'),
      );
    }).toSet();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Map'),
        actions: [
          IconButton(
            tooltip: 'Toggle mock map',
            onPressed: () => setState(() => _useMockMap = !_useMockMap),
            icon: Icon(_useMockMap ? Icons.map : Icons.map_outlined),
          ),
          IconButton(
            tooltip: 'Mock Chennai hazards',
            onPressed: () {
              _populateChennaiMocks(context);
            },
            icon: const Icon(Icons.place),
          )
        ],
      ),
      body: _useMockMap
          ? FlutterMap(
              options: MapOptions(initialCenter: ll.LatLng(13.0827, 80.2707), initialZoom: 12.0),
              children: [
                TileLayer(
                  urlTemplate: 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png',
                  subdomains: const ['a', 'b', 'c'],
                  userAgentPackageName: 'com.example.hazard_app',
                ),
                MarkerLayer(
                  markers: appState.hazardLog.map((h) {
                    final color = h.hazardType.toLowerCase() == 'accident' ? Colors.red : (h.hazardType.toLowerCase() == 'pothole' ? Colors.orange : Colors.purple);
                    return Marker(
                      point: ll.LatLng(h.latitude, h.longitude),
                      // Increase marker size to accommodate an icon + label and
                      // ensure the label scales down instead of overflowing.
                      width: 72,
                      height: 72,
                      child: Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.location_on, color: color, size: 28),
                            const SizedBox(height: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(color: Colors.white70, borderRadius: BorderRadius.circular(4)),
                              // Use FittedBox so long labels shrink instead of overflow.
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(h.hazardType, style: const TextStyle(fontSize: 12, color: Colors.black)),
                              ),
                            )
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                )
              ],
            )
          : gmaps.GoogleMap(
              initialCameraPosition: const gmaps.CameraPosition(target: gmaps.LatLng(12.9716, 77.5946), zoom: 12),
              markers: markers,
              onMapCreated: (c) => _controller = c,
              myLocationEnabled: _hasLocationPermission,
            ),
    );
  }

  void _populateChennaiMocks(BuildContext context) {
    final appState = context.read<AppState>();
    final baseLat = 13.0827; // Chennai approx
    final baseLon = 80.2707;
    final now = DateTime.now();
    final samples = <Map<String, dynamic>>[
      {'type': 'pothole', 'lat': baseLat + 0.01, 'lon': baseLon + 0.01, 'conf': 0.85, 'sev': 'medium'},
      {'type': 'crack', 'lat': baseLat + 0.012, 'lon': baseLon - 0.008, 'conf': 0.7, 'sev': 'low'},
      {'type': 'accident', 'lat': baseLat - 0.006, 'lon': baseLon + 0.004, 'conf': 0.95, 'sev': 'high'},
      {'type': 'pothole', 'lat': baseLat - 0.01, 'lon': baseLon - 0.01, 'conf': 0.8, 'sev': 'medium'},
    ];
    for (final s in samples) {
      final h = Hazard(
        hazardType: s['type'] as String,
        latitude: (s['lat'] as double),
        longitude: (s['lon'] as double),
        confidence: (s['conf'] as double),
        severity: s['sev'] as String,
        timestamp: now,
      );
      appState.addHazard(h);
    }
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Mock hazards added to Chennai region')));
  }
}
