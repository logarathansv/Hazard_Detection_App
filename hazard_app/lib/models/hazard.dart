class Hazard {
  final String hazardType;
  final double latitude;
  final double longitude;
  final double confidence;
  final String severity;
  final DateTime timestamp;
  final double? distanceMeters;

  const Hazard({
    required this.hazardType,
    required this.latitude,
    required this.longitude,
    required this.confidence,
    required this.severity,
    required this.timestamp,
    this.distanceMeters,
  });

  Hazard copyWith({
    String? hazardType,
    double? latitude,
    double? longitude,
    double? confidence,
    String? severity,
    DateTime? timestamp,
    double? distanceMeters,
  }) {
    return Hazard(
      hazardType: hazardType ?? this.hazardType,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      confidence: confidence ?? this.confidence,
      severity: severity ?? this.severity,
      timestamp: timestamp ?? this.timestamp,
      distanceMeters: distanceMeters ?? this.distanceMeters,
    );
  }

  Map<String, dynamic> toJson() {
    // The backend expects numeric severity and 'lat'/'lon' keys in some cases.
    // Provide both forms for compatibility and include a textual label.
    double severityNum;
    // try parse numeric severity if possible
    final parsed = double.tryParse(severity);
    if (parsed != null) {
      severityNum = parsed;
    } else {
      // map common labels to numbers: low->0, medium->1, high->2
      switch (severity.toLowerCase()) {
        case 'low':
          severityNum = 0.0;
          break;
        case 'medium':
          severityNum = 1.0;
          break;
        case 'high':
          severityNum = 2.0;
          break;
        default:
          severityNum = 0.0;
      }
    }

    return {
      'hazard_type': hazardType,
      // server may expect lat/lon keys
      'lat': latitude,
      'lon': longitude,
      // keep legacy names too
      'latitude': latitude,
      'longitude': longitude,
      'confidence': confidence,
      // numeric severity for backend validation
      'severity': severityNum,
      // textual severity preserved under a different key
      'severity_label': severity,
      // timestamp key many backends accept
      'ts': timestamp.toUtc().toIso8601String(),
    };
  }

  factory Hazard.fromJson(Map<String, dynamic> json) {
    // Accept flexible incoming types/keys from different backends/providers.
    final hazardType = json['hazard_type']?.toString() ?? 'unknown';
    final latRaw = json['latitude'] ?? json['lat'] ?? 0;
    final lonRaw = json['longitude'] ?? json['lon'] ?? 0;
    final confidenceRaw = json['confidence'] ?? 0;
    final severityRaw = json['severity'];
    final tsRaw = json['timestamp'] ?? json['ts'];

    final double latitude = (latRaw is num) ? latRaw.toDouble() : double.tryParse(latRaw?.toString() ?? '0') ?? 0.0;
    final double longitude = (lonRaw is num) ? lonRaw.toDouble() : double.tryParse(lonRaw?.toString() ?? '0') ?? 0.0;
    final double confidence = (confidenceRaw is num) ? confidenceRaw.toDouble() : double.tryParse(confidenceRaw?.toString() ?? '0') ?? 0.0;

    // severity can be sent as numeric (0/1/2) or as a string label. Normalize to string.
    final String severity = severityRaw == null ? 'unknown' : (severityRaw is num ? severityRaw.toString() : severityRaw.toString());

    final DateTime timestamp = tsRaw == null ? DateTime.now() : (tsRaw is String ? DateTime.tryParse(tsRaw) ?? DateTime.now() : DateTime.tryParse(tsRaw.toString()) ?? DateTime.now());

    final distanceMeters = json['distance'] == null ? null : ((json['distance'] as num).toDouble());

    return Hazard(
      hazardType: hazardType,
      latitude: latitude,
      longitude: longitude,
      confidence: confidence,
      severity: severity,
      timestamp: timestamp,
      distanceMeters: distanceMeters,
    );
  }
}
