import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../models/hazard.dart';

class ApiService {
  String baseUrl;
  ApiService({required this.baseUrl});

  Future<bool> postHazard(Hazard hazard) async {
    final Uri url = Uri.parse('$baseUrl/api/hazards');
    try {
      final response = await http.post(
        url,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(hazard.toJson()),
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
}


