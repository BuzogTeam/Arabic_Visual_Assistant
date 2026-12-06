import 'dart:async';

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

  /// عدّاد متصاعد لمنع تداخل أو نطق رسائل قديمة متأخرة عند ورود إطارات جديدة.
  int _speakToken = 0;

  /// هل التطبيق في الخلفية حالياً (لمنع تسرب النطق الصوتي بعد تصغير التطبيق)؟
  bool _appInBackground = false;
  int _stopCallCount = 0;

  bool get isAppInBackground => _appInBackground;

  @visibleForTesting
  int get stopCallCount => _stopCallCount;

  @visibleForTesting
  void resetLifecycleStateForTesting() {
    _appInBackground = false;
    _stopCallCount = 0;
  }

  /// يحدّث حالة وجود التطبيق في الخلفية ويوقف أي نطق جارٍ فوراً عند التصغير.
  Future<void> setAppInBackground(bool inBackground) async {
    _appInBackground = inBackground;
    if (inBackground) {
      await stop();
    }
  }

  /// خطافات تُستدعى قبل النطق لإيقاف/تعليق الاستماع الصوتي (STT) ومنع تعارض AudioFocus على أندرويد.
  final List<Future<void> Function()> _beforeSpeakHooks =
      <Future<void> Function()>[];

  /// يُكمَل عند انتهاء/إلغاء النطق الحالي (يستخدمه [speakAndWait]).
  Completer<void>? _speechDone;

  /// آخر جملة نُطقت بالعربية (لزر "كرر آخر نطق").
  String lastSpoken = '';

  void addBeforeSpeakHook(Future<void> Function() hook) {
    if (!_beforeSpeakHooks.contains(hook)) {
      _beforeSpeakHooks.add(hook);
    }
  }

  void removeBeforeSpeakHook(Future<void> Function() hook) {
    _beforeSpeakHooks.remove(hook);
  }

  Future<void> _runBeforeSpeakHooks() async {
    if (_beforeSpeakHooks.isEmpty) return;
    final hooks = List<Future<void> Function()>.of(_beforeSpeakHooks);
    for (final hook in hooks) {
      try {
        await hook().timeout(const Duration(milliseconds: 600));
      } catch (e) {
        debugPrint('TtsHapticService beforeSpeakHook failed: $e');
      }
    }
  }

  Future<void> init() async {
    if (_initialized) return;
    try {
      // مستمعات انتهاء النطق (للانتظار قبل فتح الميكروفون دون أن يلتقط صوت التطبيق).
      _tts.setCompletionHandler(_completeSpeech);
      _tts.setCancelHandler(_completeSpeech);
      _tts.setErrorHandler((dynamic _) => _completeSpeech());
      await _tts.awaitSpeakCompletion(false);
      if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
        try {
          // QUEUE_FLUSH (0) لمنع تكديس رسائل النطق على أندرويد.
          await _tts.setQueueMode(0);
        } catch (e) {
          debugPrint('TTS setQueueMode(0) skipped: $e');
        }
      }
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
    bool allowInBackground = false,
  }) async {
    if (_appInBackground && !allowInBackground) return;
    final clean = text.trim();
    if (clean.isEmpty) return;
    final token = ++_speakToken;
    if (!english) lastSpoken = clean;
    try {
      await _runBeforeSpeakHooks();
      if (token != _speakToken || (_appInBackground && !allowInBackground)) {
        return;
      }
      if (interrupt) await _tts.stop();
      if (token != _speakToken || (_appInBackground && !allowInBackground)) {
        return;
      }
      if (english) {
        await _applyLocale(AppConstants.ttsEnglishLocale);
      } else {
        await _applyLocale(AppConstants.ttsArabicLocale,
            fallback: AppConstants.ttsArabicFallbackLocale);
      }
      if (token != _speakToken || (_appInBackground && !allowInBackground)) {
        return;
      }
      await _tts.speak(clean);
    } catch (e) {
      debugPrint('TtsHapticService.speak failed: $e');
    }
  }

  void _completeSpeech() {
    final c = _speechDone;
    _speechDone = null;
    if (c != null && !c.isCompleted) c.complete();
  }

  /// ينطق النص بالعربية ثم يعود **بعد انتهاء النطق فعلاً** (أو انتهاء [timeout]).
  /// مفيد قبل فتح الميكروفون حتى لا يلتقط التطبيق صوته هو.
  Future<void> speakAndWait(
    String text, {
    Duration timeout = const Duration(seconds: 12),
    bool allowInBackground = false,
  }) async {
    if (_appInBackground && !allowInBackground) return;
    final clean = text.trim();
    if (clean.isEmpty) return;
    final token = ++_speakToken;
    lastSpoken = clean;
    try {
      await _runBeforeSpeakHooks();
      if (token != _speakToken || (_appInBackground && !allowInBackground)) {
        return;
      }
      await _tts.stop();
      // نمنح مستمع الإلغاء فرصة ليُطلق نفسه قبل إنشاء المُكمِل الجديد.
      await Future<void>.delayed(const Duration(milliseconds: 80));
      if (token != _speakToken || (_appInBackground && !allowInBackground)) {
        return;
      }
      _completeSpeech();
      final done = Completer<void>();
      _speechDone = done;
      await _applyLocale(AppConstants.ttsArabicLocale,
          fallback: AppConstants.ttsArabicFallbackLocale);
      if (token != _speakToken || (_appInBackground && !allowInBackground)) {
        return;
      }
      await _tts.speak(clean);
      await done.future.timeout(timeout, onTimeout: () {});
    } catch (e) {
      debugPrint('TtsHapticService.speakAndWait failed: $e');
    } finally {
      _speechDone = null;
    }
  }

  Future<void> stop() async {
    _stopCallCount++;
    ++_speakToken;
    _completeSpeech();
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
    bool allowInBackground = false,
  }) async {
    if (_appInBackground && !allowInBackground) return;
    // لا ننتظر الاهتزاز حتى لا نؤخر النطق.
    haptic(kind);
    await speak(
      message,
      interrupt: interrupt,
      allowInBackground: allowInBackground,
    );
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
