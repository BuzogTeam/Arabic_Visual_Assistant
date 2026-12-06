import 'dart:async';

import 'package:flutter/foundation.dart';

import '../core/services/app_settings.dart';
import '../core/services/tts_haptic_service.dart';
import '../theme/app_theme.dart';

/// تطبيع النص العربي لرفع دقة فهم الأوامر الصوتية عبر مختلف اللهجات:
/// - توحيد `أ`، `إ`، `آ` (و `ٱ`) إلى `ا`
/// - توحيد `ة` إلى `ه`
/// - توحيد `ى` إلى `ي`
/// - إزالة التشكيل (الحركات والتطويل) وتنظيف المسافات الزائدة
String normalizeArabic(String input) {
  if (input.isEmpty) return '';
  var text = input.toLowerCase();
  text = text.replaceAll(
    RegExp(r'[\u0610-\u061A\u064B-\u065F\u0670\u06D6-\u06ED\u0640]'),
    '',
  );
  text = text
      .replaceAll(RegExp('[أإآٱ]'), 'ا')
      .replaceAll('ة', 'ه')
      .replaceAll('ى', 'ي');
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

/// جميع نوايا الأوامر الصوتية المدعومة في تطبيق بصيرة.
enum VoiceCommandIntent {
  // --- 1) أمر الإيقاف الفوري ذو الأولوية القصوى (يعمل من أي شاشة) ---
  interrupt,

  // --- 1.5) إنهاء أو إلغاء المكالمة الجارية صوتياً (يعمل من أي شاشة) ---
  endActiveCall,

  // --- 2) أوامر التنقل العام (تعمل من أي شاشة) ---
  navigateExplore,
  navigateAiAssistant,
  navigateFamily,
  navigateSettings,
  navigateBack,
  navigateHome,

  // --- 3) أوامر المظهر وإمكانية الوصول (تعمل من أي شاشة) ---
  themeHighContrast,
  themeDark,
  themeLight,

  // --- 4) الدليل الصوتي السياقي ---
  voiceGuide,

  // --- 5) أوامر سياقية: شاشة استكشاف المحيط / الكاميرا ---
  exploreFlashAuto,
  exploreFlashOn,
  exploreFlashOff,
  exploreStart,
  exploreStop,
  exploreMute,
  exploreUnmute,

  // --- 6) أوامر سياقية: شاشة المساعد الذكي ---
  aiDescribeScene,
  aiReadText,
  aiRepeat,

  // --- 7) أوامر سياقية: شاشة دائرة العائلة ---
  familyGeneralSos,
  familySendLocation,
  familyCall,
}

/// تصنيف الأمر الصوتي لتسهيل التحليل والتوجيه والاختبار.
enum VoiceCommandCategory {
  interrupt,
  navigation,
  contextual,
  settings,
  guide,
  unknown,
}

/// معرف الشاشة النشطة حالياً في مكدس الأوامر الصوتية.
enum VoiceScreenId {
  home,
  explore,
  aiAssistant,
  familyCircle,
  settings,
  other,
}

typedef VoiceCommandCallback = FutureOr<void> Function();

/// طلب تنقل عام يرسله الموجه المركزي إلى طبقة التنقل في التطبيق.
class VoiceNavigationRequest {
  const VoiceNavigationRequest({
    required this.destination,
    this.rawInput = '',
    this.autoAction = false,
    this.cloudInitialMode,
  });

  final VoiceScreenId destination;
  final String rawInput;

  /// هل يبدأ الإجراء الأساسي تلقائياً فور فتح الشاشة (مثل بدء الفحص أو نداء SOS).
  final bool autoAction;

  /// وضع مبدئي اختياري لشاشة المساعد الذكي (`describeScene` أو `readText`).
  final String? cloudInitialMode;
}

typedef VoiceNavigateHandler = Future<bool> Function(
  VoiceNavigationRequest request,
);

typedef VoiceBackHandler = Future<bool> Function({required bool toHome});

/// عنصر واحد في الدليل الصوتي السياقي (للعرض المرئي وللقراءة الصوتية).
class VoiceGuideItem {
  const VoiceGuideItem({
    required this.phrase,
    required this.description,
    required this.intent,
    this.aliases = const <String>[],
  });

  final String phrase;
  final String description;
  final VoiceCommandIntent intent;
  final List<String> aliases;
}

/// محتوى الدليل الصوتي السياقي الكامل للشاشة النشطة.
class VoiceContextualGuide {
  const VoiceContextualGuide({
    required this.screenId,
    required this.screenTitle,
    required this.contextualItems,
    required this.navigationItems,
    required this.accessibilityItems,
    required this.interruptItems,
    required this.spokenSummary,
  });

  final VoiceScreenId screenId;
  final String screenTitle;
  final List<VoiceGuideItem> contextualItems;
  final List<VoiceGuideItem> navigationItems;
  final List<VoiceGuideItem> accessibilityItems;
  final List<VoiceGuideItem> interruptItems;
  final String spokenSummary;
}

/// نتيجة تحليل وتنفيذ أمر صوتي واحد.
class VoiceRouteResult {
  const VoiceRouteResult({
    required this.rawInput,
    required this.normalizedInput,
    required this.intent,
    required this.category,
    required this.handled,
    this.feedbackMessage,
  });

  final String rawInput;
  final String normalizedInput;
  final VoiceCommandIntent? intent;
  final VoiceCommandCategory category;
  final bool handled;
  final String? feedbackMessage;
}

/// سياق الأوامر السياقية المسجل للشاشة النشطة.
class VoiceScreenContext {
  VoiceScreenContext({
    required this.owner,
    required this.screenId,
    required this.screenTitle,
    required this.handlers,
    required this.guideItems,
    required this.spokenGuide,
    this.onBeforeLeave,
    this.onInterrupt,
  });

  final Object owner;
  VoiceScreenId screenId;
  String screenTitle;
  Map<VoiceCommandIntent, VoiceCommandCallback> handlers;
  List<VoiceGuideItem> guideItems;
  String spokenGuide;
  VoiceCommandCallback? onBeforeLeave;
  VoiceCommandCallback? onInterrupt;
}

class _CompiledPhrase {
  const _CompiledPhrase(this.intent, this.tokens);

  final VoiceCommandIntent intent;
  final Set<String> tokens;
}

/// الموجه المركزي الشامل للأوامر الصوتية والدليل الصوتي السياقي في تطبيق بصيرة.
///
/// يجمع بين:
/// - تطبيع عربي متسامح مع اللهجات (`normalizeArabic`)
/// - أمر إيقاف فوري ذي أولوية قصوى يوقف `flutter_tts` من أي شاشة
/// - تنقل عالمي بين الشاشات وإرجاع/عودة للرئيسية
/// - أوامر سياقية مسجلة لكل شاشة نشطة
/// - أوامر المظهر وإمكانية الوصول (التباين العالي، الوضع الليلي، الوضع النهاري)
/// - دليل صوتي سياقي ديناميكي يتغير تلقائياً حسب الشاشة الحالية
class VoiceCommandRouter extends ChangeNotifier {
  VoiceCommandRouter({
    Future<void> Function()? onStopTts,
    Future<void> Function(String text)? onSpeak,
    Future<void> Function(HapticKind kind)? onHaptic,
    Future<void> Function()? onRepeatLast,
    Future<void> Function(AppThemePreference preference)? onThemeChange,
    VoiceNavigateHandler? onNavigate,
    VoiceBackHandler? onBack,
    Future<bool> Function()? onEndActiveCall,
  })  : _onStopTts = onStopTts ?? (() => TtsHapticService.instance.stop()),
        _onSpeak = onSpeak ?? ((text) => TtsHapticService.instance.speak(text)),
        _onHaptic =
            onHaptic ?? ((kind) => TtsHapticService.instance.haptic(kind)),
        _onRepeatLast =
            onRepeatLast ?? (() => TtsHapticService.instance.repeatLast()),
        _onThemeChange = onThemeChange ??
            ((pref) => AppSettings.instance.setThemePreference(pref)),
        _onNavigate = onNavigate,
        _onBack = onBack,
        _onEndActiveCall = onEndActiveCall;

  static final VoiceCommandRouter instance = VoiceCommandRouter();

  /// إتاحة دالة التطبيع كعضو ثابت أيضاً بجانب الدالة العامة `normalizeArabic`.
  static String normalize(String input) => normalizeArabic(input);

  final Future<void> Function() _onStopTts;
  final Future<void> Function(String text) _onSpeak;
  final Future<void> Function(HapticKind kind) _onHaptic;
  final Future<void> Function() _onRepeatLast;
  final Future<void> Function(AppThemePreference preference) _onThemeChange;

  VoiceNavigateHandler? _onNavigate;
  VoiceBackHandler? _onBack;
  Future<bool> Function()? _onEndActiveCall;

  final List<VoiceScreenContext> _scopes = <VoiceScreenContext>[];

  VoiceScreenContext? get activeScreen =>
      _scopes.isEmpty ? null : _scopes.last;

  VoiceScreenId get activeScreenId =>
      activeScreen?.screenId ?? VoiceScreenId.other;

  /// ربط موجه التنقل العام (يُستدعى عند تشغيل التطبيق باستخدام `navigatorKey`).
  void configureNavigation({
    required VoiceNavigateHandler onNavigate,
    required VoiceBackHandler onBack,
  }) {
    _onNavigate = onNavigate;
    _onBack = onBack;
  }

  /// ربط أوامر إنهاء المكالمة الجارية صوتياً من أي شاشة.
  void configureCallActions({
    required Future<bool> Function() onEndActiveCall,
  }) {
    _onEndActiveCall = onEndActiveCall;
  }

  // ---------------------------------------------------------------------------
  // تسجيل وإلغاء سياق الشاشات النشطة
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
    _scopes.removeWhere((s) => identical(s.owner, owner));
    _scopes.add(
      VoiceScreenContext(
        owner: owner,
        screenId: screenId,
        screenTitle: screenTitle,
        handlers: Map<VoiceCommandIntent, VoiceCommandCallback>.of(handlers),
        guideItems: List<VoiceGuideItem>.unmodifiable(guideItems),
        spokenGuide: spokenGuide,
        onBeforeLeave: onBeforeLeave,
        onInterrupt: onInterrupt,
      ),
    );
    notifyListeners();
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
    for (final scope in _scopes) {
      if (identical(scope.owner, owner)) {
        final bool screenChanged = scope.screenId != screenId ||
            scope.screenTitle != screenTitle ||
            scope.spokenGuide != spokenGuide;
        scope.screenId = screenId;
        scope.screenTitle = screenTitle;
        scope.handlers =
            Map<VoiceCommandIntent, VoiceCommandCallback>.of(handlers);
        scope.guideItems = List<VoiceGuideItem>.unmodifiable(guideItems);
        scope.spokenGuide = spokenGuide;
        scope.onBeforeLeave = onBeforeLeave;
        scope.onInterrupt = onInterrupt;
        if (screenChanged) {
          notifyListeners();
        }
        return;
      }
    }
    registerScreen(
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
    final before = _scopes.length;
    _scopes.removeWhere((s) => identical(s.owner, owner));
    if (_scopes.length != before) {
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // قاموس الأوامر العربية (يدعم الفصحى واللهجات الخليجية والمصرية والشامية)
  // ---------------------------------------------------------------------------

  /// كلمات إيقاف فوري حازمة تقطع النطق بأعلى أولوية حتى داخل جمل أطول.
  static const Set<String> _hardInterruptTokens = <String>{
    'توقف',
    'اسكت',
    'كفايه',
    'كفي',
    'صمت',
  };

  static const Map<VoiceCommandIntent, List<String>> _rawPhrases =
      <VoiceCommandIntent, List<String>>{
    // 1) الإيقاف الفوري (Priority Interrupt)
    VoiceCommandIntent.interrupt: <String>[
      'توقف',
      'اسكت',
      'كفايه',
      'كفاية',
      'كفى',
      'كفي',
      'وقف',
      'صمت',
      'توقف عن الكلام',
      'وقف الكلام',
      'اسكت الان',
      'ايقاف النطق',
      'اوقف النطق',
      'خلاص اسكت',
    ],

    // 2) الدليل الصوتي السياقي
    VoiceCommandIntent.voiceGuide: <String>[
      'دليل الاوامر',
      'الدليل الصوتي',
      'دليل الصوت',
      'الاوامر الصوتيه',
      'الاوامر',
      'اوامر',
      'تعليمات',
      'التعليمات',
      'ماذا اقول',
      'ايش اقول',
      'شو اقول',
      'ما هي الاوامر',
      'مساعده الاوامر',
      'مساعده صوتيه',
      'دليل الاستخدام',
    ],

    // 3) المظهر وإمكانية الوصول (Global Settings & Accessibility)
    VoiceCommandIntent.themeHighContrast: <String>[
      'تباين عالي',
      'التباين العالي',
      'وضع التباين العالي',
      'وضع تباين عالي',
      'تفعيل التباين العالي',
      'فعل التباين العالي',
      'شغل التباين العالي',
      'تباين مرتفع',
      'الوان عاليه التباين',
    ],
    VoiceCommandIntent.themeDark: <String>[
      'وضع ليلي',
      'الوضع الليلي',
      'وضع داكن',
      'الوضع الداكن',
      'وضع مظلم',
      'الوضع المظلم',
      'مظهر ليلي',
      'مظهر داكن',
      'شغل الوضع الليلي',
      'فعل الوضع الليلي',
      'ليلي',
      'داكن',
      'مظلم',
    ],
    VoiceCommandIntent.themeLight: <String>[
      'وضع نهاري',
      'الوضع النهاري',
      'وضع فاتح',
      'الوضع الفاتح',
      'وضع مضيء',
      'الوضع المضيء',
      'مظهر نهاري',
      'مظهر فاتح',
      'شغل الوضع النهاري',
      'فعل الوضع النهاري',
      'نهاري',
      'فاتح',
    ],

    // 4) أوامر شاشة استكشاف المحيط والكاميرا (Contextual)
    VoiceCommandIntent.exploreFlashAuto: <String>[
      'فلاش تلقائي',
      'الفلاش التلقائي',
      'شغل الفلاش التلقائي',
      'فعل الفلاش التلقائي',
      'فلاش اوتوماتيك',
    ],
    VoiceCommandIntent.exploreFlashOn: <String>[
      'شغل الفلاش',
      'افتح الفلاش',
      'تشغيل الفلاش',
      'ولع الفلاش',
      'شغل الكشاف',
      'افتح الكشاف',
      'شغل الضوء',
      'افتح الضوء',
      'فلاش',
    ],
    VoiceCommandIntent.exploreFlashOff: <String>[
      'طف الفلاش',
      'طفي الفلاش',
      'اطفئ الفلاش',
      'اطفي الفلاش',
      'اوقف الفلاش',
      'وقف الفلاش',
      'ايقاف الفلاش',
      'اطفاء الفلاش',
      'اقفل الفلاش',
      'سكر الفلاش',
      'طف الكشاف',
      'طفي الكشاف',
      'اقفل الكشاف',
      'طف الضوء',
      'طفي الضوء',
      'سكر الضوء',
    ],
    VoiceCommandIntent.exploreStart: <String>[
      'ابدا',
      'ابدأ',
      'ابدا الفحص',
      'ابدأ الفحص',
      'ابدا الاستكشاف',
      'ابدا الكشف',
      'شغل الفحص',
      'شغل الكشف',
      'استمر',
      'كمل',
    ],
    VoiceCommandIntent.exploreStop: <String>[
      'اوقف',
      'أوقف',
      'اوقف الفحص',
      'ايقاف الفحص',
      'وقف الفحص',
      'اوقف الكشف',
      'ايقاف الكشف',
      'وقف الكشف',
      'ايقاف الاستكشاف',
      'اوقف الاستكشاف',
    ],
    VoiceCommandIntent.exploreMute: <String>[
      'كتم',
      'اكتم',
      'كتم الصوت',
      'اكتم الصوت',
      'صامت',
      'بدون صوت',
      'وضع صامت',
      'اسكات التنبيهات',
    ],
    VoiceCommandIntent.exploreUnmute: <String>[
      'شغل الصوت',
      'تشغيل الصوت',
      'افتح الصوت',
      'الغاء الكتم',
      'الغي الكتم',
      'فك الكتم',
      'رجع الصوت',
      'فعل الصوت',
    ],

    // 5) أوامر شاشة المساعد الذكي (Contextual)
    VoiceCommandIntent.aiDescribeScene: <String>[
      'صف المشهد',
      'صِف المشهد',
      'اوصف المشهد',
      'وصف المشهد',
      'صف الصوره',
      'اوصف الصوره',
      'صف امامي',
      'اوصف امامي',
      'ماذا ترى',
      'ايش قدامي',
      'وش قدامي',
      'شو قدامي',
      'صف',
    ],
    VoiceCommandIntent.aiReadText: <String>[
      'اقرا النص',
      'اقرأ النص',
      'قراءه النص',
      'قراءة النص',
      'اقرا',
      'اقرأ',
      'اقراء',
      'اقرا لي',
      'قراءه',
      'قراءة',
      'نص',
      'النص',
    ],
    VoiceCommandIntent.aiRepeat: <String>[
      'اعد',
      'أعد',
      'كرر',
      'عيد',
      'عيدها',
      'اعد الاجابه',
      'كرر الاجابه',
      'كرر النطق',
      'اعد الكلام',
      'كرر الكلام',
      'مره ثانيه',
      'مرة ثانية',
    ],

    // 6) أوامر شاشة دائرة العائلة (Contextual)
    VoiceCommandIntent.familyGeneralSos: <String>[
      'مساعده عامه',
      'مساعدة عامة',
      'طلب مساعده عامه',
      'اطلب مساعده عامه',
      'استغاثه',
      'استغاثة',
      'نداء استغاثه',
      'ارسل استغاثه',
      'ارسل طلب مساعده',
      'ارسل المساعده',
      'ابعث طلب مساعده',
    ],
    VoiceCommandIntent.familySendLocation: <String>[
      'ارسل موقعي',
      'أرسل موقعي',
      'ارسال موقعي',
      'ابعت موقعي',
      'ابعث موقعي',
      'شارك موقعي',
      'مشاركه موقعي',
      'ارسل الموقع',
      'ارسل مكاني',
      'ابعت مكاني',
      'شارك مكاني',
      'موقعي',
    ],
    // 1.5) إنهاء أو إلغاء المكالمة الجارية صوتياً (من أي شاشة)
    VoiceCommandIntent.endActiveCall: <String>[
      'انهي المكالمه',
      'انهي المكالمة',
      'أنهِ المكالمة',
      'انه المكالمه',
      'انهاء المكالمه',
      'إنهاء المكالمة',
      'اغلق المكالمه',
      'اغلق المكالمة',
      'أغلق المكالمة',
      'الغي المكالمه',
      'الغي المكالمة',
      'ألغِ المكالمة',
      'الغاء المكالمه',
      'إلغاء المكالمة',
      'اقفل المكالمه',
      'اقفل المكالمة',
      'قفل المكالمه',
      'اقفل الخط',
      'انهي الاتصال',
      'اغلق الاتصال',
      'الغي الاتصال',
      'اقفل الاتصال',
      'انهي البث',
      'سكر المكالمه',
      'افصل المكالمه',
      'فصل المكالمه',
      'وقف المكالمه',
      'اوقف المكالمه',
      'ايقاف المكالمه',
    ],

    VoiceCommandIntent.familyCall: <String>[
      'اتصل بالعائله',
      'اتصل بالعائلة',
      'اتصل العائله',
      'اتصل العائلة',
      'اتصل باهلي',
      'كلم اهلي',
      'كلم العائله',
      'تواصل مع العائله',
      'اتصل',
      'اتصال',
      'مكالمه',
      'مكالمة',
    ],

    // 7) أوامر التنقل العام (Global Navigation)
    VoiceCommandIntent.navigateExplore: <String>[
      'استكشاف',
      'استكشاف المحيط',
      'استكشف',
      'استكشف المحيط',
      'اكتشف المحيط',
      'افتح استكشاف المحيط',
      'المحيط',
      'الطريق',
      'العوائق',
      'عوائق',
      'كشف',
      'امامي',
      'ماذا امامي',
      'مسار',
      'المسار',
      'كاميرا',
      'افتح الكاميرا',
      'اشياء',
    ],
    VoiceCommandIntent.navigateAiAssistant: <String>[
      'المساعد',
      'المساعد الذكي',
      'اسال المساعد',
      'اسأل المساعد',
      'افتح المساعد',
      'افتح المساعد الذكي',
      'الذكاء الاصطناعي',
      'اسال الذكاء',
      'مساعد ذكي',
      'وصف',
      'اوصف',
      'اوصفلي',
    ],
    VoiceCommandIntent.navigateFamily: <String>[
      'العائله',
      'العائلة',
      'العايله',
      'مساعده العائله',
      'مساعدة العائلة',
      'اريد مساعده العائله',
      'افتح العائله',
      'دائره العائله',
      'العون العائلي',
      'طوارئ',
      'طواري',
      'طوارىء',
      'نجده',
      'نجدة',
      'اهلي',
      'مساعده',
      'مساعدة',
    ],
    VoiceCommandIntent.navigateSettings: <String>[
      'الاعدادات',
      'الإعدادات',
      'اعدادات',
      'الضبط',
      'ضبط',
      'افتح الاعدادات',
      'افتح الضبط',
      'اعدادات التطبيق',
      'ضبط التطبيق',
    ],
    VoiceCommandIntent.navigateHome: <String>[
      'الرئيسيه',
      'الرئيسية',
      'الصفحه الرئيسيه',
      'الشاشه الرئيسيه',
      'القائمه الرئيسيه',
      'ارجع للرئيسيه',
      'العوده للرئيسيه',
    ],
    VoiceCommandIntent.navigateBack: <String>[
      'رجوع',
      'ارجع',
      'عوده',
      'عودة',
      'العوده',
      'العودة',
      'للخلف',
    ],
  };

  /// ترتيب الأولوية عند تساوي عدد الكلمات المطابقة.
  static const List<VoiceCommandIntent> _priorityOrder = <VoiceCommandIntent>[
    VoiceCommandIntent.interrupt,
    VoiceCommandIntent.endActiveCall,
    VoiceCommandIntent.themeHighContrast,
    VoiceCommandIntent.themeDark,
    VoiceCommandIntent.themeLight,
    VoiceCommandIntent.voiceGuide,
    VoiceCommandIntent.exploreFlashAuto,
    VoiceCommandIntent.exploreFlashOff,
    VoiceCommandIntent.exploreFlashOn,
    VoiceCommandIntent.exploreMute,
    VoiceCommandIntent.exploreUnmute,
    VoiceCommandIntent.exploreStop,
    VoiceCommandIntent.exploreStart,
    VoiceCommandIntent.aiDescribeScene,
    VoiceCommandIntent.aiReadText,
    VoiceCommandIntent.aiRepeat,
    VoiceCommandIntent.familySendLocation,
    VoiceCommandIntent.familyGeneralSos,
    VoiceCommandIntent.familyCall,
    VoiceCommandIntent.navigateExplore,
    VoiceCommandIntent.navigateAiAssistant,
    VoiceCommandIntent.navigateFamily,
    VoiceCommandIntent.navigateSettings,
    VoiceCommandIntent.navigateHome,
    VoiceCommandIntent.navigateBack,
  ];

  static List<_CompiledPhrase>? _compiledCache;

  static List<_CompiledPhrase> get _compiledPhrases {
    final cached = _compiledCache;
    if (cached != null) return cached;
    final list = <_CompiledPhrase>[];
    _rawPhrases.forEach((intent, phrases) {
      for (final phrase in phrases) {
        final tokens = _matchingTokens(phrase);
        if (tokens.isNotEmpty) {
          list.add(_CompiledPhrase(intent, tokens));
        }
      }
    });
    _compiledCache = list;
    return list;
  }

  /// تحويل النص المطبّع إلى مجموعة رموز للمطابقة المتسامحة مع الهمزات و"ال" التعريف.
  static Set<String> _matchingTokens(String input) {
    var clean = normalizeArabic(input)
        .replaceAll('ئ', 'ي')
        .replaceAll('ؤ', 'و')
        .replaceAll('يء', 'ي')
        .replaceAll(RegExp('[^ء-يa-z0-9\\s]'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    final tokens = <String>{};
    for (final raw in clean.split(' ')) {
      if (raw.isEmpty) continue;
      tokens.add(_stripDefiniteArticle(raw));
    }
    return tokens;
  }

  static String _stripDefiniteArticle(String token) {
    if (token.startsWith('ال') && token.length > 3) {
      return token.substring(2);
    }
    return token;
  }

  /// يتحقق سريعاً إذا كان النص الجزئي من الميكروفون يمثل أمر إيقاف فوري حازم.
  bool isImmediateInterrupt(String rawText) {
    final tokens = _matchingTokens(rawText);
    if (tokens.isEmpty) return false;
    return tokens.any(_hardInterruptTokens.contains);
  }

  /// يحدد التصنيف الدلالي للأمر.
  static VoiceCommandCategory categoryFor(VoiceCommandIntent? intent) {
    if (intent == null) return VoiceCommandCategory.unknown;
    switch (intent) {
      case VoiceCommandIntent.interrupt:
      case VoiceCommandIntent.endActiveCall:
        return VoiceCommandCategory.interrupt;
      case VoiceCommandIntent.navigateExplore:
      case VoiceCommandIntent.navigateAiAssistant:
      case VoiceCommandIntent.navigateFamily:
      case VoiceCommandIntent.navigateSettings:
      case VoiceCommandIntent.navigateBack:
      case VoiceCommandIntent.navigateHome:
        return VoiceCommandCategory.navigation;
      case VoiceCommandIntent.themeHighContrast:
      case VoiceCommandIntent.themeDark:
      case VoiceCommandIntent.themeLight:
        return VoiceCommandCategory.settings;
      case VoiceCommandIntent.voiceGuide:
        return VoiceCommandCategory.guide;
      case VoiceCommandIntent.exploreFlashAuto:
      case VoiceCommandIntent.exploreFlashOn:
      case VoiceCommandIntent.exploreFlashOff:
      case VoiceCommandIntent.exploreStart:
      case VoiceCommandIntent.exploreStop:
      case VoiceCommandIntent.exploreMute:
      case VoiceCommandIntent.exploreUnmute:
      case VoiceCommandIntent.aiDescribeScene:
      case VoiceCommandIntent.aiReadText:
      case VoiceCommandIntent.aiRepeat:
      case VoiceCommandIntent.familyGeneralSos:
      case VoiceCommandIntent.familySendLocation:
      case VoiceCommandIntent.familyCall:
        return VoiceCommandCategory.contextual;
    }
  }

  /// يحلل النص العربي المنطوق ويعيد النية المطابقة بدقة عالية عبر اللهجات.
  VoiceCommandIntent? parse(String spoken) {
    final heard = _matchingTokens(spoken);
    if (heard.isEmpty) return null;

    // أولوية قصوى لكلمات الإيقاف الفوري الحازمة من أي شاشة.
    if (heard.any(_hardInterruptTokens.contains)) {
      return VoiceCommandIntent.interrupt;
    }

    VoiceCommandIntent? bestIntent;
    var bestScore = 0;
    var bestPriority = 1 << 30;

    for (final phrase in _compiledPhrases) {
      if (!phrase.tokens.every(heard.contains)) continue;
      final score = phrase.tokens.length;
      final priority = _priorityOrder.indexOf(phrase.intent);
      if (score > bestScore ||
          (score == bestScore && priority < bestPriority)) {
        bestIntent = phrase.intent;
        bestScore = score;
        bestPriority = priority;
      }
    }

    return bestIntent;
  }

  // ---------------------------------------------------------------------------
  // تنفيذ وتوجيه الأوامر
  // ---------------------------------------------------------------------------

  /// يعالج نصاً منطوقاً بالكامل: تطبيع -> تحليل -> تنفيذ فوري (أولوية، سياقي، عام، مظهر).
  Future<VoiceRouteResult> handleVoiceInput(String rawInput) async {
    final normalized = normalizeArabic(rawInput);
    final intent = parse(rawInput);

    if (intent == null) {
      unawaited(_onHaptic(HapticKind.warning));
      const msg =
          'لم أفهم الأمر. قل: دليل الأوامر، لأسمعك الأوامر المتاحة في هذه الشاشة.';
      await _onSpeak(msg);
      return VoiceRouteResult(
        rawInput: rawInput,
        normalizedInput: normalized,
        intent: null,
        category: VoiceCommandCategory.unknown,
        handled: false,
        feedbackMessage: msg,
      );
    }

    return executeIntent(
      intent,
      rawInput: rawInput,
      normalizedInput: normalized,
    );
  }

  /// ينفذ نية أمر صوتي محددة مباشرةً (مفيد أيضاً عند الضغط على عنصر في الدليل الصوتي).
  Future<VoiceRouteResult> executeIntent(
    VoiceCommandIntent intent, {
    String rawInput = '',
    String? normalizedInput,
  }) async {
    final normalized = normalizedInput ?? normalizeArabic(rawInput);
    final category = categoryFor(intent);
    final scope = activeScreen;

    // 1) أمر الإيقاف الفوري ذو الأولوية القصوى — يوقف النطق فوراً من أي شاشة بلا كلام إضافي.
    if (intent == VoiceCommandIntent.interrupt) {
      await _onStopTts();
      if (scope?.onInterrupt != null) {
        await scope!.onInterrupt!();
      }
      await _onStopTts();
      unawaited(_onHaptic(HapticKind.tap));
      return VoiceRouteResult(
        rawInput: rawInput,
        normalizedInput: normalized,
        intent: intent,
        category: category,
        handled: true,
      );
    }

    // 1.5) إنهاء أو إلغاء المكالمة الجارية صوتياً من أي شاشة (مفتوحة أو مصغّرة).
    if (intent == VoiceCommandIntent.endActiveCall) {
      await _onStopTts();
      final ended = await (_onEndActiveCall?.call() ?? Future.value(false));
      if (ended) {
        const msg = 'تم إنهاء المكالمة';
        unawaited(_onHaptic(HapticKind.tap));
        await _onSpeak(msg);
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: category,
          handled: true,
          feedbackMessage: msg,
        );
      }
      const msg = 'لا توجد مكالمة جارية حالياً.';
      unawaited(_onHaptic(HapticKind.warning));
      await _onSpeak(msg);
      return VoiceRouteResult(
        rawInput: rawInput,
        normalizedInput: normalized,
        intent: intent,
        category: category,
        handled: true,
        feedbackMessage: msg,
      );
    }

    // 2) الدليل الصوتي السياقي
    if (intent == VoiceCommandIntent.voiceGuide) {
      final guide = getContextualGuide();
      unawaited(_onHaptic(HapticKind.success));
      await _onSpeak(guide.spokenSummary);
      return VoiceRouteResult(
        rawInput: rawInput,
        normalizedInput: normalized,
        intent: intent,
        category: category,
        handled: true,
        feedbackMessage: guide.spokenSummary,
      );
    }

    // 3) أوامر المظهر وإمكانية الوصول العالمية
    if (category == VoiceCommandCategory.settings) {
      return _executeThemeCommand(intent, rawInput, normalized);
    }

    // 4) أوامر التنقل العالمية
    if (category == VoiceCommandCategory.navigation) {
      return _executeNavigationCommand(intent, rawInput, normalized);
    }

    // 5) الأوامر السياقية للشاشة النشطة
    final contextualHandler = scope?.handlers[intent];
    if (contextualHandler != null) {
      unawaited(_onHaptic(HapticKind.success));
      await contextualHandler();
      return VoiceRouteResult(
        rawInput: rawInput,
        normalizedInput: normalized,
        intent: intent,
        category: category,
        handled: true,
      );
    }

    // 6) بدائل ذكية وآمنة للأوامر السياقية عند استدعائها من خارج شاشتها
    return _executeContextualFallback(intent, rawInput, normalized);
  }

  Future<VoiceRouteResult> _executeThemeCommand(
    VoiceCommandIntent intent,
    String rawInput,
    String normalized,
  ) async {
    final AppThemePreference target;
    final String msg;
    switch (intent) {
      case VoiceCommandIntent.themeHighContrast:
        target = AppThemePreference.highContrast;
        msg = 'تم تفعيل وضع التباين العالي.';
        break;
      case VoiceCommandIntent.themeDark:
        target = AppThemePreference.dark;
        msg = 'تم تفعيل الوضع الليلي.';
        break;
      case VoiceCommandIntent.themeLight:
        target = AppThemePreference.light;
        msg = 'تم تفعيل الوضع النهاري.';
        break;
      default:
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: VoiceCommandCategory.settings,
          handled: false,
        );
    }

    await _onThemeChange(target);
    unawaited(_onHaptic(HapticKind.success));
    await _onSpeak(msg);
    return VoiceRouteResult(
      rawInput: rawInput,
      normalizedInput: normalized,
      intent: intent,
      category: VoiceCommandCategory.settings,
      handled: true,
      feedbackMessage: msg,
    );
  }

  Future<VoiceRouteResult> _executeNavigationCommand(
    VoiceCommandIntent intent,
    String rawInput,
    String normalized,
  ) async {
    final scope = activeScreen;

    // الرجوع أو العودة للرئيسية
    if (intent == VoiceCommandIntent.navigateBack ||
        intent == VoiceCommandIntent.navigateHome) {
      final toHome = intent == VoiceCommandIntent.navigateHome;
      // إذا عرّفت الشاشة معالجاً مخصصاً للرجوع ننفذه أولاً.
      final customBack = scope?.handlers[intent];
      if (customBack != null) {
        unawaited(_onHaptic(HapticKind.success));
        await customBack();
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: VoiceCommandCategory.navigation,
          handled: true,
        );
      }

      if (scope?.screenId == VoiceScreenId.home) {
        const msg = 'أنت في الشاشة الرئيسية بالفعل.';
        unawaited(_onHaptic(HapticKind.tap));
        await _onSpeak(msg);
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: VoiceCommandCategory.navigation,
          handled: true,
          feedbackMessage: msg,
        );
      }

      if (scope?.onBeforeLeave != null) {
        await scope!.onBeforeLeave!();
      }
      final didPop = await (_onBack?.call(toHome: toHome) ?? Future.value(false));
      if (didPop) {
        unawaited(_onHaptic(HapticKind.success));
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: VoiceCommandCategory.navigation,
          handled: true,
        );
      }

      const msg = 'أنت في الشاشة الرئيسية بالفعل.';
      unawaited(_onHaptic(HapticKind.tap));
      await _onSpeak(msg);
      return VoiceRouteResult(
        rawInput: rawInput,
        normalizedInput: normalized,
        intent: intent,
        category: VoiceCommandCategory.navigation,
        handled: true,
        feedbackMessage: msg,
      );
    }

    // تحديد الشاشة الوجهة
    final VoiceScreenId destination;
    final String alreadyHereMsg;
    var autoAction = false;
    String? cloudMode;

    switch (intent) {
      case VoiceCommandIntent.navigateExplore:
        destination = VoiceScreenId.explore;
        alreadyHereMsg = 'أنت في شاشة استكشاف المحيط بالفعل.';
        autoAction = true;
        break;
      case VoiceCommandIntent.navigateAiAssistant:
        destination = VoiceScreenId.aiAssistant;
        alreadyHereMsg = 'أنت في شاشة المساعد الذكي بالفعل.';
        // إذا قال "وصف" أو "اوصف" أثناء وجوده خارج المساعد، نفتح المساعد بوصف مباشر.
        if (normalized.contains('وصف')) {
          cloudMode = 'describeScene';
        }
        break;
      case VoiceCommandIntent.navigateFamily:
        destination = VoiceScreenId.familyCircle;
        alreadyHereMsg =
            'أنت في شاشة دائرة العائلة بالفعل. يمكنك قول: مساعدة عامة، أرسل موقعي، أو اتصل بالعائلة.';
        break;
      case VoiceCommandIntent.navigateSettings:
        destination = VoiceScreenId.settings;
        alreadyHereMsg = 'أنت في شاشة الإعدادات بالفعل.';
        break;
      default:
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: VoiceCommandCategory.navigation,
          handled: false,
        );
    }

    // إذا كان المستخدم في نفس الشاشة بالفعل:
    if (scope?.screenId == destination) {
      // في المساعد الذكي: أمر "وصف" يشغل وصف المشهد مباشرة.
      if (destination == VoiceScreenId.aiAssistant &&
          cloudMode == 'describeScene' &&
          scope?.handlers[VoiceCommandIntent.aiDescribeScene] != null) {
        unawaited(_onHaptic(HapticKind.success));
        await scope!.handlers[VoiceCommandIntent.aiDescribeScene]!();
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: VoiceCommandCategory.contextual,
          handled: true,
        );
      }

      // معالج مخصص للشاشة إذا كانت هي نفسها الوجهة (مثلاً بدء الفحص في الاستكشاف).
      final sameScreenHandler = scope?.handlers[intent];
      if (sameScreenHandler != null) {
        unawaited(_onHaptic(HapticKind.success));
        await sameScreenHandler();
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: VoiceCommandCategory.navigation,
          handled: true,
        );
      }

      unawaited(_onHaptic(HapticKind.tap));
      await _onSpeak(alreadyHereMsg);
      return VoiceRouteResult(
        rawInput: rawInput,
        normalizedInput: normalized,
        intent: intent,
        category: VoiceCommandCategory.navigation,
        handled: true,
        feedbackMessage: alreadyHereMsg,
      );
    }

    // تنظيف الشاشة الحالية (مثل إيقاف الكاميرا أو الفحص) قبل الانتقال.
    if (scope?.onBeforeLeave != null) {
      await scope!.onBeforeLeave!();
    }

    final navigated = await (_onNavigate?.call(
          VoiceNavigationRequest(
            destination: destination,
            rawInput: rawInput,
            autoAction: autoAction,
            cloudInitialMode: cloudMode,
          ),
        ) ??
        Future.value(false));

    if (navigated) {
      unawaited(_onHaptic(HapticKind.success));
      return VoiceRouteResult(
        rawInput: rawInput,
        normalizedInput: normalized,
        intent: intent,
        category: VoiceCommandCategory.navigation,
        handled: true,
      );
    }

    const unavailable = 'تعذر الانتقال إلى الشاشة المطلوبة حالياً.';
    unawaited(_onHaptic(HapticKind.warning));
    await _onSpeak(unavailable);
    return VoiceRouteResult(
      rawInput: rawInput,
      normalizedInput: normalized,
      intent: intent,
      category: VoiceCommandCategory.navigation,
      handled: false,
      feedbackMessage: unavailable,
    );
  }

  Future<VoiceRouteResult> _executeContextualFallback(
    VoiceCommandIntent intent,
    String rawInput,
    String normalized,
  ) async {
    final scope = activeScreen;

    switch (intent) {
      // "أوقف" خارج شاشة الاستكشاف يعمل كإيقاف آمن للنطق.
      case VoiceCommandIntent.exploreStop:
        await _onStopTts();
        unawaited(_onHaptic(HapticKind.tap));
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: VoiceCommandCategory.contextual,
          handled: true,
        );

      // "أعد" / "كرر" يعمل عالمياً لتكرار آخر نطق إذا لم تسجل الشاشة معالجاً مخصصاً.
      case VoiceCommandIntent.aiRepeat:
        unawaited(_onHaptic(HapticKind.tap));
        await _onRepeatLast();
        return VoiceRouteResult(
          rawInput: rawInput,
          normalizedInput: normalized,
          intent: intent,
          category: VoiceCommandCategory.contextual,
          handled: true,
        );

      // أوامر المساعد الذكي من خارج الشاشة تنقلك إليه مع تنفيذ مباشر.
      case VoiceCommandIntent.aiDescribeScene:
      case VoiceCommandIntent.aiReadText:
        if (_onNavigate != null) {
          if (scope?.onBeforeLeave != null) {
            await scope!.onBeforeLeave!();
          }
          final mode = intent == VoiceCommandIntent.aiDescribeScene
              ? 'describeScene'
              : 'readText';
          final ok = await _onNavigate!(
            VoiceNavigationRequest(
              destination: VoiceScreenId.aiAssistant,
              rawInput: rawInput,
              autoAction: true,
              cloudInitialMode: mode,
            ),
          );
          if (ok) {
            unawaited(_onHaptic(HapticKind.success));
            return VoiceRouteResult(
              rawInput: rawInput,
              normalizedInput: normalized,
              intent: intent,
              category: VoiceCommandCategory.navigation,
              handled: true,
            );
          }
        }
        break;

      // أوامر الطوارئ/الاستغاثة والاتصال من خارج العائلة تفتح شاشة العائلة فوراً.
      case VoiceCommandIntent.familyGeneralSos:
      case VoiceCommandIntent.familyCall:
        if (_onNavigate != null) {
          if (scope?.onBeforeLeave != null) {
            await scope!.onBeforeLeave!();
          }
          final ok = await _onNavigate!(
            VoiceNavigationRequest(
              destination: VoiceScreenId.familyCircle,
              rawInput: rawInput,
              autoAction: intent == VoiceCommandIntent.familyGeneralSos,
            ),
          );
          if (ok) {
            unawaited(_onHaptic(HapticKind.success));
            return VoiceRouteResult(
              rawInput: rawInput,
              normalizedInput: normalized,
              intent: intent,
              category: VoiceCommandCategory.navigation,
              handled: true,
            );
          }
        }
        break;

      default:
        break;
    }

    final hint = _contextualUnavailableHint(intent);
    unawaited(_onHaptic(HapticKind.warning));
    await _onSpeak(hint);
    return VoiceRouteResult(
      rawInput: rawInput,
      normalizedInput: normalized,
      intent: intent,
      category: VoiceCommandCategory.contextual,
      handled: false,
      feedbackMessage: hint,
    );
  }

  String _contextualUnavailableHint(VoiceCommandIntent intent) {
    switch (intent) {
      case VoiceCommandIntent.exploreFlashAuto:
      case VoiceCommandIntent.exploreFlashOn:
      case VoiceCommandIntent.exploreFlashOff:
      case VoiceCommandIntent.exploreStart:
      case VoiceCommandIntent.exploreMute:
      case VoiceCommandIntent.exploreUnmute:
        return 'هذا الأمر متاح داخل شاشة استكشاف المحيط. قل: استكشاف المحيط للانتقال إليها.';
      case VoiceCommandIntent.familySendLocation:
      case VoiceCommandIntent.familyGeneralSos:
      case VoiceCommandIntent.familyCall:
        return 'هذا الأمر متاح داخل شاشة العائلة. قل: العائلة للانتقال إليها.';
      case VoiceCommandIntent.aiDescribeScene:
      case VoiceCommandIntent.aiReadText:
        return 'هذا الأمر متاح داخل شاشة المساعد الذكي. قل: المساعد الذكي للانتقال إليها.';
      default:
        return 'هذا الأمر غير متاح في هذه الشاشة. قل: دليل الأوامر لسماع الأوامر المتاحة.';
    }
  }

  // ---------------------------------------------------------------------------
  // الدليل الصوتي السياقي (Contextual Voice Guide)
  // ---------------------------------------------------------------------------

  static const List<VoiceGuideItem> globalNavigationGuideItems =
      <VoiceGuideItem>[
    VoiceGuideItem(
      phrase: 'استكشاف المحيط',
      aliases: <String>['استكشاف', 'الطريق', 'العوائق'],
      description: 'الانتقال إلى استكشاف الطريق والعوائق',
      intent: VoiceCommandIntent.navigateExplore,
    ),
    VoiceGuideItem(
      phrase: 'المساعد الذكي',
      aliases: <String>['المساعد', 'اسأل المساعد', 'وصف'],
      description: 'الانتقال إلى وصف المشاهد وقراءة النصوص',
      intent: VoiceCommandIntent.navigateAiAssistant,
    ),
    VoiceGuideItem(
      phrase: 'العائلة',
      aliases: <String>['مساعدة العائلة', 'طوارئ', 'نجدة'],
      description: 'الانتقال إلى دائرة العون العائلي',
      intent: VoiceCommandIntent.navigateFamily,
    ),
    VoiceGuideItem(
      phrase: 'الإعدادات',
      aliases: <String>['الضبط'],
      description: 'فتح إعدادات المظهر وسرعة النطق',
      intent: VoiceCommandIntent.navigateSettings,
    ),
    VoiceGuideItem(
      phrase: 'رجوع / الرئيسية',
      aliases: <String>['ارجع', 'الرئيسية'],
      description: 'الرجوع خطوة أو العودة للشاشة الرئيسية',
      intent: VoiceCommandIntent.navigateBack,
    ),
  ];

  static const List<VoiceGuideItem> globalAccessibilityGuideItems =
      <VoiceGuideItem>[
    VoiceGuideItem(
      phrase: 'تباين عالي',
      description: 'تفعيل وضع التباين العالي لضعاف البصر',
      intent: VoiceCommandIntent.themeHighContrast,
    ),
    VoiceGuideItem(
      phrase: 'وضع ليلي',
      description: 'التبديل إلى الوضع الداكن الهادئ',
      intent: VoiceCommandIntent.themeDark,
    ),
    VoiceGuideItem(
      phrase: 'وضع نهاري',
      description: 'التبديل إلى الوضع الفاتح',
      intent: VoiceCommandIntent.themeLight,
    ),
  ];

  static const List<VoiceGuideItem> globalInterruptGuideItems =
      <VoiceGuideItem>[
    VoiceGuideItem(
      phrase: 'توقف / اسكت / كفاية / وقف',
      description: 'إيقاف النطق الصوتي فوراً من أي شاشة',
      intent: VoiceCommandIntent.interrupt,
    ),
  ];

  /// يُنشئ الدليل الصوتي السياقي الكامل بناءً على الشاشة النشطة حالياً.
  VoiceContextualGuide getContextualGuide() {
    final scope = activeScreen;
    final screenId = scope?.screenId ?? VoiceScreenId.home;
    final screenTitle = scope?.screenTitle ?? 'تطبيق بصيرة';
    final contextual = scope?.guideItems ?? const <VoiceGuideItem>[];

    final spokenSummary = (scope != null && scope.spokenGuide.trim().isNotEmpty)
        ? scope.spokenGuide.trim()
        : _buildDefaultSpokenGuide(screenTitle, contextual);

    return VoiceContextualGuide(
      screenId: screenId,
      screenTitle: screenTitle,
      contextualItems: contextual,
      navigationItems: globalNavigationGuideItems,
      accessibilityItems: globalAccessibilityGuideItems,
      interruptItems: globalInterruptGuideItems,
      spokenSummary: spokenSummary,
    );
  }

  /// ينطق الدليل الصوتي السياقي للشاشة النشطة حالياً.
  Future<void> speakContextualGuide() async {
    final guide = getContextualGuide();
    unawaited(_onHaptic(HapticKind.tap));
    await _onSpeak(guide.spokenSummary);
  }

  String _buildDefaultSpokenGuide(
    String screenTitle,
    List<VoiceGuideItem> contextual,
  ) {
    final buffer = StringBuffer('أنت الآن في $screenTitle. ');
    if (contextual.isNotEmpty) {
      final phrases = contextual.map((e) => e.phrase).join('، ');
      buffer.write('أوامر هذه الشاشة: $phrases. ');
    }
    buffer.write(
      'الأوامر العامة من أي شاشة: استكشاف المحيط، المساعد الذكي، العائلة، الإعدادات، '
      'تباين عالي، وضع ليلي، وضع نهاري، رجوع، أو قل توقف لإيقاف الصوت فوراً.',
    );
    return buffer.toString();
  }
}
