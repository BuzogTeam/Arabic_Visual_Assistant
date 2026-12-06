import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../core/services/arabic_locale_resolver.dart';
import '../core/services/tts_haptic_service.dart';

/// خدمة التعرف على الكلام (STT) باللغة العربية لتحويل صوت المستخدم إلى نص لحظياً.
/// متوافقة مع أندرويد 11+ (صلاحية الميكروفون، اختيار اللغة ديناميكياً، منع تعارض TTS) والويب.
class SttService {
  final SpeechToText _speechToText;
  bool _isInitialized = false;
  String? _arabicLocaleId;
  String? _lastError;
  bool _microphoneDenied = false;
  bool _microphonePermanentlyDenied = false;
  void Function()? _activeOnDone;
  bool _hasNotifiedDone = true;
  Timer? _doneGraceTimer;
  Timer? _safetyTimeoutTimer;

  static final Set<SttService> _activeInstances = <SttService>{};
  static int _stopAllCallCount = 0;

  @visibleForTesting
  static int get activeInstanceCount => _activeInstances.length;

  @visibleForTesting
  static int get stopAllCallCount => _stopAllCallCount;

  @visibleForTesting
  static void resetStopCounterForTesting() {
    _stopAllCallCount = 0;
  }

  SttService({SpeechToText? speechToText})
      : _speechToText = speechToText ?? SpeechToText();

  /// يوقف ويلغي جميع جلسات الاستماع الصوتي النشطة فوراً عند انتقال التطبيق إلى الخلفية.
  static Future<void> stopAllActiveListening() async {
    _stopAllCallCount++;
    final instances = List<SttService>.of(_activeInstances);
    for (final instance in instances) {
      await instance.cancelListeningSilently();
    }
  }

  /// هل الميكروفون في حالة استماع نشطة حالياً
  bool get isListening => _speechToText.isListening || !_hasNotifiedDone;
  String? get lastError => _lastError;
  bool get microphoneDenied => _microphoneDenied;
  bool get microphonePermanentlyDenied => _microphonePermanentlyDenied;
  String? get resolvedLocaleId => _arabicLocaleId;

  bool get isSilenceTimeout {
    final e = _lastError?.toLowerCase() ?? '';
    return e.contains('speech_timeout') || e.contains('timeout');
  }

  bool get isNoMatch {
    final e = _lastError?.toLowerCase() ?? '';
    return e.contains('no_match') || e.contains('nomatch');
  }

  static bool isPermissionError(String? errorMsg) {
    if (errorMsg == null || errorMsg.trim().isEmpty) return false;
    final e = errorMsg.toLowerCase();
    return e.contains('permission') ||
        e.contains('insufficient') ||
        e.contains('not_authorized') ||
        e.contains('notauthorized') ||
        e.contains('denied') ||
        e.contains('securityexception');
  }

  /// تهيئة الميكروفون وطلب الصلاحية صراحةً وتحديد أفضل لغة عربية متاحة على الجهاز.
  Future<bool> init() async {
    _lastError = null;
    _microphoneDenied = false;
    _microphonePermanentlyDenied = false;
    try {
      if (!kIsWeb) {
        var status = await Permission.microphone.status;
        if (!status.isGranted) {
          status = await Permission.microphone.request();
        }
        if (!status.isGranted) {
          _isInitialized = false;
          _microphoneDenied = true;
          _microphonePermanentlyDenied =
              status.isPermanentlyDenied || status.isRestricted;
          return false;
        }
      }

      final bool available = await _speechToText.initialize(
        onStatus: _handleStatus,
        onError: _handleError,
      );
      _speechToText.statusListener = _handleStatus;
      _speechToText.errorListener = _handleError;
      _isInitialized = available;

      if (available) {
        _arabicLocaleId = await ArabicLocaleResolver.resolveFromSpeech(
          _speechToText,
        );
        debugPrint('SttService initialized: locale=$_arabicLocaleId');
      }
      return available;
    } catch (e) {
      debugPrint('خطأ أثناء تهيئة خدمة الاستماع الصوتي: $e');
      _lastError = e.toString();
      if (isPermissionError(_lastError)) {
        _microphoneDenied = true;
      }
      _isInitialized = false;
      return false;
    }
  }

  Future<void> _pauseForTts() async {
    if (_speechToText.isListening) {
      await stopListening();
    }
  }

  /// بدء الاستماع باللغة العربية وتمرير النص الملتقط لحظياً إلى [onResult] وعند الانتهاء إلى [onDone].
  Future<void> startListening({
    required void Function(String text) onResult,
    required void Function() onDone,
  }) async {
    _lastError = null;
    if (!kIsWeb && _isInitialized) {
      try {
        final status = await Permission.microphone.status;
        if (!status.isGranted) {
          _isInitialized = false;
          _microphoneDenied = true;
          _microphonePermanentlyDenied =
              status.isPermanentlyDenied || status.isRestricted;
          onDone();
          return;
        }
      } catch (_) {}
    }
    if (!_isInitialized) {
      final bool initialized = await init();
      if (!initialized) {
        onDone();
        return;
      }
    } else {
      _speechToText.statusListener = _handleStatus;
      _speechToText.errorListener = _handleError;
    }

    // إيقاف أي نطق جارٍ وتحرير AudioFocus قبل فتح الميكروفون على أندرويد.
    await TtsHapticService.instance.stop();
    if (!kIsWeb) {
      await Future<void>.delayed(const Duration(milliseconds: 180));
    }

    if (_speechToText.isListening) {
      try {
        await _speechToText.stop();
      } catch (_) {}
      if (!kIsWeb) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }
    }

    _cancelTimers();
    _activeOnDone = onDone;
    _hasNotifiedDone = false;
    _activeInstances.add(this);
    TtsHapticService.instance.addBeforeSpeakHook(_pauseForTts);

    _safetyTimeoutTimer = Timer(const Duration(seconds: 35), () {
      _notifyDoneOnce();
    });

    try {
      await _speechToText.listen(
        onResult: (SpeechRecognitionResult result) {
          onResult(result.recognizedWords);
          if (result.finalResult) {
            _notifyDoneOnce();
          }
        },
        listenOptions: SpeechListenOptions(
          localeId: _arabicLocaleId,
          pauseFor: const Duration(seconds: 4),
          listenFor: const Duration(seconds: 30),
          onDevice: false,
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.dictation,
        ),
      );
    } catch (e) {
      debugPrint('خطأ أثناء بدء الاستماع الصوتي: $e');
      _lastError = e.toString();
      if (isPermissionError(_lastError)) {
        _microphoneDenied = true;
        _isInitialized = false;
      }
      _notifyDoneOnce();
    }
  }

  /// إيقاف الاستماع الصوتي وإلغاء الجلسة بصمت (دون تشغيل `onDone` أو نطق تحذير)
  /// عند تصغير التطبيق أو إغلاق الشاشة لمنع تسرب الميكروفون أو بدء طلبات في الخلفية.
  Future<void> cancelListeningSilently() async {
    _hasNotifiedDone = true;
    _activeOnDone = null;
    _cancelTimers();
    _activeInstances.remove(this);
    TtsHapticService.instance.removeBeforeSpeakHook(_pauseForTts);
    try {
      if (_isInitialized && _speechToText.isListening) {
        await _speechToText.stop();
      }
    } catch (e) {
      debugPrint('خطأ أثناء إيقاف الاستماع الصوتي في الخلفية: $e');
    }
    try {
      await _speechToText.cancel();
    } catch (e) {
      debugPrint('خطأ أثناء إلغاء الاستماع الصوتي في الخلفية: $e');
    }
  }

  /// إيقاف الاستماع الصوتي.
  Future<void> stopListening() async {
    _cancelTimers();
    try {
      if (_isInitialized && _speechToText.isListening) {
        await _speechToText.stop();
      }
    } catch (e) {
      debugPrint('خطأ أثناء إيقاف الاستماع الصوتي: $e');
    } finally {
      _notifyDoneOnce();
    }
  }

  void _cancelTimers() {
    _doneGraceTimer?.cancel();
    _doneGraceTimer = null;
    _safetyTimeoutTimer?.cancel();
    _safetyTimeoutTimer = null;
  }

  void _handleStatus(String status) {
    if (status == SpeechToText.listeningStatus) {
      _doneGraceTimer?.cancel();
      _doneGraceTimer = null;
      return;
    }
    if (status == SpeechToText.doneStatus ||
        status == SpeechToText.notListeningStatus) {
      // مهلة قصيرة للسماح بوصول finalResult المتأخر على أندرويد قبل الإغلاق.
      _doneGraceTimer?.cancel();
      _doneGraceTimer = Timer(
        const Duration(milliseconds: 350),
        _notifyDoneOnce,
      );
    }
  }

  void _handleError(SpeechRecognitionError error) {
    _lastError = error.errorMsg;
    if (isPermissionError(error.errorMsg)) {
      _microphoneDenied = true;
      _microphonePermanentlyDenied = error.permanent;
      _isInitialized = false;
    }
    debugPrint(
      'خطأ في التعرف على الكلام: ${error.errorMsg} (permanent=${error.permanent})',
    );
    _notifyDoneOnce();
  }

  void _notifyDoneOnce() {
    if (_hasNotifiedDone) {
      return;
    }
    _hasNotifiedDone = true;
    _cancelTimers();
    _activeInstances.remove(this);
    TtsHapticService.instance.removeBeforeSpeakHook(_pauseForTts);
    final void Function()? callback = _activeOnDone;
    _activeOnDone = null;
    callback?.call();
  }
}
