import 'package:flutter/material.dart';

import '../../../core/services/offline_voice_command_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../core/widgets/voice_command_scope.dart';
import '../../cloud_ai/presentation/cloud_ask_screen.dart';
import '../../family/presentation/family_circle_screen.dart';
import '../../settings/presentation/settings_screen.dart';
import '../../vision/presentation/live_vision_screen.dart';

/// الشاشة الرئيسية لتطبيق "بصيرة": تصميم نفسي هادئ وعالي الوضوح للمكفوفين.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      TtsHapticService.instance.speak(
        'مرحباً بك في بصيرة، مساعدك البصري الذكي. '
        'اختر من الشاشة: استكشاف المحيط، أو المساعد الذكي، أو مساعدة العائلة. '
        'أو اضغط زر الميكروفون في الأسفل، أو اضغط مطولاً في أي مكان لتتحدث بأمرك.',
      );
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      TtsHapticService.instance.speak(
        'مرحباً بك في بصيرة، مساعدك البصري الذكي. '
        'الزر الأول: استكشاف المحيط. الزر الثاني: اسأل المساعد الذكي. '
        'الزر الثالث: اطلب مساعدة العائلة.',
      );
    });
  }

  Future<void> _open(Widget screen) async {
    await Navigator.of(context)
        .push(MaterialPageRoute<void>(builder: (_) => screen));
    if (!mounted) return;
    TtsHapticService.instance.speak('الشاشة الرئيسية في بصيرة');
  }

  Map<VoiceCommand, VoiceAction> get _voiceHandlers =>
      <VoiceCommand, VoiceAction>{
        VoiceCommand.exploreSurroundings: () {
          TtsHapticService.instance.speak('جاري فتح استكشاف المحيط');
          _open(const LiveVisionScreen());
        },
        VoiceCommand.openFamily: () {
          _open(const FamilyCircleScreen(
            announceOnOpen:
                'تم فتح صفحة مساعدة العائلة، قل: أرسل طلب مساعدة، أو: اتصال',
          ));
        },
        VoiceCommand.readText: () {
          _open(
              const CloudAskScreen(initialAction: CloudInitialAction.readText));
        },
        VoiceCommand.describeScene: () {
          _open(const CloudAskScreen(
              initialAction: CloudInitialAction.describeScene));
        },
        VoiceCommand.goBack: () {
          TtsHapticService.instance.speak('أنت في الشاشة الرئيسية بالفعل.');
        },
      };

  @override
  Widget build(BuildContext context) {
    return VoiceCommandScope(
      handlers: _voiceHandlers,
      helpText:
          'يمكنك أن تقول: استكشاف المحيط، أو: افتح العائلة، أو: اقرأ النص، أو: وصف المشهد، أو: ماذا أقول.',
      child: Scaffold(
        backgroundColor: AppColors.background,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. الشريط العلوي بشعار "بصيرة" وزر الإعدادات في الزاوية
                BaseeraLogoHeader(
                  onSettingsTap: () async {
                    await _open(const SettingsScreen());
                    if (mounted) setState(() {});
                  },
                ),
                const SizedBox(height: 18),

                // 2. البطاقة الأولى (الأكبر - الأهم للكفيف): استكشاف المحيط
                Expanded(
                  flex: 4,
                  child: BigActionButton(
                    expand: true,
                    icon: Icons.visibility_rounded,
                    label: 'استكشاف المحيط',
                    subtitle: 'تعرّف فوري على الطريق والعوائق بدون إنترنت',
                    hint: 'يفتح الكاميرا وينطق ما أمامك مباشرة',
                    background: AppColors.navy,
                    foreground: AppColors.white,
                    onPressed: () => _open(const LiveVisionScreen()),
                  ),
                ),
                const SizedBox(height: 14),

                // 3. البطاقة الثانية: المساعد الذكي باللون التركوازي الهادئ
                Expanded(
                  flex: 3,
                  child: BigActionButton(
                    expand: true,
                    icon: Icons.record_voice_over_rounded,
                    label: 'اسأل المساعد الذكي',
                    subtitle: 'وصف تفصيلي للمشهد أو قراءة النصوص',
                    hint: 'يلتقط صورة ويصفها أو يقرأ النص المكتوب',
                    background: AppColors.teal,
                    foreground: AppColors.white,
                    onPressed: () => _open(const CloudAskScreen()),
                  ),
                ),
                const SizedBox(height: 14),

                // 4. البطاقة الثالثة: مساعدة العائلة بخلفية بيضاء نقية وإطار واضح
                Expanded(
                  flex: 3,
                  child: BigActionButton(
                    expand: true,
                    icon: Icons.family_restroom_rounded,
                    label: 'اطلب مساعدة العائلة',
                    subtitle: 'اتصال سريع أو إرسال موقعك لعائلتك',
                    hint: 'يفتح دائرة العائلة لطلب المساعدة',
                    background: AppColors.white,
                    foreground: AppColors.navy,
                    borderColor: AppColors.navy,
                    onPressed: () => _open(const FamilyCircleScreen()),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
