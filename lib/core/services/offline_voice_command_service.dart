import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:speech_to_text/speech_recognition_error.dart';
import 'package:speech_to_text/speech_to_text.dart';

import 'arabic_locale_resolver.dart';
import 'tts_haptic_service.dart';

/// الأوامر الصوتية المدعومة.
enum VoiceCommand {
  /// "أريد مساعدة العائلة" / "افتح العائلة" / "أهلي" / "طوارئ"
  openFamily,

  /// "أرسل طلب مساعدة" / "أرسل الرسالة"
  sendHelp,

  /// "اتصال" / "اتصل بالعائلة"
  callFamily,

  exploreSurroundings,

  /// "اقرأ النص" / "قراءة"
  readText,

  /// "وصف المشهد" / "ماذا أمامي" / "كاميرا"
  describeScene,

  /// "العودة" / "رجوع" / "الرئيسية"
  goBack,

  /// "مساعدة الأوامر" / "ماذا أقول"
  showHelp,
}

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

  Future<bool> _ensureMicReady() async {
    if (_initialized && _speech.isAvailable) {
      _attachListeners();
      if (!_localeResolved) {
        _resolvedLocaleId = await ArabicLocaleResolver.resolveFromSpeech(
          _speech,
        );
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
        _resolvedLocaleId = await ArabicLocaleResolver.resolveFromSpeech(
          _speech,
        );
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

      // 4) بدء الاستماع باستخدام أفضل لغة عربية متاحة مع استرداد تلقائي مضبوط عند الخطأ/الصمت.
      _setState(VoiceUiState.listening);
      var heard = await _listenOnce(localeId: _resolvedLocaleId);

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
        heard = await _listenOnce(localeId: _resolvedLocaleId);
      }

      // استرداد عند عدم توفر اللغة المحددة: المحاولة بلغة النظام الافتراضية (localeId: null).
      if (!_userCancelled &&
          heard.trim().isEmpty &&
          _isLanguageOrClientError(_lastError) &&
          _resolvedLocaleId != null) {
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
            heard = await _listenOnce(localeId: _resolvedLocaleId);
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
          'لم أفهم الأمر. جرّب أن تقول: افتح العائلة، أو: ماذا أقول.';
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

    if (command == VoiceCommand.showHelp) {
      _tts.haptic(HapticKind.success);
      await _tts.speak(top?.helpText ?? _defaultHelp);
      return;
    }

    final action = top?.handlers[command];
    if (action == null) {
      _tts.haptic(HapticKind.warning);
      await _tts.speak(_unavailableMessage(command));
      return;
    }

    _tts.haptic(HapticKind.success);
    await action();
  }

  String get _defaultHelp =>
      'يمكنك أن تقول: استكشاف المحيط، افتح العائلة، اقرأ النص، وصف المشهد، رجوع، أو ماذا أقول.';

  String _unavailableMessage(VoiceCommand command) {
    switch (command) {
      case VoiceCommand.sendHelp:
      case VoiceCommand.callFamily:
        return 'هذا الأمر متاح داخل صفحة العائلة. قل: افتح العائلة.';
      case VoiceCommand.goBack:
        return 'أنت في الشاشة الرئيسية بالفعل.';
      default:
        return 'هذا الأمر غير متاح هنا. قل: ماذا أقول، لأسمعك الأوامر المتاحة.';
    }
  }

  // ---------------------------------------------------------------------------
  // فهم الأمر (تطبيع عربي + مطابقة كلمات)
  // ---------------------------------------------------------------------------

  static const Map<VoiceCommand, List<String>> _rawPhrases =
      <VoiceCommand, List<String>>{
    VoiceCommand.showHelp: [
      'مساعدة الأوامر',
      'ماذا أقول',
      'ماذا اقول',
      'ما هي الأوامر',
      'الأوامر',
    ],
    VoiceCommand.sendHelp: [
      'أرسل طلب مساعدة',
      'ارسل طلب مساعدة',
      'أرسل الرسالة',
      'ارسل الرسالة',
      'أرسل رسالة',
      'أرسل المساعدة',
      'ابعث طلب مساعدة',
      'أرسل طلب',
    ],
    VoiceCommand.callFamily: [
      'اتصال',
      'اتصل',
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
      'أهلي',
      'اهلي',
      'طوارئ',
      'طوارىء',
    ],
    VoiceCommand.readText: [
      'اقرأ النص',
      'اقرا النص',
      'قراءة النص',
      'اقرأ',
      'قراءة',
      'قراءه',
    ],
    VoiceCommand.describeScene: [
      'وصف المشهد',
      'صف المشهد',
      'ماذا أمامي',
      'ماذا امامي',
      'كاميرا',
      'افتح الكاميرا',
    ],
    VoiceCommand.goBack: [
      'العودة',
      'رجوع',
      'ارجع',
      'الرئيسية',
      'الصفحة الرئيسية',
      'عودة',
    ],
    VoiceCommand.exploreSurroundings: [
      'استكشاف المحيط',
      'استكشف المحيط',
      'اكتشف المحيط',
      'المحيط',
      'الطريق',
      'افتح استكشاف المحيط',
    ],
  };

  static const List<VoiceCommand> _priority = <VoiceCommand>[
    VoiceCommand.showHelp,
    VoiceCommand.sendHelp,
    VoiceCommand.callFamily,
    VoiceCommand.openFamily,
    VoiceCommand.readText,
    VoiceCommand.exploreSurroundings,
    VoiceCommand.describeScene,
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

  @visibleForTesting
  static String normalize(String input) {
    var t = input.toLowerCase();
    t = t.replaceAll(RegExp('[ً-ٰٟـ]'), '');
    t = t
        .replaceAll(RegExp('[أإآٱ]'), 'ا')
        .replaceAll('ى', 'ي')
        .replaceAll('ة', 'ه')
        .replaceAll('ئ', 'ي')
        .replaceAll('ؤ', 'و');
    t = t.replaceAll(RegExp('[^ء-يa-z0-9\\s]'), ' ');
    return t.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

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
