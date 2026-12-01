import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_recognition_result.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// خدمة التعرف على الكلام (STT) باللغة العربية لتحويل صوت المستخدم إلى نص لحظياً.
class SttService {
  final SpeechToText _speechToText;
  bool _isInitialized = false;
  String _arabicLocaleId = 'ar-SA';
  void Function()? _activeOnDone;
  bool _hasNotifiedDone = true;

  SttService({SpeechToText? speechToText})
    : _speechToText = speechToText ?? SpeechToText();

  /// هل الميكروفون في حالة استماع نشطة حالياً
  bool get isListening => _speechToText.isListening;

  /// تهيئة الميكروفون وطلب الصلاحية وتحديد اللغة العربية المتاحة على الجهاز
  Future<bool> init() async {
    try {
      if (!kIsWeb) {
        final status = await Permission.microphone.request();
        if (!status.isGranted) {
          _isInitialized = false;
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
        await _resolveArabicLocale();
      }
      return available;
    } catch (e) {
      debugPrint('خطأ أثناء تهيئة خدمة الاستماع الصوتي: $e');
      _isInitialized = false;
      return false;
    }
  }

  /// اختيار أفضل معرف لغة عربية متاح على الجهاز (ar-SA أولاً ثم أي لغة عربية متاحة)
  Future<void> _resolveArabicLocale() async {
    try {
      final List<LocaleName> locales = await _speechToText.locales();
      if (locales.isEmpty) {
        _arabicLocaleId = 'ar-SA';
        return;
      }

      for (final LocaleName locale in locales) {
        final String normalized = locale.localeId.toLowerCase().replaceAll(
          '_',
          '-',
        );
        if (normalized == 'ar-sa') {
          _arabicLocaleId = locale.localeId;
          return;
        }
      }

      for (final LocaleName locale in locales) {
        final String normalized = locale.localeId.toLowerCase();
        if (normalized == 'ar' ||
            normalized.startsWith('ar-') ||
            normalized.startsWith('ar_')) {
          _arabicLocaleId = locale.localeId;
          return;
        }
      }
    } catch (e) {
      debugPrint('تعذر جلب قائمة اللغات المتاحة للاستماع: $e');
    }
    _arabicLocaleId = 'ar-SA';
  }

  /// بدء الاستماع باللغة العربية وتمرير النص الملتقط لحظياً إلى [onResult] وعند الانتهاء إلى [onDone]
  Future<void> startListening({
    required void Function(String text) onResult,
    required void Function() onDone,
  }) async {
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

    if (_speechToText.isListening) {
      await _speechToText.stop();
    }

    _activeOnDone = onDone;
    _hasNotifiedDone = false;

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
          partialResults: true,
          cancelOnError: true,
          listenMode: ListenMode.dictation,
          pauseFor: const Duration(seconds: 3),
          listenFor: const Duration(seconds: 30),
        ),
      );
    } catch (e) {
      debugPrint('خطأ أثناء بدء الاستماع الصوتي: $e');
      _notifyDoneOnce();
    }
  }

  /// إيقاف الاستماع الصوتي
  Future<void> stopListening() async {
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

  void _handleStatus(String status) {
    if (status == SpeechToText.doneStatus) {
      _notifyDoneOnce();
    }
  }

  void _handleError(SpeechRecognitionError error) {
    debugPrint('خطأ في التعرف على الكلام: ${error.errorMsg}');
    _notifyDoneOnce();
  }

  void _notifyDoneOnce() {
    if (_hasNotifiedDone) {
      return;
    }
    _hasNotifiedDone = true;
    final void Function()? callback = _activeOnDone;
    _activeOnDone = null;
    callback?.call();
  }
}
