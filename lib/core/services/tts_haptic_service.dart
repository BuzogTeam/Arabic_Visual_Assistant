import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../constants/app_constants.dart';
import 'app_settings.dart';

/// أنماط الاهتزاز اللمسي (كل نمط له "بصمة" مميزة يميّزها الكفيف باللمس).
enum HapticKind {
  tap,
  success,
  warning,
  danger,
}

class _SpeechTask {
  _SpeechTask({required this.text, required this.english});
  final String text;
  final bool english;
}

/// خدمة موحدة للنطق العربي (flutter_tts) والاهتزاز (HapticFeedback).
/// تعتمد على طابور نطق متسلسل يمنع تداخل الجمل تماماً.
class TtsHapticService {
  TtsHapticService._();
  static final TtsHapticService instance = TtsHapticService._();

  final FlutterTts _tts = FlutterTts();
  final List<_SpeechTask> _queue = <_SpeechTask>[];
  String _currentLocale = '';
  bool _initialized = false;
  bool _isSpeaking = false;

  /// آخر جملة نُطقت بالعربية (لزر "كرر آخر نطق").
  String lastSpoken = '';

  Future<void> init() async {
    if (_initialized) return;
    try {
      await _tts.awaitSpeakCompletion(true);
      await _applyLocale(
        AppConstants.ttsArabicLocale,
        fallback: AppConstants.ttsArabicFallbackLocale,
      );
      await _tts.setSpeechRate(AppSettings.instance.speechRate.clamp(0.35, 0.55));
      await _tts.setPitch(0.98);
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

  String _cleanText(String raw) {
    return raw
        .replaceAll(RegExp(r'[*#_`~•·|]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  /// ينطق النص بتسلسل منظم دون تداخل بين الجمل.
  /// عند [interrupt] = true يتم مسح الطابور وإيقاف النطق الحالي فوراً.
  Future<void> speak(
    String text, {
    bool interrupt = false,
    bool english = false,
  }) async {
    final clean = _cleanText(text);
    if (clean.isEmpty) return;
    if (!english) lastSpoken = clean;

    if (!_initialized) {
      await init();
    }

    if (interrupt) {
      _queue.clear();
      try {
        await _tts.stop();
      } catch (_) {}
      _isSpeaking = false;
    } else if (_queue.isNotEmpty && _queue.last.text == clean) {
      // منع تكرار نفس الجملة مرتين متتاليتين في الطابور.
      return;
    }

    _queue.add(_SpeechTask(text: clean, english: english));
    if (!_isSpeaking) {
      await _processQueue();
    }
  }

  Future<void> _processQueue() async {
    if (_isSpeaking) return;
    _isSpeaking = true;
    try {
      while (_queue.isNotEmpty) {
        final task = _queue.removeAt(0);
        try {
          if (task.english) {
            await _applyLocale(AppConstants.ttsEnglishLocale);
          } else {
            await _applyLocale(
              AppConstants.ttsArabicLocale,
              fallback: AppConstants.ttsArabicFallbackLocale,
            );
          }
          await _tts.speak(task.text);
        } catch (e) {
          debugPrint('TtsHapticService._processQueue speak failed: $e');
        }
      }
    } finally {
      _isSpeaking = false;
    }
  }

  Future<void> stop() async {
    _queue.clear();
    _isSpeaking = false;
    try {
      await _tts.stop();
    } catch (_) {}
  }

  Future<void> applySpeechRate(double rate) async {
    try {
      await _tts.setSpeechRate(rate.clamp(0.30, 0.70));
    } catch (e) {
      debugPrint('TTS setSpeechRate failed: $e');
    }
  }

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

  /// اهتزاز + نطق منظم دون تداخل.
  Future<void> feedback(
    String message, {
    HapticKind kind = HapticKind.tap,
    bool interrupt = false,
  }) async {
    haptic(kind);
    await speak(message, interrupt: interrupt);
  }

  Future<void> repeatLast() async {
    if (lastSpoken.isEmpty) {
      await speak('لا توجد جملة سابقة لأكررها.', interrupt: true);
    } else {
      await speak(lastSpoken, interrupt: true);
    }
  }
}
