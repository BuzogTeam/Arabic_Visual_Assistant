import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

/// خدمة النطق الصوتي باللغة العربية المخصصة للمساعد البصري للمكفوفين.
class TtsService {
  final FlutterTts _flutterTts;
  Future<void>? _initFuture;

  TtsService({FlutterTts? flutterTts})
    : _flutterTts = flutterTts ?? FlutterTts() {
    _initFuture = _initialize();
  }

  /// تهيئة محرك النطق باللغة العربية وضبط السرعة والصوت والنبرة
  Future<void> _initialize() async {
    try {
      String selectedLanguage = 'ar';
      try {
        final Object? arSaAvailable = await _flutterTts.isLanguageAvailable(
          'ar-SA',
        );
        if (arSaAvailable == true || arSaAvailable == 1) {
          selectedLanguage = 'ar-SA';
        } else {
          final Object? languages = await _flutterTts.getLanguages;
          if (languages is List) {
            final bool hasArSa = languages.any(
              (Object? lang) =>
                  lang.toString().toLowerCase().replaceAll('_', '-') == 'ar-sa',
            );
            if (hasArSa) {
              selectedLanguage = 'ar-SA';
            }
          }
        }
      } catch (_) {
        selectedLanguage = 'ar';
      }

      await _flutterTts.setLanguage(selectedLanguage);
      await _flutterTts.setSpeechRate(0.5);
      await _flutterTts.setVolume(1.0);
      await _flutterTts.setPitch(1.0);
      await _flutterTts.awaitSpeakCompletion(true);
    } catch (e) {
      debugPrint('خطأ أثناء تهيئة خدمة النطق الصوتي: $e');
    }
  }

  /// تنظيف النص من رموز التنسيق وإيقاف أي نطق جارٍ قبل نطق النص الجديد
  Future<void> speak(String text) async {
    final String cleanedText = _cleanFormatting(text);
    if (cleanedText.isEmpty) {
      return;
    }

    await (_initFuture ??= _initialize());
    await stop();

    try {
      await _flutterTts.speak(cleanedText);
    } catch (e) {
      debugPrint('خطأ أثناء تشغيل النطق الصوتي: $e');
    }
  }

  /// إيقاف النطق الصوتي فوراً
  Future<void> stop() async {
    try {
      await _flutterTts.stop();
    } catch (e) {
      debugPrint('خطأ أثناء إيقاف النطق الصوتي: $e');
    }
  }

  /// إزالة رموز التنسيق (* # _ ` ~) والمسافات الزائدة
  String _cleanFormatting(String text) {
    return text
        .replaceAll(RegExp(r'[*#_`~]'), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
