import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/hazard.dart';

class ApiService {
  String baseUrl;
  ApiService({required this.baseUrl});
  Future<bool> postHazard(Hazard hazard, {String deviceId = 'unknown_device'}) async {
    final Uri url = Uri.parse('$baseUrl/api/hazards/');
    try {
      final body = <String, dynamic>{}
        ..addAll(hazard.toJson())
        ..addAll({'device_id': deviceId});
      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return true;
      }
      debugPrint('API error: ${response.statusCode} ${response.body}');
      return false;
    } catch (e) {
      debugPrint('Network error: $e');
      return false;
    }
  }

  Future<List<Hazard>> getHazards() async {
    final Uri url = Uri.parse('$baseUrl/api/hazards');
    try {
      final response = await http.get(url);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final List<dynamic> data = jsonDecode(response.body) as List<dynamic>;
        return data.map((e) => Hazard.fromJson(e as Map<String, dynamic>)).toList(growable: false);
      }
      debugPrint('API getHazards error: ${response.statusCode} ${response.body}');
      return const [];
    } catch (e) {
      debugPrint('Network error getHazards: $e');
      return const [];
    }
  }
}
