import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../constants/app_constants.dart';
import 'app_settings.dart';

/// أنماط الاهتزاز اللمسي (كل نمط له "بصمة" مميزة يميّزها الكفيف باللمس).
enum HapticKind {
  /// ضغطة زر عادية: نبضة خفيفة واحدة.
  tap,

  /// نجاح/تأكيد: نبضة خفيفة ثم متوسطة.
  success,

  /// تنبيه/تحذير: نبضتان متوسطتان.
  warning,

  /// خطر/عائق قريب جداً: ثلاث نبضات قوية.
  danger,
}

/// خدمة موحدة للنطق العربي (flutter_tts) والاهتزاز (HapticFeedback).
/// تعمل بدون إنترنت بالاعتماد على أصوات النظام المدمجة في الهاتف.
class TtsHapticService {
  TtsHapticService._();
  static final TtsHapticService instance = TtsHapticService._();

  final FlutterTts _tts = FlutterTts();
  String _currentLocale = '';
  bool _initialized = false;

  /// آخر جملة نُطقت بالعربية (لزر "كرر آخر نطق").
  String lastSpoken = '';

  Future<void> init() async {
    if (_initialized) return;
    try {
      await _applyLocale(AppConstants.ttsArabicLocale,
          fallback: AppConstants.ttsArabicFallbackLocale);
      await _tts.setSpeechRate(AppSettings.instance.speechRate);
      await _tts.setPitch(1.0);
      await _tts.setVolume(1.0);
      _initialized = true;
    } catch (e) {
      debugPrint('TtsHapticService.init failed: $e');
    }
  }

  Future<void> _applyLocale(String locale, {String? fallback}) async {
    if (_currentLocale == locale) return;
    try {
      final result = await _tts.setLanguage(locale);
      final ok = result == 1 || result == true;
      if (ok) {
        _currentLocale = locale;
      } else if (fallback != null) {
        await _tts.setLanguage(fallback);
        _currentLocale = fallback;
      }
    } catch (e) {
      debugPrint('TTS setLanguage($locale) failed: $e');
    }
  }

  /// ينطق النص. [english] لنطق كلمات إنجليزية عند الحاجة.
  Future<void> speak(
    String text, {
    bool interrupt = true,
    bool english = false,
  }) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    if (!english) lastSpoken = clean;
    try {
      if (interrupt) await _tts.stop();
      if (english) {
        await _applyLocale(AppConstants.ttsEnglishLocale);
      } else {
        await _applyLocale(AppConstants.ttsArabicLocale,
            fallback: AppConstants.ttsArabicFallbackLocale);
      }
      await _tts.speak(clean);
    } catch (e) {
      debugPrint('TtsHapticService.speak failed: $e');
    }
  }

  Future<void> stop() async {
    try {
      await _tts.stop();
    } catch (_) {}
  }

  /// يحدّث سرعة النطق فوراً.
  Future<void> applySpeechRate(double rate) async {
    try {
      await _tts.setSpeechRate(rate);
    } catch (e) {
      debugPrint('TTS setSpeechRate failed: $e');
    }
  }

  /// اهتزاز مميز حسب النوع.
  Future<void> haptic(HapticKind kind) async {
    try {
      switch (kind) {
        case HapticKind.tap:
          await HapticFeedback.lightImpact();
          break;
        case HapticKind.success:
          await HapticFeedback.lightImpact();
          await Future<void>.delayed(const Duration(milliseconds: 120));
          await HapticFeedback.mediumImpact();
          break;
        case HapticKind.warning:
          await HapticFeedback.mediumImpact();
          await Future<void>.delayed(const Duration(milliseconds: 140));
          await HapticFeedback.mediumImpact();
          break;
        case HapticKind.danger:
          for (var i = 0; i < 3; i++) {
            await HapticFeedback.heavyImpact();
            await Future<void>.delayed(const Duration(milliseconds: 120));
          }
          break;
      }
    } catch (e) {
      debugPrint('Haptic failed: $e');
    }
  }

  /// اهتزاز + نطق فوري معاً (التغذية الراجعة متعددة الحواس).
  Future<void> feedback(
    String message, {
    HapticKind kind = HapticKind.tap,
    bool interrupt = true,
  }) async {
    // لا ننتظر الاهتزاز حتى لا نؤخر النطق.
    haptic(kind);
    await speak(message, interrupt: interrupt);
  }

  /// يكرر آخر جملة نُطقت.
  Future<void> repeatLast() async {
    if (lastSpoken.isEmpty) {
      await speak('لا توجد جملة سابقة لأكررها.');
    } else {
      await speak(lastSpoken);
    }
  }
}
