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
    return {
      'hazard_type': hazardType,
      'latitude': latitude,
      'longitude': longitude,
      'confidence': confidence,
      'severity': severity,
    };
  }

  factory Hazard.fromJson(Map<String, dynamic> json) {
    return Hazard(
      hazardType: json['hazard_type'] as String,
      latitude: (json['latitude'] as num).toDouble(),
      longitude: (json['longitude'] as num).toDouble(),
      confidence: (json['confidence'] as num).toDouble(),
      severity: json['severity'] as String,
      timestamp: DateTime.now(),
      distanceMeters: json['distance'] == null
          ? null
          : (json['distance'] as num).toDouble(),
    );
  }
}


