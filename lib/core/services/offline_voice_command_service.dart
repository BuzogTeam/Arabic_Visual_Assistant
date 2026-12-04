import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'arabic_locale_resolver.dart';
import 'tts_haptic_service.dart';

/// الأوامر الصوتية المدعومة في تطبيق بصيرة.
enum VoiceCommand {
  /// أوامر العائلة: "العائلة" / "أهلي" / "افتح العائلة"
  openFamily,

  /// أوامر الطوارئ/المساعدة: "مساعدة" / "أرسل طلب مساعدة" / "طوارئ"
  sendHelp,

  /// أوامر الاتصال: "اتصل" / "اتصال" / "مكالمة" / "اتصل بالعائلة"
  callFamily,

  /// أوامر الكشف المحلي: "أمامي" / "كشف" / "كاميرا" / "أشياء" / "مسار"
  exploreSurroundings,

  /// أوامر القراءة: "اقرأ" / "نص" / "اقرأ النص"
  readText,

  /// أوامر الوصف: "وصف" / "اوصف" / "وصف المشهد"
  describeScene,

  /// أوامر التحكم: "توقف" / "اسكت" / "إيقاف" (إيقاف TTS والكشف فوراً)
  stopAll,

  /// الرجوع خطوة للخلف: "رجوع" / "العودة"
  goBack,

  /// العودة المباشرة للشاشة الرئيسية: "الرئيسية"
  goHome,

  /// ملخص الأوامر المتاحة: "الأوامر" / "تعليمات" / "ماذا أقول"
  showHelp,
}

/// اسم بديل مختصر لخدمة التحكم الصوتي الشامل.
typedef VoiceCommandService = OfflineVoiceCommandService;

/// حالة واجهة الأوامر الصوتية (تُعرض في الزر العائم).
enum VoiceUiState { idle, prompting, listening, processing }

typedef VoiceAction = FutureOr<void> Function();

class _ScopeEntry {
  _ScopeEntry(this.owner, this.handlers, this.helpText);

  final Object owner;
  Map<VoiceCommand, VoiceAction> handlers;
  String helpText;
}

class _Phrase {
  _Phrase(this.command, this.tokens);

  final VoiceCommand command;
  final Set<String> tokens;
}

enum _MicPermissionResult { granted, denied, permanentlyDenied }

/// خدمة الأوامر الصوتية العربية (متوافقة مع أندرويد 11+ والويب مع إدارة AudioFocus).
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

  final SpeechToText _speech = SpeechToText();
  final TtsHapticService _tts = TtsHapticService.instance;
  final List<_ScopeEntry> _scopes = <_ScopeEntry>[];

  VoiceUiState _state = VoiceUiState.idle;
  String _heardText = '';
  String? _statusHint;
  String? _lastError;
  String? _resolvedLocaleId;
  bool _localeResolved = false;
  bool _busy = false;
  bool _initialized = false;
  bool _userCancelled = false;
  VoidCallback? _activeDoneCallback;
  Timer? _doneGraceTimer;

  VoiceUiState get state => _state;
  String get heardText => _heardText;
  String? get statusHint => _statusHint;
  bool get isBusy => _busy;

  // ---------------------------------------------------------------------------
  // تسجيل الشاشات
  // ---------------------------------------------------------------------------

  void registerScope(
    Object owner,
    Map<VoiceCommand, VoiceAction> handlers,
    String helpText,
  ) {
    _scopes.removeWhere((s) => identical(s.owner, owner));
    _scopes.add(_ScopeEntry(owner, handlers, helpText));
  }

  void updateScope(
    Object owner,
    Map<VoiceCommand, VoiceAction> handlers,
    String helpText,
  ) {
    for (final s in _scopes) {
      if (identical(s.owner, owner)) {
        s.handlers = handlers;
        s.helpText = helpText;
        return;
      }
    }
    registerScope(owner, handlers, helpText);
  }

  void unregisterScope(Object owner) {
    _scopes.removeWhere((s) => identical(s.owner, owner));
  }

  _ScopeEntry? get _top => _scopes.isEmpty ? null : _scopes.last;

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
      debugPrint('OfflineVoiceCommandService.stopAndReleaseMicrophone stop failed: $e');
    }
    try {
      await _speech.cancel();
    } catch (e) {
      debugPrint('OfflineVoiceCommandService.stopAndReleaseMicrophone cancel failed: $e');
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

  Future<_MicPermissionResult> _ensureMicrophonePermission() async {
    if (kIsWeb) return _MicPermissionResult.granted;
    try {
      var status = await Permission.microphone.status;
      if (status.isGranted) return _MicPermissionResult.granted;
      status = await Permission.microphone.request();
      if (status.isGranted) return _MicPermissionResult.granted;
      if (status.isPermanentlyDenied || status.isRestricted) {
        return _MicPermissionResult.permanentlyDenied;
      }
      return _MicPermissionResult.denied;
    } catch (e) {
      debugPrint('Microphone permission check failed: $e');
      return _MicPermissionResult.denied;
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
      if (perm != _MicPermissionResult.granted) {
        final msg = perm == _MicPermissionResult.permanentlyDenied
            ? 'إذن الميكروفون مرفوض. يرجى تفعيله من إعدادات الهاتف.'
            : 'يرجى منح إذن الميكروفون لاستخدام الأوامر الصوتية.';
        _statusHint = msg;
        _setState(VoiceUiState.idle);
        _tts.haptic(HapticKind.warning);
        await _tts.speak(msg);
        return;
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
            heard = await _listenOnce(localeId: _resolvedLocaleId ?? primaryLocale);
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
  // تنفيذ الأمر
  // ---------------------------------------------------------------------------

  Future<void> _handleHeard(String heard, {String? errorCode}) async {
    final text = heard.trim();
    if (text.isEmpty) {
      _tts.haptic(HapticKind.warning);
      final String msg;
      if (_isSilenceTimeout(errorCode)) {
        msg = 'انتهت مهلة الاستماع ولم أسمع صوتاً. اضغط زر الميكروفون وحاول مجدداً.';
      } else if (_isNoMatch(errorCode)) {
        msg = 'لم أتمكن من تمييز كلامك بوضوح. اضغط زر الميكروفون وتحدث بوضوح.';
      } else {
        msg = 'لم أسمع شيئاً. اضغط زر الميكروفون وقل مثلاً: افتح العائلة.';
      }
      _statusHint = msg;
      notifyListeners();
      await _tts.speak(msg);
      return;
    }

    final command = parse(text);
    if (command == null) {
      _tts.haptic(HapticKind.warning);
      const msg =
          'لم أفهم الأمر. جرّب أن تقول: كشف، مساعدة، وصف، اقرأ، توقف، أو تعليمات.';
      _statusHint = 'سمعت: $text';
      notifyListeners();
      await _tts.speak(msg);
      return;
    }
    _statusHint = null;
    await _dispatch(command);
  }

  Future<void> _dispatch(VoiceCommand command) async {
    final top = _top;

    if (command == VoiceCommand.stopAll) {
      await _tts.stop();
      final stopAction = top?.handlers[VoiceCommand.stopAll];
      if (stopAction != null) {
        await stopAction();
      }
      await _tts.stop();
      _tts.haptic(HapticKind.tap);
      return;
    }

    if (command == VoiceCommand.showHelp) {
      _tts.haptic(HapticKind.success);
      await _tts.speak(top?.helpText ?? _defaultHelp);
      return;
    }

    // إذا قال "الرئيسية" ولم تعرّف الشاشة goHome، نرجع عبر goBack كبديل آمن.
    final action = top?.handlers[command] ??
        (command == VoiceCommand.goHome
            ? top?.handlers[VoiceCommand.goBack]
            : null);
    if (action == null) {
      _tts.haptic(HapticKind.warning);
      await _tts.speak(_unavailableMessage(command));
      return;
    }

    _tts.haptic(HapticKind.success);
    await action();
  }

  String get _defaultHelp =>
      'الأوامر المتاحة: كشف أو أمامي لاستكشاف المحيط، مساعدة أو اتصل لطلب العائلة، وصف أو اقرأ للمساعد الذكي، توقف لإيقاف الصوت، ورجوع أو الرئيسية للتنقل.';

  String _unavailableMessage(VoiceCommand command) {
    switch (command) {
      case VoiceCommand.sendHelp:
      case VoiceCommand.callFamily:
        return 'قل: العائلة لفتح صفحة المساعدة العائلية.';
      case VoiceCommand.goBack:
      case VoiceCommand.goHome:
        return 'أنت في الشاشة الرئيسية بالفعل.';
      default:
        return 'هذا الأمر غير متاح هنا. قل: تعليمات، لأسمعك الأوامر المتاحة.';
    }
  }

  // ---------------------------------------------------------------------------
  // فهم الأمر (تطبيع عربي شامل + مطابقة كلمات)
  // ---------------------------------------------------------------------------

  static const Map<VoiceCommand, List<String>> _rawPhrases =
      <VoiceCommand, List<String>>{
    VoiceCommand.stopAll: [
      'توقف',
      'اسكت',
      'ايقاف',
      'إيقاف',
      'وقف',
      'كفي',
      'كفى',
      'صمت',
      'اوقف',
      'أوقف',
      'اوقف الفحص',
      'إيقاف الفحص',
      'اوقف الكشف',
      'إيقاف الكشف',
      'الغاء',
      'إلغاء',
    ],
    VoiceCommand.showHelp: [
      'مساعدة الأوامر',
      'ماذا أقول',
      'ماذا اقول',
      'ما هي الأوامر',
      'الأوامر',
      'الاوامر',
      'اوامر',
      'تعليمات',
      'التعليمات',
    ],
    VoiceCommand.sendHelp: [
      'مساعدة',
      'مساعده',
      'أرسل طلب مساعدة',
      'ارسل طلب مساعدة',
      'أرسل الرسالة',
      'ارسل الرسالة',
      'أرسل رسالة',
      'أرسل المساعدة',
      'ابعث طلب مساعدة',
      'أرسل طلب',
      'طوارئ',
      'طوارىء',
      'طواري',
      'نجدة',
      'نجده',
      'استغاثة',
      'استغاثه',
    ],
    VoiceCommand.callFamily: [
      'اتصال',
      'اتصل',
      'مكالمة',
      'مكالمه',
      'اتصل بالعائلة',
      'كلم أهلي',
      'اتصل بأهلي',
    ],
    VoiceCommand.openFamily: [
      'أريد مساعدة العائلة',
      'اريد مساعدة العائلة',
      'مساعدة العائلة',
      'افتح العائلة',
      'العائلة',
      'العائله',
      'أهلي',
      'اهلي',
    ],
    VoiceCommand.exploreSurroundings: [
      'أمامي',
      'امامي',
      'ماذا أمامي',
      'ماذا امامي',
      'كشف',
      'كاميرا',
      'افتح الكاميرا',
      'أشياء',
      'اشياء',
      'اشيا',
      'مسار',
      'المسار',
      'استكشاف المحيط',
      'استكشف المحيط',
      'اكتشف المحيط',
      'استكشف',
      'المحيط',
      'الطريق',
      'عوائق',
      'افتح استكشاف المحيط',
    ],
    VoiceCommand.readText: [
      'اقرأ النص',
      'اقرا النص',
      'قراءة النص',
      'اقرأ',
      'اقرا',
      'اقراء',
      'قراءة',
      'قراءه',
      'نص',
      'النص',
      'اقرا لي',
    ],
    VoiceCommand.describeScene: [
      'وصف',
      'اوصف',
      'أوصف',
      'صف',
      'وصف المشهد',
      'اوصف المشهد',
      'صف المشهد',
      'اوصفلي',
    ],
    VoiceCommand.goHome: [
      'الرئيسية',
      'الرئيسيه',
      'الصفحة الرئيسية',
      'الشاشة الرئيسية',
    ],
    VoiceCommand.goBack: [
      'العودة',
      'رجوع',
      'ارجع',
      'عودة',
      'عوده',
    ],
  };

  static const List<VoiceCommand> _priority = <VoiceCommand>[
    VoiceCommand.stopAll,
    VoiceCommand.showHelp,
    VoiceCommand.sendHelp,
    VoiceCommand.callFamily,
    VoiceCommand.openFamily,
    VoiceCommand.exploreSurroundings,
    VoiceCommand.readText,
    VoiceCommand.describeScene,
    VoiceCommand.goHome,
    VoiceCommand.goBack,
  ];

  static List<_Phrase>? _compiled;

  static List<_Phrase> _phrases() {
    final cached = _compiled;
    if (cached != null) return cached;
    final out = <_Phrase>[];
    _rawPhrases.forEach((command, list) {
      for (final p in list) {
        final tokens = _tokens(p);
        if (tokens.isNotEmpty) out.add(_Phrase(command, tokens));
      }
    });
    _compiled = out;
    return out;
  }

  /// تطبيع النص العربي قبل مطابقة الأوامر:
  /// - توحيد أ / إ / آ / ٱ إلى ا
  /// - توحيد ة إلى ه
  /// - توحيد ى / ئ إلى ي و ؤ إلى و
  /// - إزالة جميع علامات التشكيل والتطويل والمسافات الزائدة
  static String normalizeArabic(String input) {
    var t = input.toLowerCase();
    t = t.replaceAll(
      RegExp(r'[\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED\u0640]'),
      '',
    );
    t = t
        .replaceAll(RegExp('[أإآٱ]'), 'ا')
        .replaceAll('ى', 'ي')
        .replaceAll('ة', 'ه')
        .replaceAll('ئ', 'ي')
        .replaceAll('ؤ', 'و');
    t = t.replaceAll(RegExp('[^ء-يa-z0-9\\s]'), ' ');
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  @visibleForTesting
  static String normalize(String input) => normalizeArabic(input);

  static Set<String> _tokens(String input) {
    final out = <String>{};
    for (final raw in normalize(input).split(' ')) {
      if (raw.isEmpty) continue;
      out.add(raw.startsWith('ال') && raw.length > 3 ? raw.substring(2) : raw);
    }
    return out;
  }

  static VoiceCommand? parse(String spoken) {
    final heard = _tokens(spoken);
    if (heard.isEmpty) return null;

    VoiceCommand? best;
    var bestScore = 0;
    var bestPriority = 1 << 30;

    for (final phrase in _phrases()) {
      if (!phrase.tokens.every(heard.contains)) continue;
      final score = phrase.tokens.length;
      final priority = _priority.indexOf(phrase.command);
      if (score > bestScore ||
          (score == bestScore && priority < bestPriority)) {
        best = phrase.command;
        bestScore = score;
        bestPriority = priority;
      }
    }
    return best;
  }
}
