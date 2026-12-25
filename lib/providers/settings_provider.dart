import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme.dart';

/// The server address the app starts with, before the user changes it.
String defaultServerUrl() {
  if (kIsWeb) {
    final base = Uri.base;
    if (base.scheme == 'http' || base.scheme == 'https') return base.origin;
    return 'http://localhost:3000';
  }
  // The Android emulator reaches the computer it runs on at 10.0.2.2. On a
  // real phone the user sets the computer's address in the settings.
  if (defaultTargetPlatform == TargetPlatform.android) return 'http://10.0.2.2:3000';
  return 'http://localhost:3000';
}

class SettingsProvider extends ChangeNotifier {
  static const _keyServer = 'server_url';
  static const _keyQuality = 'default_quality';
  static const _keyTheme = 'theme_mode';
  static const _keyAutoDetect = 'auto_detect_links';
  static const _keyAudioFormat = 'audio_format';
  static const _keyNotify = 'notifications';
  static const _keyPalette = 'palette';

  String _serverUrl = defaultServerUrl();
  String _defaultQuality = 'best';
  ThemeMode _themeMode = ThemeMode.system;
  bool _autoDetectLinks = true;
  String _audioFormat = 'mp3';
  bool _notifications = true;
  String _palette = AppTheme.defaultPalette;
  bool _loaded = false;

  String get serverUrl => _serverUrl;
  String get defaultQuality => _defaultQuality;
  ThemeMode get themeMode => _themeMode;
  bool get autoDetectLinks => _autoDetectLinks;
  String get audioFormat => _audioFormat;
  bool get notifications => _notifications;
  String get palette => _palette;
  bool get loaded => _loaded;

  SettingsProvider() {
    _load();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    _serverUrl = prefs.getString(_keyServer) ?? defaultServerUrl();
    _defaultQuality = prefs.getString(_keyQuality) ?? 'best';
    _themeMode = ThemeMode.values.firstWhere(
      (m) => m.name == prefs.getString(_keyTheme),
      orElse: () => prefs.getBool('dark_mode') == true ? ThemeMode.dark : ThemeMode.system,
    );
    _autoDetectLinks = prefs.getBool(_keyAutoDetect) ?? true;
    _audioFormat = prefs.getString(_keyAudioFormat) ?? 'mp3';
    _notifications = prefs.getBool(_keyNotify) ?? true;
    _palette = prefs.getString(_keyPalette) ?? AppTheme.defaultPalette;
    _loaded = true;
    notifyListeners();
  }

  Future<void> setServerUrl(String url) async {
    var clean = url.trim().replaceAll(RegExp(r'/+$'), '');
    if (clean.isEmpty) clean = defaultServerUrl();
    if (!clean.startsWith('http://') && !clean.startsWith('https://')) clean = 'http://$clean';
    _serverUrl = clean;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString(_keyServer, clean);
  }

  Future<void> setDefaultQuality(String quality) async {
    _defaultQuality = quality;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString(_keyQuality, quality);
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString(_keyTheme, mode.name);
  }

  Future<void> setAutoDetectLinks(bool value) async {
    _autoDetectLinks = value;
    notifyListeners();
    (await SharedPreferences.getInstance()).setBool(_keyAutoDetect, value);
  }

  Future<void> setAudioFormat(String value) async {
    _audioFormat = value;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString(_keyAudioFormat, value);
  }

  Future<void> setNotifications(bool value) async {
    _notifications = value;
    notifyListeners();
    (await SharedPreferences.getInstance()).setBool(_keyNotify, value);
  }

  Future<void> setPalette(String id) async {
    _palette = id;
    notifyListeners();
    (await SharedPreferences.getInstance()).setString(_keyPalette, id);
  }
}
