import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../services/stt_service.dart';
import '../../services/voice_command_router.dart';
import 'arabic_locale_resolver.dart';
import 'camera_helper.dart';
import 'tts_haptic_service.dart';

/// اسم بديل مختصر لخدمة التحكم الصوتي الشامل.
typedef VoiceCommandService = OfflineVoiceCommandService;

/// حالة واجهة الأوامر الصوتية (تُعرض في الزر العائم).
enum VoiceUiState { idle, prompting, listening, processing }

typedef VoiceAction = VoiceCommandCallback;

/// نتيجة فحص أو طلب إذن الميكروفون للأوامر الصوتية.
enum MicPermissionOutcome { granted, denied, permanentlyDenied }

/// خدمة التقاط الأوامر الصوتية العربية وإدارة الميكروفون وـ AudioFocus على أندرويد والويب.
///
/// تعتمد على [VoiceCommandRouter] لتحليل وتوجيه جميع الأوامر العالمية والسياقية والدليل الصوتي.
class OfflineVoiceCommandService extends ChangeNotifier {
  OfflineVoiceCommandService._() {
    _tts.addBeforeSpeakHook(_pauseListeningForTts);
  }

  static final OfflineVoiceCommandService instance =
      OfflineVoiceCommandService._();

  static const Duration _androidAudioFocusDelay = Duration(milliseconds: 220);
  static const Duration _doneGraceWindow = Duration(milliseconds: 350);
  static const String _primaryArabicLocale = 'ar-SA';
  static const String _fallbackArabicLocale = 'ar';

  static const String micPermissionDeniedMessage =
      'يرجى تفعيل إذن الميكروفون لاستخدام الأوامر الصوتية.';

  final SpeechToText _speech = SpeechToText();
  final TtsHapticService _tts = TtsHapticService.instance;
  final VoiceCommandRouter _router = VoiceCommandRouter.instance;

  Future<MicPermissionOutcome> Function()? _micPermissionRequesterOverride;
  Future<MicPermissionOutcome> Function()? _micPermissionStatusCheckerOverride;
  Future<bool> Function()? _settingsOpenerOverride;

  VoiceUiState _state = VoiceUiState.idle;
  String _heardText = '';
  String? _statusHint;
  String? _lastError;
  String? _resolvedLocaleId;
  bool _localeResolved = false;
  bool _busy = false;
  bool _initialized = false;
  bool _userCancelled = false;
  bool _microphonePermissionDenied = false;
  bool _microphonePermissionPermanentlyDenied = false;
  bool _requestingPermission = false;
  VoidCallback? _activeDoneCallback;
  Timer? _doneGraceTimer;

  VoiceUiState get state => _state;
  String get heardText => _heardText;
  String? get statusHint => _statusHint;
  bool get isBusy => _busy;
  bool get microphonePermissionDenied => _microphonePermissionDenied;
  bool get microphonePermissionPermanentlyDenied =>
      _microphonePermissionPermanentlyDenied;
  VoiceCommandRouter get router => _router;

  /// يتيح حقن دوال أذونات الميكروفون في اختبارات الوحدات والواجهات فقط.
  @visibleForTesting
  void configurePermissionTesting({
    Future<MicPermissionOutcome> Function()? permissionRequester,
    Future<MicPermissionOutcome> Function()? permissionStatusChecker,
    Future<bool> Function()? settingsOpener,
  }) {
    _micPermissionRequesterOverride = permissionRequester;
    _micPermissionStatusCheckerOverride = permissionStatusChecker;
    _settingsOpenerOverride = settingsOpener;
  }

  @visibleForTesting
  void resetPermissionTesting() {
    _micPermissionRequesterOverride = null;
    _micPermissionStatusCheckerOverride = null;
    _settingsOpenerOverride = null;
    _microphonePermissionDenied = false;
    _microphonePermissionPermanentlyDenied = false;
    _requestingPermission = false;
    _statusHint = null;
    _lastError = null;
    _heardText = '';
    _busy = false;
    _userCancelled = false;
    _state = VoiceUiState.idle;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // تفويض تسجيل الشاشات والتحليل إلى الموجه المركزي VoiceCommandRouter
  // ---------------------------------------------------------------------------

  void registerScreen({
    required Object owner,
    required VoiceScreenId screenId,
    required String screenTitle,
    required Map<VoiceCommandIntent, VoiceCommandCallback> handlers,
    List<VoiceGuideItem> guideItems = const <VoiceGuideItem>[],
    String spokenGuide = '',
    VoiceCommandCallback? onBeforeLeave,
    VoiceCommandCallback? onInterrupt,
  }) {
    _router.registerScreen(
      owner: owner,
      screenId: screenId,
      screenTitle: screenTitle,
      handlers: handlers,
      guideItems: guideItems,
      spokenGuide: spokenGuide,
      onBeforeLeave: onBeforeLeave,
      onInterrupt: onInterrupt,
    );
  }

  void updateScreen({
    required Object owner,
    required VoiceScreenId screenId,
    required String screenTitle,
    required Map<VoiceCommandIntent, VoiceCommandCallback> handlers,
    List<VoiceGuideItem> guideItems = const <VoiceGuideItem>[],
    String spokenGuide = '',
    VoiceCommandCallback? onBeforeLeave,
    VoiceCommandCallback? onInterrupt,
  }) {
    _router.updateScreen(
      owner: owner,
      screenId: screenId,
      screenTitle: screenTitle,
      handlers: handlers,
      guideItems: guideItems,
      spokenGuide: spokenGuide,
      onBeforeLeave: onBeforeLeave,
      onInterrupt: onInterrupt,
    );
  }

  void unregisterScreen(Object owner) {
    _router.unregisterScreen(owner);
  }

  static String normalizeArabicText(String input) => normalizeArabic(input);

  @visibleForTesting
  static String normalize(String input) => normalizeArabic(input);

  static VoiceCommandIntent? parse(String spoken) =>
      VoiceCommandRouter.instance.parse(spoken);

  Future<void> speakContextualGuide() => _router.speakContextualGuide();

  // ---------------------------------------------------------------------------
  // منع تعارض AudioFocus بين TTS و STT
  // ---------------------------------------------------------------------------

  /// يوقف الاستماع الصوتي تلقائياً قبل بدء أي نطق عبر `flutter_tts`.
  Future<void> _pauseListeningForTts() async {
    if (!_speech.isListening) return;
    _cancelDoneGraceTimer();
    try {
      await _speech.stop();
    } catch (e) {
      debugPrint('OfflineVoiceCommandService _pauseListeningForTts failed: $e');
    }
    _completeActiveListen();
    if (!kIsWeb) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }

  /// يوقف الاستماع الصوتي فوراً عند انتقال التطبيق للخلفية دون أي تأخير أو نطق لاحق.
  Future<void> stopForBackground() async {
    _userCancelled = true;
    _cancelDoneGraceTimer();
    _completeActiveListen();
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (e) {
      debugPrint(
        'OfflineVoiceCommandService.stopForBackground stop failed: $e',
      );
    }
    try {
      await _speech.cancel();
    } catch (e) {
      debugPrint(
        'OfflineVoiceCommandService.stopForBackground cancel failed: $e',
      );
    }
    _busy = false;
    _setState(VoiceUiState.idle);
  }

  /// يوقف أي استماع صوتي جارٍ ويحرّر الميكروفون تماماً (`stop` + `cancel`).
  ///
  /// يُستدعى تلقائياً قبل بدء أو قبول أي مكالمة Agora لمنع تعارض الميكروفون والصوت.
  Future<void> stopAndReleaseMicrophone() async {
    _userCancelled = true;
    _cancelDoneGraceTimer();
    _completeActiveListen();
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (e) {
      debugPrint(
        'OfflineVoiceCommandService.stopAndReleaseMicrophone stop failed: $e',
      );
    }
    try {
      await _speech.cancel();
    } catch (e) {
      debugPrint(
        'OfflineVoiceCommandService.stopAndReleaseMicrophone cancel failed: $e',
      );
    }
    _busy = false;
    _setState(VoiceUiState.idle);
    if (!kIsWeb) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
    }
  }

  void _cancelDoneGraceTimer() {
    _doneGraceTimer?.cancel();
    _doneGraceTimer = null;
  }

  void _completeActiveListen() {
    _cancelDoneGraceTimer();
    final cb = _activeDoneCallback;
    _activeDoneCallback = null;
    if (cb != null) cb();
  }

  void _handleSpeechError(SpeechRecognitionError err) {
    _lastError = err.errorMsg;
    if (SttService.isPermissionError(err.errorMsg)) {
      _microphonePermissionDenied = true;
      _microphonePermissionPermanentlyDenied = err.permanent;
      _initialized = false;
      _statusHint = micPermissionDeniedMessage;
    }
    debugPrint(
      'OfflineVoiceCommandService error: ${err.errorMsg} (permanent=${err.permanent})',
    );
    _completeActiveListen();
  }

  void _handleSpeechStatus(String status) {
    if (status == SpeechToText.listeningStatus) {
      _cancelDoneGraceTimer();
      return;
    }
    if (status == SpeechToText.doneStatus ||
        status == SpeechToText.notListeningStatus) {
      // على أندرويد قد يصل status=notListening قبل وصول finalResult بجزء من الثانية.
      _cancelDoneGraceTimer();
      _doneGraceTimer = Timer(_doneGraceWindow, _completeActiveListen);
    }
  }

  void _attachListeners() {
    // إعادة ربط المستمعات قبل كل جلسة لأن SpeechToText() مشترك كـ Singleton مع SttService.
    _speech.errorListener = _handleSpeechError;
    _speech.statusListener = _handleSpeechStatus;
  }

  // ---------------------------------------------------------------------------
  // صلاحية الميكروفون والتهيئة الديناميكية للغة العربية
  // ---------------------------------------------------------------------------

  Future<MicPermissionOutcome> _checkMicrophonePermissionStatus() async {
    if (_micPermissionStatusCheckerOverride != null) {
      return _micPermissionStatusCheckerOverride!();
    }
    if (_micPermissionRequesterOverride != null) {
      return _micPermissionRequesterOverride!();
    }
    if (kIsWeb) return MicPermissionOutcome.granted;
    try {
      final status = await Permission.microphone.status;
      if (status.isGranted) return MicPermissionOutcome.granted;
      if (status.isPermanentlyDenied || status.isRestricted) {
        return MicPermissionOutcome.permanentlyDenied;
      }
      return MicPermissionOutcome.denied;
    } catch (e) {
      debugPrint('Microphone permission status check failed: $e');
      return MicPermissionOutcome.denied;
    }
  }

  Future<MicPermissionOutcome> _ensureMicrophonePermission() async {
    if (_micPermissionRequesterOverride != null) {
      return _micPermissionRequesterOverride!();
    }
    if (kIsWeb) return MicPermissionOutcome.granted;
    try {
      var status = await Permission.microphone.status;
      if (status.isGranted) return MicPermissionOutcome.granted;
      status = await Permission.microphone.request();
      if (status.isGranted) return MicPermissionOutcome.granted;
      if (status.isPermanentlyDenied || status.isRestricted) {
        return MicPermissionOutcome.permanentlyDenied;
      }
      return MicPermissionOutcome.denied;
    } catch (e) {
      debugPrint('Microphone permission check failed: $e');
      return MicPermissionOutcome.denied;
    }
  }

  Future<bool> _openAppSettings() {
    if (_settingsOpenerOverride != null) {
      return _settingsOpenerOverride!();
    }
    return CameraHelper.openAppPermissionSettings();
  }

  /// يعيد طلب إذن الميكروفون أو يفتح إعدادات التطبيق عند الرفض الدائم.
  Future<void> requestMicrophonePermissionOrOpenSettings() async {
    if (_requestingPermission) return;
    _requestingPermission = true;
    try {
      if (_microphonePermissionPermanentlyDenied) {
        _tts.haptic(HapticKind.tap);
        unawaited(
          _tts.speak('جارٍ فتح إعدادات التطبيق لتفعيل إذن الميكروفون.'),
        );
        await _openAppSettings();
        return;
      }

      final outcome = await _ensureMicrophonePermission();
      if (outcome == MicPermissionOutcome.granted) {
        _microphonePermissionDenied = false;
        _microphonePermissionPermanentlyDenied = false;
        _statusHint = null;
        notifyListeners();
        await _tts.feedback(
          'تم تفعيل إذن الميكروفون. يمكنك استخدام الأوامر الصوتية الآن.',
          kind: HapticKind.success,
        );
        return;
      }

      _microphonePermissionDenied = true;
      _microphonePermissionPermanentlyDenied =
          outcome == MicPermissionOutcome.permanentlyDenied;
      _statusHint = micPermissionDeniedMessage;
      _setState(VoiceUiState.idle);
      notifyListeners();

      if (_microphonePermissionPermanentlyDenied) {
        unawaited(
          _tts.feedback(
            'إذن الميكروفون مرفوض بشكل دائم. جارٍ فتح إعدادات التطبيق لتفعيله.',
            kind: HapticKind.warning,
          ),
        );
        await _openAppSettings();
      } else {
        await _tts.feedback(
          micPermissionDeniedMessage,
          kind: HapticKind.warning,
        );
      }
    } finally {
      _requestingPermission = false;
    }
  }

  /// يتحقق تلقائياً من تفعيل إذن الميكروفون عند عودة التطبيق من إعدادات النظام.
  Future<void> refreshMicrophonePermissionOnResume() async {
    if (!_microphonePermissionDenied &&
        _micPermissionStatusCheckerOverride == null) {
      return;
    }
    final outcome = await _checkMicrophonePermissionStatus();
    if (outcome == MicPermissionOutcome.granted) {
      if (_microphonePermissionDenied ||
          _microphonePermissionPermanentlyDenied) {
        _microphonePermissionDenied = false;
        _microphonePermissionPermanentlyDenied = false;
        _statusHint = null;
        notifyListeners();
      }
    } else {
      final permanentlyDenied =
          outcome == MicPermissionOutcome.permanentlyDenied;
      if (!_microphonePermissionDenied ||
          _microphonePermissionPermanentlyDenied != permanentlyDenied) {
        _microphonePermissionDenied = true;
        _microphonePermissionPermanentlyDenied = permanentlyDenied;
        _statusHint = micPermissionDeniedMessage;
        notifyListeners();
      }
    }
  }

  Future<String> _resolvePreferredArabicLocale() async {
    final detected = await ArabicLocaleResolver.resolveFromSpeech(_speech);
    if (detected != null && detected.trim().isNotEmpty) {
      return detected.trim();
    }
    return _primaryArabicLocale;
  }

  Future<bool> _ensureMicReady() async {
    if (_initialized && _speech.isAvailable) {
      _attachListeners();
      if (!_localeResolved) {
        _resolvedLocaleId = await _resolvePreferredArabicLocale();
        _localeResolved = true;
      }
      return true;
    }

    try {
      _initialized = await _speech.initialize(
        onError: _handleSpeechError,
        onStatus: _handleSpeechStatus,
      );
      if (_initialized) {
        _attachListeners();
        _resolvedLocaleId = await _resolvePreferredArabicLocale();
        _localeResolved = true;
        debugPrint(
          'OfflineVoiceCommandService initialized: locale=$_resolvedLocaleId',
        );
      }
    } catch (e) {
      debugPrint('SpeechToText.initialize failed: $e');
      _initialized = false;
    }
    return _initialized;
  }

  Future<void> _releaseAudioFocusForMic() async {
    await _tts.stop();
    if (!kIsWeb) {
      await Future<void>.delayed(_androidAudioFocusDelay);
    }
  }

  // ---------------------------------------------------------------------------
  // التفعيل
  // ---------------------------------------------------------------------------

  Future<void> activate({bool skipPrompt = false}) async {
    if (_tts.isAppInBackground) {
      return;
    }
    if (_busy) {
      _userCancelled = true;
      if (_state == VoiceUiState.listening) {
        try {
          await _speech.stop();
        } catch (_) {}
        _completeActiveListen();
      } else if (_state == VoiceUiState.prompting) {
        await _tts.stop();
      }
      return;
    }
    if (_speech.isListening) {
      try {
        await _speech.stop();
      } catch (_) {}
    }

    _busy = true;
    _userCancelled = false;
    _heardText = '';
    _statusHint = null;
    _lastError = null;
    notifyListeners();

    try {
      _tts.haptic(HapticKind.tap);

      // 1) طلب إذن الميكروفون صراحةً على أندرويد قبل تهيئة speech_to_text.
      final perm = await _ensureMicrophonePermission();
      if (perm != MicPermissionOutcome.granted) {
        _microphonePermissionDenied = true;
        _microphonePermissionPermanentlyDenied =
            perm == MicPermissionOutcome.permanentlyDenied;
        _statusHint = micPermissionDeniedMessage;
        _busy = false;
        _setState(VoiceUiState.idle);
        notifyListeners();
        _tts.haptic(HapticKind.warning);
        await _tts.speak(micPermissionDeniedMessage);
        return;
      }

      if (_microphonePermissionDenied ||
          _microphonePermissionPermanentlyDenied) {
        _microphonePermissionDenied = false;
        _microphonePermissionPermanentlyDenied = false;
        notifyListeners();
      }

      // 2) تهيئة محرك التعرف على الكلام واختيار أفضل لغة عربية متاحة ديناميكياً.
      final micReady = await _ensureMicReady();
      if (!micReady) {
        const msg =
            'خدمة التعرف على الصوت غير متاحة حالياً. تأكد من تفعيل خدمات الصوت على الجهاز.';
        _statusHint = msg;
        _setState(VoiceUiState.idle);
        _tts.haptic(HapticKind.warning);
        await _tts.speak(msg);
        return;
      }

      // 3) نطق التوجيه قبل فتح الميكروفون ثم انتظار اكتمال النطق وتحرير AudioFocus.
      if (!skipPrompt) {
        _setState(VoiceUiState.prompting);
        await _tts.speakAndWait(
          'تفضل، أنا أستمع إليك',
          timeout: const Duration(seconds: 5),
        );
        if (_userCancelled) return;
      }
      await _releaseAudioFocusForMic();
      if (_userCancelled) return;

      // 4) بدء الاستماع باللغة العربية (ar-SA مع بديل تلقائي ar ثم الافتراضي عند تعذر اللغة).
      _setState(VoiceUiState.listening);
      final primaryLocale = _resolvedLocaleId ?? _primaryArabicLocale;
      var heard = await _listenOnce(localeId: primaryLocale);

      if (_microphonePermissionDenied ||
          SttService.isPermissionError(_lastError)) {
        _microphonePermissionDenied = true;
        _statusHint = micPermissionDeniedMessage;
        _busy = false;
        _setState(VoiceUiState.idle);
        notifyListeners();
        _tts.haptic(HapticKind.warning);
        await _tts.speak(micPermissionDeniedMessage);
        return;
      }

      // استرداد مضبوط عند انشغال المحرك (error_busy) على أندرويد.
      if (!_userCancelled &&
          heard.trim().isEmpty &&
          _isBusyError(_lastError)) {
        try {
          await _speech.cancel();
        } catch (_) {}
        if (!kIsWeb) {
          await Future<void>.delayed(const Duration(milliseconds: 300));
        }
        heard = await _listenOnce(localeId: primaryLocale);
      }

      // بديل تلقائي إلى 'ar' إذا لم تتوفر 'ar-SA' أو تعذرت اللغة المحددة على الجهاز.
      if (!_userCancelled &&
          heard.trim().isEmpty &&
          _isLanguageOrClientError(_lastError) &&
          primaryLocale.toLowerCase() != _fallbackArabicLocale) {
        debugPrint(
          'Retrying STT with fallback Arabic locale "$_fallbackArabicLocale" '
          'after error: $_lastError',
        );
        heard = await _listenOnce(localeId: _fallbackArabicLocale);
        if (heard.trim().isNotEmpty) {
          _resolvedLocaleId = _fallbackArabicLocale;
        }
      }

      // بديل أخير بلغة النظام الافتراضية (localeId: null) إذا استمر خطأ اللغة.
      if (!_userCancelled &&
          heard.trim().isEmpty &&
          _isLanguageOrClientError(_lastError)) {
        debugPrint(
          'Retrying STT with device default locale after error: $_lastError',
        );
        heard = await _listenOnce(localeId: null);
      }

      // استرداد واحد فقط عند مهلة الصمت (error_speech_timeout) على أندرويد مع تنبيه صوتي قصير.
      if (!_userCancelled &&
          heard.trim().isEmpty &&
          _isSilenceTimeout(_lastError)) {
        _setState(VoiceUiState.prompting);
        await _tts.speakAndWait(
          'لم أسمع صوتك بعد، تفضل بالتحدث الآن',
          timeout: const Duration(seconds: 4),
        );
        if (!_userCancelled) {
          await _releaseAudioFocusForMic();
          if (!_userCancelled) {
            _setState(VoiceUiState.listening);
            heard = await _listenOnce(
              localeId: _resolvedLocaleId ?? primaryLocale,
            );
          }
        }
      }

      if (_userCancelled && heard.trim().isEmpty) return;

      // 5) إغلاق الميكروفون تماماً قبل نطق النتيجة لمنع تعارض AudioFocus.
      try {
        await _speech.stop();
      } catch (_) {}
      if (!kIsWeb) {
        await Future<void>.delayed(const Duration(milliseconds: 120));
      }

      _setState(VoiceUiState.processing);
      await _handleHeard(heard, errorCode: _lastError);
    } catch (e) {
      debugPrint('OfflineVoiceCommandService.activate failed: $e');
      _statusHint = 'تعذر الاستماع حالياً، حاول مرة أخرى.';
      await _tts.speak('حدث خطأ بسيط. اضغط زر الميكروفون وحاول مرة أخرى.');
    } finally {
      _cancelDoneGraceTimer();
      _activeDoneCallback = null;
      try {
        if (_speech.isListening) {
          await _speech.stop();
        }
      } catch (_) {}
      _busy = false;
      _userCancelled = false;
      _setState(VoiceUiState.idle);
    }
  }

  Future<String> _listenOnce({required String? localeId}) async {
    var heard = '';
    _lastError = null;
    _heardText = '';

    // إيقاف النطق (TTS) دائماً قبل كل استدعاء لـ speech.listen لمنع تعارض الصوت.
    await _releaseAudioFocusForMic();
    if (_userCancelled) return '';

    _attachListeners();

    final done = Completer<void>();
    _activeDoneCallback = () {
      if (!done.isCompleted) done.complete();
    };

    try {
      await _speech.listen(
        onResult: (result) {
          final words = result.recognizedWords.trim();
          if (words.isNotEmpty) {
            heard = words;
            _heardText = heard;
            notifyListeners();
            // استجابة فورية لأوامر الإيقاف الحازمة دون انتظار مهلة الصمت.
            if (!result.finalResult && _router.isImmediateInterrupt(words)) {
              _completeActiveListen();
              return;
            }
          }
          if (result.finalResult) {
            _completeActiveListen();
          }
        },
        listenOptions: SpeechListenOptions(
          localeId: localeId,
          listenFor: const Duration(seconds: 12),
          pauseFor: const Duration(seconds: 4),
          // نترك onDevice = false افتراضياً لتعمل على جميع أجهزة أندرويد (تستخدم الأوفلاين تلقائياً إن توفر).
          onDevice: false,
          listenMode: ListenMode.confirmation,
          partialResults: true,
          cancelOnError: true,
        ),
      );
    } catch (e) {
      debugPrint('OfflineVoiceCommandService._listenOnce failed: $e');
      _lastError = e.toString();
      _completeActiveListen();
    }

    await done.future.timeout(const Duration(seconds: 14), onTimeout: () {});
    _cancelDoneGraceTimer();
    _activeDoneCallback = null;
    try {
      if (_speech.isListening) {
        await _speech.stop();
      }
    } catch (_) {}
    return heard;
  }

  bool _isSilenceTimeout(String? error) {
    if (error == null) return false;
    final e = error.toLowerCase();
    return e.contains('speech_timeout') || e.contains('timeout');
  }

  bool _isNoMatch(String? error) {
    if (error == null) return false;
    final e = error.toLowerCase();
    return e.contains('no_match') || e.contains('nomatch');
  }

  bool _isBusyError(String? error) {
    if (error == null) return false;
    return error.toLowerCase().contains('busy');
  }

  bool _isLanguageOrClientError(String? error) {
    if (error == null) return false;
    final e = error.toLowerCase();
    return e.contains('language') ||
        e.contains('unavailable') ||
        e.contains('not_supported') ||
        e.contains('server') ||
        e.contains('client');
  }

  void _setState(VoiceUiState s) {
    if (_state == s) return;
    _state = s;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // تفويض التنفيذ إلى الموجه المركزي VoiceCommandRouter
  // ---------------------------------------------------------------------------

  Future<void> _handleHeard(String heard, {String? errorCode}) async {
    final text = heard.trim();
    if (text.isEmpty) {
      _tts.haptic(HapticKind.warning);
      final String msg;
      if (_isSilenceTimeout(errorCode)) {
        msg =
            'انتهت مهلة الاستماع ولم أسمع صوتاً. اضغط زر الميكروفون وحاول مجدداً.';
      } else if (_isNoMatch(errorCode)) {
        msg =
            'لم أتمكن من تمييز كلامك بوضوح. اضغط زر الميكروفون وتحدث بوضوح.';
      } else {
        msg =
            'لم أسمع شيئاً. اضغط زر الميكروفون وقل مثلاً: استكشاف المحيط أو دليل الأوامر.';
      }
      _statusHint = msg;
      notifyListeners();
      await _tts.speak(msg);
      return;
    }

    final result = await _router.handleVoiceInput(text);
    if (!result.handled && result.intent == null) {
      _statusHint = 'سمعت: $text';
      notifyListeners();
    } else {
      _statusHint = null;
      notifyListeners();
    }
  }
}
