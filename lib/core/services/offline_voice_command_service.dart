import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_to_text.dart';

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

/// خدمة الأوامر الصوتية العربية (تعمل أوفلاين متى توفرت حزمة التعرف العربية على الجهاز).
class OfflineVoiceCommandService extends ChangeNotifier {
  OfflineVoiceCommandService._();
  static final OfflineVoiceCommandService instance =
      OfflineVoiceCommandService._();

  final SpeechToText _speech = SpeechToText();
  final TtsHapticService _tts = TtsHapticService.instance;
  final List<_ScopeEntry> _scopes = <_ScopeEntry>[];

  VoiceUiState _state = VoiceUiState.idle;
  String _heardText = '';
  String? _lastError;
  bool _busy = false;
  bool _initialized = false;
  VoidCallback? _activeDoneCallback;

  VoiceUiState get state => _state;
  String get heardText => _heardText;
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
  // التفعيل
  // ---------------------------------------------------------------------------

  Future<bool> _ensureMicReady() async {
    if (_initialized && _speech.isAvailable) return true;
    _initialized = await _speech.initialize(
      onError: (err) {
        _lastError = err.errorMsg;
        final cb = _activeDoneCallback;
        if (cb != null) cb();
      },
      onStatus: (status) {
        if (status == 'done' || status == 'notListening') {
          final cb = _activeDoneCallback;
          if (cb != null) cb();
        }
      },
    );
    return _initialized;
  }

  Future<void> activate({bool skipPrompt = false}) async {
    if (_busy) {
      if (_state == VoiceUiState.listening) {
        await _speech.stop();
      } else if (_state == VoiceUiState.prompting) {
        await _tts.stop();
      }
      return;
    }
    if (_speech.isListening) return;

    _busy = true;
    _heardText = '';
    _lastError = null;
    try {
      _tts.haptic(HapticKind.tap);

      if (!skipPrompt) {
        _setState(VoiceUiState.prompting);
        await _tts.speakAndWait(
          'تفضل، أنا أستمع إليك',
          timeout: const Duration(seconds: 6),
        );
      }

      final micReady = await _ensureMicReady();
      if (!micReady) {
        _setState(VoiceUiState.idle);
        _tts.haptic(HapticKind.warning);
        await _tts.speak(
          'تعذر تشغيل الميكروفون. تأكد من منح إذن الميكروفون للتطبيق.',
        );
        return;
      }

      _setState(VoiceUiState.listening);
      var heard = await _listenOnce(preferOnDevice: true);

      // الحزمة العربية الأوفلاين غير مثبتة: نحاول مرة واحدة عبر الشبكة.
      if (heard.trim().isEmpty && _isLanguageUnavailable(_lastError)) {
        heard = await _listenOnce(preferOnDevice: false);
      }

      _setState(VoiceUiState.processing);
      await _handleHeard(heard);
    } catch (e) {
      debugPrint('OfflineVoiceCommandService.activate failed: $e');
      await _tts.speak('حدث خطأ بسيط. اضغط زر الميكروفون وحاول مرة أخرى.');
    } finally {
      try {
        _activeDoneCallback = null;
        await _speech.stop();
      } catch (_) {}
      _busy = false;
      _setState(VoiceUiState.idle);
    }
  }

  Future<String> _listenOnce({required bool preferOnDevice}) async {
    var heard = '';
    _lastError = null;
    final done = Completer<void>();
    _activeDoneCallback = () {
      if (!done.isCompleted) done.complete();
    };

    await _speech.listen(
      onResult: (result) {
        heard = result.recognizedWords;
        _heardText = heard;
        notifyListeners();
        if (result.finalResult && !done.isCompleted) {
          done.complete();
        }
      },
      listenOptions: SpeechListenOptions(
        localeId: 'ar-SA',
        listenFor: const Duration(seconds: 8),
        pauseFor: const Duration(seconds: 2),
        onDevice: preferOnDevice,
        listenMode: ListenMode.search,
        partialResults: true,
        cancelOnError: true,
      ),
    );

    await done.future.timeout(const Duration(seconds: 12), onTimeout: () {});
    _activeDoneCallback = null;
    await _speech.stop();
    return heard;
  }

  bool _isLanguageUnavailable(String? error) {
    if (error == null) return false;
    final e = error.toLowerCase();
    return e.contains('language') ||
        e.contains('unavailable') ||
        e.contains('not_supported') ||
        e.contains('server');
  }

  void _setState(VoiceUiState s) {
    if (_state == s) return;
    _state = s;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // تنفيذ الأمر
  // ---------------------------------------------------------------------------

  Future<void> _handleHeard(String heard) async {
    final text = heard.trim();
    if (text.isEmpty) {
      _tts.haptic(HapticKind.warning);
      await _tts.speak(
        'لم أسمع شيئاً. اضغط زر الميكروفون وقل مثلاً: افتح العائلة.',
      );
      return;
    }

    final command = parse(text);
    if (command == null) {
      _tts.haptic(HapticKind.warning);
      await _tts.speak(
        'لم أفهم الأمر. جرّب أن تقول: افتح العائلة، أو: ماذا أقول.',
      );
      return;
    }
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
      'يمكنك أن تقول: استكشاف المحيط،افتح العائلة، اقرأ النص، وصف المشهد، رجوع، أو ماذا أقول.';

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
