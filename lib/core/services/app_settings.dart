import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../theme/app_theme.dart';
import '../constants/app_constants.dart';

/// إعدادات التطبيق المحفوظة محلياً (المظهر، التباين العالي، سرعة النطق، رسالة العون، المحاكاة).
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  static const String defaultHelpMessage =
      'أحتاج مساعدة الآن، رجاءً تواصل معي بسرعة.';

  static const _kSpeechRate = 'speech_rate';
  static const _kMockMode = 'mock_mode';
  static const _kHelpMessage = 'custom_help_message';
  static const _kThemePreference = 'theme_preference';
  static const _kPreviousBaseTheme = 'previous_base_theme';

  SharedPreferences? _prefs;
  double _speechRate = AppConstants.defaultSpeechRate;
  bool _mockMode = false;
  String _helpMessage = defaultHelpMessage;
  AppThemePreference _themePreference = AppThemePreference.light;
  AppThemePreference _previousBaseTheme = AppThemePreference.light;

  double get speechRate => _speechRate;
  bool get mockMode => _mockMode;
  String get helpMessage => _helpMessage;
  AppThemePreference get themePreference => _themePreference;
  bool get isHighContrast =>
      _themePreference == AppThemePreference.highContrast;
  bool get isLightTheme => _themePreference == AppThemePreference.light;
  bool get isDarkTheme => _themePreference == AppThemePreference.dark;

  Future<void> load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _speechRate = (_prefs!.getDouble(_kSpeechRate) ??
              AppConstants.defaultSpeechRate)
          .clamp(AppConstants.minSpeechRate, AppConstants.maxSpeechRate)
          .toDouble();
      _mockMode = _prefs!.getBool(_kMockMode) ?? false;
      final savedMsg = _prefs!.getString(_kHelpMessage)?.trim();
      _helpMessage = (savedMsg != null && savedMsg.isNotEmpty)
          ? savedMsg
          : defaultHelpMessage;

      _themePreference = _parseTheme(
        _prefs!.getString(_kThemePreference),
        fallback: AppThemePreference.light,
      );
      _previousBaseTheme = _parseTheme(
        _prefs!.getString(_kPreviousBaseTheme),
        fallback: _themePreference == AppThemePreference.dark
            ? AppThemePreference.dark
            : AppThemePreference.light,
      );
      if (_previousBaseTheme == AppThemePreference.highContrast) {
        _previousBaseTheme = AppThemePreference.light;
      }
    } catch (e) {
      debugPrint('AppSettings.load failed: $e');
    }
    notifyListeners();
  }

  AppThemePreference _parseTheme(
    String? raw, {
    required AppThemePreference fallback,
  }) {
    switch (raw) {
      case 'light':
        return AppThemePreference.light;
      case 'high_contrast':
        return AppThemePreference.highContrast;
      case 'dark':
        return AppThemePreference.dark;
      default:
        return fallback;
    }
  }

  String _serializeTheme(AppThemePreference mode) {
    switch (mode) {
      case AppThemePreference.light:
        return 'light';
      case AppThemePreference.highContrast:
        return 'high_contrast';
      case AppThemePreference.dark:
        return 'dark';
    }
  }

  Future<void> setThemePreference(AppThemePreference value) async {
    if (_themePreference == value) return;
    _themePreference = value;
    if (value != AppThemePreference.highContrast) {
      _previousBaseTheme = value;
    }
    notifyListeners();
    try {
      await _prefs?.setString(_kThemePreference, _serializeTheme(value));
      await _prefs?.setString(
        _kPreviousBaseTheme,
        _serializeTheme(_previousBaseTheme),
      );
    } catch (e) {
      debugPrint('AppSettings.setThemePreference failed: $e');
    }
  }

  Future<void> setHighContrast(bool enabled) async {
    if (enabled) {
      if (_themePreference != AppThemePreference.highContrast) {
        _previousBaseTheme = _themePreference;
      }
      await setThemePreference(AppThemePreference.highContrast);
    } else {
      await setThemePreference(_previousBaseTheme);
    }
  }

  Future<void> setSpeechRate(double value) async {
    _speechRate = value
        .clamp(AppConstants.minSpeechRate, AppConstants.maxSpeechRate)
        .toDouble();
    notifyListeners();
    try {
      await _prefs?.setDouble(_kSpeechRate, _speechRate);
    } catch (e) {
      debugPrint('AppSettings.setSpeechRate failed: $e');
    }
  }

  Future<void> setMockMode(bool value) async {
    _mockMode = value;
    notifyListeners();
    try {
      await _prefs?.setBool(_kMockMode, value);
    } catch (e) {
      debugPrint('AppSettings.setMockMode failed: $e');
    }
  }

  Future<void> setHelpMessage(String value) async {
    final trimmed = value.trim();
    _helpMessage = trimmed.isEmpty ? defaultHelpMessage : trimmed;
    notifyListeners();
    try {
      await _prefs?.setString(_kHelpMessage, _helpMessage);
    } catch (e) {
      debugPrint('AppSettings.setHelpMessage failed: $e');
    }
  }
}
