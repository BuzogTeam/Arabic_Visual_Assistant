import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../constants/app_constants.dart';

/// إعدادات التطبيق المحفوظة محلياً (سرعة النطق + وضع المحاكاة).
///
/// ملاحظة: وضع المحاكاة مفعّل افتراضياً ليعمل العرض أمام لجنة التحكيم فوراً
/// حتى قبل وضع ملف model.tflite الحقيقي.
class AppSettings extends ChangeNotifier {
  AppSettings._();
  static final AppSettings instance = AppSettings._();

  static const String defaultHelpMessage =
      'أحتاج مساعدة الآن، رجاءً تواصل معي بسرعة.';

  static const _kSpeechRate = 'speech_rate';
  static const _kMockMode = 'mock_mode';
  static const _kHelpMessage = 'custom_help_message';

  SharedPreferences? _prefs;
  double _speechRate = AppConstants.defaultSpeechRate;
  bool _mockMode = false;
  String _helpMessage = defaultHelpMessage;

  double get speechRate => _speechRate;
  bool get mockMode => _mockMode;
  String get helpMessage => _helpMessage;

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
    } catch (e) {
      debugPrint('AppSettings.load failed: $e');
    }
    notifyListeners();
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
