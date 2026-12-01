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

  static const _kSpeechRate = 'speech_rate';
  static const _kMockMode = 'mock_mode';

  SharedPreferences? _prefs;
  double _speechRate = AppConstants.defaultSpeechRate;
  bool _mockMode = false;

  double get speechRate => _speechRate;
  bool get mockMode => _mockMode;

  Future<void> load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      _speechRate = (_prefs!.getDouble(_kSpeechRate) ??
              AppConstants.defaultSpeechRate)
          .clamp(AppConstants.minSpeechRate, AppConstants.maxSpeechRate)
          .toDouble();
      _mockMode = _prefs!.getBool(_kMockMode) ?? false;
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
}
