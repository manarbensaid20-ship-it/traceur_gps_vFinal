
import 'dart:convert';
import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'auth_service.dart';

class ApiService {
  final String baseUrl;
  final AuthService auth;

  ApiService({
    required this.baseUrl,
    required this.auth,
  });

  Future<Map<String, String>> _headers() async {
    final token = await auth.getAccessToken();

    if (token == null) {
      throw Exception('Not authenticated. Please log in.');
    }

    return {
      'Content-Type': 'application/json',
      'Authorization': 'Bearer $token',
    };
  }

  Future<dynamic> get(String endpoint) async {
  final url = Uri.parse('$baseUrl$endpoint');

  debugPrint('🌐 GET REQUEST: $url');

  try {
    final response = await http.get(
      url,
      headers: await _headers(),
    ).timeout(
      const Duration(seconds: 15),
    );

    debugPrint('🌐 RESPONSE STATUS: ${response.statusCode}');
    debugPrint('🌐 RESPONSE BODY: ${response.body}');

    return _handleResponse(response);

  } on TimeoutException {
    debugPrint('⏰ API REQUEST TIMEOUT: $url');
    throw Exception('API request timeout after 15 seconds');
  } catch (e) {
    debugPrint('❌ API GET ERROR: $e');
    rethrow;
  }
 }
  Future<dynamic> post(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final response = await http.post(
      Uri.parse('$baseUrl$endpoint'),
      headers: await _headers(),
      body: jsonEncode(body),
    );

    return _handleResponse(response);
  }

  Future<dynamic> put(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final response = await http.put(
      Uri.parse('$baseUrl$endpoint'),
      headers: await _headers(),
      body: jsonEncode(body),
    );

    return _handleResponse(response);
  }

  Future<dynamic> patch(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final response = await http.patch(
      Uri.parse('$baseUrl$endpoint'),
      headers: await _headers(),
      body: jsonEncode(body),
    );

    return _handleResponse(response);
  }

  Future<dynamic> delete(String endpoint) async {
    final response = await http.delete(
      Uri.parse('$baseUrl$endpoint'),
      headers: await _headers(),
    );

    return _handleResponse(response);
  }

  /// Builds a readable message from a Django REST validation error such as
  /// {"tag_number": ["This tag number is already used."]}.
  String? _validationMessage(Map data) {
    for (final value in data.values) {
      if (value is List && value.isNotEmpty) {
        return value.first.toString();
      }
      if (value is String && value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  dynamic _handleResponse(http.Response response) {
    final data = response.body.isNotEmpty
        ? jsonDecode(response.body)
        : null;

    if (response.statusCode >= 200 &&
        response.statusCode < 300) {
      return data;
    }

    if (response.statusCode == 401) {
      throw Exception('Session expired. Please log in again.');
    }

    throw Exception(
      data is Map
          ? data['detail'] ??
              data['error'] ??
              _validationMessage(data) ??
              'Request failed.'
          : 'Request failed (${response.statusCode}).',
    );
  }
}
