import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'dart:convert';
import 'dart:io';

class AppState extends ChangeNotifier {
  bool _isLoggedIn = false;
  String? _userToken;
  String? _errorMessage;
  bool _isLoading = false;
  List<dynamic> _events = [];

  bool get isLoggedIn => _isLoggedIn;
  String? get userToken => _userToken;
  String? get errorMessage => _errorMessage;
  bool get isLoading => _isLoading;
  List<dynamic> get events => _events;

  Future<bool> login(String email, String password) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    try {
      final response = await http.post(
        Uri.parse('https://macs.arenasoldout.com/api/auth/login'),
        headers: {
          'Content-Type': 'application/json; charset=utf-8',
          'Accept': 'application/json; charset=utf-8',
        },
        body: utf8.encode(jsonEncode({
          'email': email,
          'password': password,
        })),
      );

      _isLoading = false;

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        _userToken = data['token'];
        _isLoggedIn = true;
        notifyListeners();
        return true;
      } else {
        final errorData = jsonDecode(utf8.decode(response.bodyBytes));
        _errorMessage = errorData['message'] ?? 'Invalid email or password';
        notifyListeners();
        return false;
      }
    } catch (e) {
      _isLoading = false;
      _errorMessage = 'Connection error';
      notifyListeners();
      return false;
    }
  }

  Future<void> loadEvents() async {
    if (_userToken == null) return;

    _isLoading = true;
    notifyListeners();

    try {
      final response = await http.get(
        Uri.parse('https://macs.arenasoldout.com/api/event'),
        headers: {
          'Authorization': 'Bearer $_userToken',
          'Content-Type': 'application/json; charset=utf-8',
          'Accept': 'application/json; charset=utf-8',
        },
      );

      _isLoading = false;

      if (response.statusCode == 200) {
        final data = jsonDecode(utf8.decode(response.bodyBytes));
        _events = data is List ? data : (data['events'] ?? []);
        notifyListeners();
      }
    } catch (e) {
      _isLoading = false;
      _errorMessage = 'Ошибка загрузки событий';
      notifyListeners();
    }
  }

  Future<Map<String, dynamic>?> getEventStats(String eventId) async {
    if (_userToken == null) return null;

    try {
      final response = await http.get(
        Uri.parse('https://macs.arenasoldout.com/api/event/$eventId/stats'),
        headers: {
          'Authorization': 'Bearer $_userToken',
          'Content-Type': 'application/json',
        },
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      }
    } catch (e) {
      _errorMessage = 'Failed to load statistics';
      notifyListeners();
    }
    return null;
  }

  Future<Map<String, dynamic>?> validateTicket(String barcode, int status, String eventId) async {
    if (_userToken == null) return null;

    try {
      final response = await http.post(
        Uri.parse('https://macs.arenasoldout.com/api/ticket/validate'),
        headers: {
          'Authorization': 'Bearer $_userToken',
          'Content-Type': 'application/json',
        },
        body: jsonEncode({
          'barcode': barcode,
          'status': status,
          'event_id': eventId,
        }),
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body);
      } else {
        final errorData = jsonDecode(response.body);
        _errorMessage = errorData['message'] ?? 'Ticket validation error';
        notifyListeners();
        return null;
      }
    } catch (e) {
      _errorMessage = 'Connection error during validation';
      notifyListeners();
      return null;
    }
  }

  void logout() {
    _isLoggedIn = false;
    _userToken = null;
    _errorMessage = null;
    _events = [];
    notifyListeners();
  }
}