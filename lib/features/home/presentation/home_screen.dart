import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/edge_vision_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../cloud_ai/presentation/cloud_ask_screen.dart';
import '../../family/presentation/family_circle_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../vision/presentation/live_vision_screen.dart';

/// الشاشة الرئيسية للكفيف: 3 أزرار ضخمة فقط + زر الإعدادات.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    // ترحيب صوتي يشرح الأزرار الثلاثة.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      TtsHapticService.instance.speak(
        'مرحباً بك في شراع، مساعدك البصري الذكي. '
        'الزر الأول: استكشاف المحيط. الزر الثاني: اسأل المساعد الذكي. '
        'الزر الثالث: اطلب مساعدة العائلة.',
      );
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => screen));
    if (!mounted) return;
    // عند العودة نعلن للمستخدم أنه في الشاشة الرئيسية.
    TtsHapticService.instance.speak('الشاشة الرئيسية');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final mode = EdgeVisionService.instance.modeDescription;

    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppConstants.screenPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                header: true,
                label: 'شراع، مساعدك البصري الذكي',
                excludeSemantics: true,
                child: Column(
                  children: [
                    Text(
                      AppConstants.appName,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium?.copyWith(
                        color: AppColors.yellow,
                      ),
                    ),
                    Text(
                      AppConstants.appTagline,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 8),
              // دور الذكاء الاصطناعي ظاهر في الواجهة.
              Center(child: AiBadge(text: 'مدعوم بالذكاء الاصطناعي · $mode')),
              const SizedBox(height: AppConstants.spacing),
              Expanded(
                child: Column(
                  children: [
                    Expanded(
                      child: BigActionButton(
                        expand: true,
                        icon: Icons.visibility,
                        label: 'استكشاف المحيط',
                        subtitle: 'ذكاء اصطناعي محلي بدون إنترنت',
                        hint: 'يفتح الكاميرا وينطق العوائق من حولك',
                        background: AppColors.yellow,
                        foreground: AppColors.onAccent,
                        onPressed: () => _open(const LiveVisionScreen()),
                      ),
                    ),
                    const SizedBox(height: AppConstants.spacing),
                    Expanded(
                      child: BigActionButton(
                        expand: true,
                        icon: Icons.chat_bubble,
                        label: 'اسأل المساعد الذكي',
                        subtitle: 'وصف تفصيلي أو قراءة نص',
                        hint: 'يلتقط صورة ويجيبك صوتياً عن المشهد أو النص',
                        background: AppColors.sky,
                        foreground: AppColors.onAccent,
                        onPressed: () => _open(const CloudAskScreen()),
                      ),
                    ),
                    const SizedBox(height: AppConstants.spacing),
                    Expanded(
                      child: BigActionButton(
                        expand: true,
                        icon: Icons.family_restroom,
                        label: 'اطلب مساعدة العائلة',
                        subtitle: 'اتصال أو رسالة مع موقعك',
                        hint: 'يفتح دائرة العائلة لطلب مساعدة سريعة',
                        background: AppColors.surfaceHigh,
                        foreground: AppColors.yellow,
                        borderColor: AppColors.yellow,
                        onPressed: () => _open(const FamilyCircleScreen()),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppConstants.spacing),
              BigActionButton(
                icon: Icons.settings,
                label: 'الإعدادات',
                hint: 'سرعة النطق ووضع المحاكاة وحالة الربط',
                background: AppColors.surface,
                foreground: AppColors.textPrimary,
                borderColor: AppColors.border,
                onPressed: () async {
                  await _open(const SettingsScreen());
                  if (mounted) setState(() {}); // تحديث وصف الوضع بعد تغيير الإعدادات
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}
