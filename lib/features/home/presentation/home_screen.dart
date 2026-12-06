import 'package:flutter/material.dart';

import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../core/widgets/voice_command_scope.dart';
import '../../../services/voice_command_router.dart';
import '../../../theme/app_theme.dart';
import '../../cloud_ai/presentation/cloud_ask_screen.dart';
import '../../family/presentation/family_circle_screen.dart';
import '../../family/presentation/family_helper_dashboard_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../vision/presentation/live_vision_screen.dart';

/// الشاشة الرئيسية لتطبيق "بصيرة": تصميم نفسي هادئ وعالي الوضوح للمكفوفين وضعاف البصر.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  static const Key linkedHelperBannerKey = ValueKey<String>(
    'home_linked_family_helper_banner',
  );

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  final FamilyHelpService _familyService = FamilyHelpService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      TtsHapticService.instance.speak(
        'مرحباً بك في بصيرة، مساعدك البصري الذكي. '
        'الزر الأول: استكشاف المحيط. الزر الثاني: اسأل المساعد الذكي. '
        'الزر الثالث: اطلب مساعدة العائلة. '
        'أو اضغط زر الميكروفون في الأسفل، أو اضغط مطولاً في أي مكان لتتحدث بأمرك.',
      );
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    if (!mounted) return;
    // ضمان استمرار مستمع نداءات العون العالمي بعد العودة إلى الشاشة الرئيسية
    _familyService.startGlobalIncomingCallListener();
    TtsHapticService.instance.speak('الشاشة الرئيسية في بصيرة');
  }

  Widget _buildLinkedHelperQuickAccess(
    BuildContext context,
    ThemeData theme,
    ColorScheme scheme,
    BasiraThemeExtras extras,
  ) {
    final available = _familyService.isAvailable;
    final linkedName = _familyService.linkedFamilyName?.trim();
    final statusText = available
        ? (linkedName != null && linkedName.isNotEmpty
            ? 'متاح لمساعدة $linkedName'
            : 'متاح لاستقبال نداءات العائلة')
        : 'غير متاح حالياً · اضغط للتعديل';
    final accent = available ? extras.success : extras.subtleText;

    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Semantics(
        key: HomeScreen.linkedHelperBannerKey,
        button: true,
        label: 'لوحة فرد العائلة. $statusText',
        hint: 'يفتح لوحة فرد العائلة مباشرة مع الاحتفاظ بربط العائلة',
        excludeSemantics: true,
        onTap: () => _open(const FamilyHelperDashboardScreen()),
        child: Material(
          color: scheme.surface,
          borderRadius: BorderRadius.circular(16),
          child: InkWell(
            borderRadius: BorderRadius.circular(16),
            onTap: () {
              TtsHapticService.instance.haptic(HapticKind.tap);
              _open(const FamilyHelperDashboardScreen());
            },
            child: Container(
              constraints: const BoxConstraints(minHeight: 50),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                  color: extras.isHighContrast
                      ? scheme.primary
                      : accent.withValues(alpha: 0.65),
                  width: extras.interactiveBorderWidth,
                ),
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: extras.isHighContrast
                          ? extras.surfaceElevated
                          : accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Icon(
                      Icons.volunteer_activism_rounded,
                      color: extras.isHighContrast ? scheme.primary : accent,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'لوحة فرد العائلة',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: scheme.onSurface,
                          ),
                        ),
                        Text(
                          statusText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: extras.subtleText,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Icon(
                    Icons.arrow_forward_ios_rounded,
                    size: 16,
                    color: scheme.onSurface.withValues(alpha: 0.72),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    return VoiceCommandScope(
      screenId: VoiceScreenId.home,
      screenTitle: 'الشاشة الرئيسية',
      helpText:
          'أنت في الشاشة الرئيسية. يمكنك أن تقول: استكشاف المحيط أو الطريق، '
          'المساعد الذكي أو وصف، العائلة أو طوارئ، الإعدادات، '
          'تباين عالي، وضع ليلي، وضع نهاري، أو توقف لإيقاف الصوت فوراً.',
      child: ListenableBuilder(
        listenable: _familyService,
        builder: (context, _) {
          return Scaffold(
            backgroundColor: theme.scaffoldBackgroundColor,
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 1. الشريط العلوي بشعار "بصيرة" الرسمي وزر الإعدادات
                    BaseeraLogoHeader(
                      onSettingsTap: () async {
                        await _open(const SettingsScreen());
                        if (mounted) setState(() {});
                      },
                    ),
                    const SizedBox(height: 16),

                    if (_familyService.isLinkedFamilyHelper)
                      _buildLinkedHelperQuickAccess(
                        context,
                        theme,
                        scheme,
                        extras,
                      ),

                    // 2. البطاقة الأولى (الأكبر - الأهم للكفيف): استكشاف المحيط
                    Expanded(
                      flex: 4,
                      child: BigActionButton(
                        expand: true,
                        icon: Icons.visibility_rounded,
                        label: 'استكشاف المحيط',
                        subtitle: 'تعرّف فوري على الطريق والعوائق بدون إنترنت',
                        hint: 'يفتح الكاميرا وينطق ما أمامك مباشرة',
                        background: scheme.primary,
                        foreground: scheme.onPrimary,
                        onPressed: () => _open(const LiveVisionScreen()),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 3. البطاقة الثانية: المساعد الذكي بلمسة تركواز بصيرة وعالي التباين
                    Expanded(
                      flex: 3,
                      child: BigActionButton(
                        expand: true,
                        icon: Icons.record_voice_over_rounded,
                        label: 'اسأل المساعد الذكي',
                        subtitle: 'وصف تفصيلي للمشهد أو قراءة النصوص',
                        hint: 'يلتقط صورة ويصفها أو يقرأ النص المكتوب',
                        background: scheme.surface,
                        foreground: scheme.onSurface,
                        borderColor: extras.isHighContrast
                            ? scheme.primary
                            : scheme.secondary,
                        iconBadgeColor: scheme.secondary,
                        iconColor: scheme.onSecondary,
                        onPressed: () => _open(const CloudAskScreen()),
                      ),
                    ),
                    const SizedBox(height: 14),

                    // 4. البطاقة الثالثة: مساعدة العائلة ببطاقة واضحة وحدود بارزة
                    Expanded(
                      flex: 3,
                      child: BigActionButton(
                        expand: true,
                        icon: Icons.family_restroom_rounded,
                        label: 'اطلب مساعدة العائلة',
                        subtitle: 'اتصال سريع أو إرسال موقعك لعائلتك',
                        hint: 'يفتح دائرة العائلة لطلب المساعدة',
                        background: scheme.surface,
                        foreground: scheme.onSurface,
                        borderColor: extras.isHighContrast
                            ? scheme.primary
                            : scheme.outline,
                        iconBadgeColor: extras.surfaceElevated,
                        iconColor: scheme.primary,
                        onPressed: () => _open(const FamilyCircleScreen()),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
