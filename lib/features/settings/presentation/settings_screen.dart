import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/app_settings.dart';
import '../../../core/services/edge_vision_service.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../screens/test_cloud_ai_screen.dart';
import '../../../services/cloud_assistant_service.dart';

/// الإعدادات: سرعة النطق، وضع المحاكاة للتحكيم، وحالة ربط النموذج والمفاتيح.
class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  final AppSettings _settings = AppSettings.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tts.speak('الإعدادات. يمكنك ضبط سرعة النطق وتفعيل وضع المحاكاة ومعرفة حالة الربط.');
    });
  }

  Future<void> _changeRate(double delta) async {
    final next = (_settings.speechRate + delta)
        .clamp(AppConstants.minSpeechRate, AppConstants.maxSpeechRate)
        .toDouble();
    await _settings.setSpeechRate(next);
    await _tts.applySpeechRate(next);
    _tts.haptic(HapticKind.tap);
    _tts.speak('هذه سرعة النطق الحالية ${_rateLabel(next)}');
  }

  String _rateLabel(double rate) {
    final percent = (rate / AppConstants.defaultSpeechRate * 100).round();
    return '$percent بالمئة';
  }

  Future<void> _editHelpMessageDialog() async {
    final updated = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (_) => _EditHelpMessageDialog(
        initialMessage: _settings.helpMessage,
      ),
    );
    if (!mounted || updated == null) return;
    await _settings.setHelpMessage(updated);
    if (!mounted) return;
    _tts.feedback('تم حفظ رسالة طلب العون بنجاح.', kind: HapticKind.success);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final vision = EdgeVisionService.instance;
    final cloud = CloudAssistantService.instance;
    final family = FamilyHelpService.instance;

    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('الإعدادات'),
            leading: Semantics(
              button: true,
              label: 'رجوع إلى الشاشة الرئيسية',
              excludeSemantics: true,
              child: IconButton(
                icon: const Icon(Icons.arrow_forward),
                iconSize: 32,
                onPressed: () {
                  _tts.haptic(HapticKind.tap);
                  Navigator.of(context).pop();
                },
              ),
            ),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(AppConstants.screenPadding),
              children: [
                // ---------------- سرعة النطق ----------------
                Semantics(
                  header: true,
                  child: Text('سرعة النطق', style: theme.textTheme.titleLarge),
                ),
                const SizedBox(height: 8),
                InfoCard(
                  child: Semantics(
                    label: 'سرعة النطق الحالية ${_rateLabel(_settings.speechRate)}',
                    excludeSemantics: true,
                    child: Text(
                      _rateLabel(_settings.speechRate),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: AppConstants.fontTitleLarge,
                        fontWeight: FontWeight.w800,
                        color: AppColors.yellow,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppConstants.spacing),
                BigActionButton(
                  icon: Icons.fast_forward,
                  label: 'أسرع',
                  background: AppColors.yellow,
                  speakOnPress: '',
                  onPressed: () => _changeRate(0.1),
                ),
                const SizedBox(height: AppConstants.spacing),
                BigActionButton(
                  icon: Icons.slow_motion_video,
                  label: 'أبطأ',
                  background: AppColors.sky,
                  speakOnPress: '',
                  onPressed: () => _changeRate(-0.1),
                ),
                const SizedBox(height: AppConstants.spacing),
                BigActionButton(
                  icon: Icons.volume_up,
                  label: 'جرّب النطق',
                  background: AppColors.surfaceHigh,
                  foreground: AppColors.yellow,
                  borderColor: AppColors.yellow,
                  speakOnPress: '',
                  onPressed: () => _tts.speak('شخص أمامك، وكرسي على يمينك'),
                ),
                const SizedBox(height: 24),

                // ---------------- رسالة طلب العون ----------------
                Semantics(
                  header: true,
                  child: Text('رسالة طلب العون', style: theme.textTheme.titleLarge),
                ),
                const SizedBox(height: 8),
                InfoCard(
                  borderColor: AppColors.yellow,
                  child: Semantics(
                    label: 'رسالة طلب العون الحالية: ${_settings.helpMessage}',
                    excludeSemantics: true,
                    child: Text(
                      _settings.helpMessage,
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                ),
                const SizedBox(height: AppConstants.spacing),
                BigActionButton(
                  icon: Icons.edit_note,
                  label: 'تخصيص رسالة العون',
                  subtitle: 'تُرسل في إشعار العائلة والرسالة النصية',
                  hint: 'يفتح نافذة لتعديل نص رسالة طلب المساعدة',
                  background: AppColors.surfaceHigh,
                  foreground: AppColors.yellow,
                  borderColor: AppColors.yellow,
                  speakOnPress: '',
                  onPressed: _editHelpMessageDialog,
                ),
                const SizedBox(height: 24),

                // ---------------- وضع المحاكاة ----------------
                Semantics(
                  header: true,
                  child: Text('وضع المحاكاة للتحكيم', style: theme.textTheme.titleLarge),
                ),
                const SizedBox(height: 8),
                InfoCard(
                  child: MergeSemantics(
                    child: SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        'تفعيل وضع المحاكاة',
                        style: theme.textTheme.titleMedium,
                      ),
                      subtitle: Text(
                        'يعرض نتائج تجريبية فوراً حتى بدون ملف النموذج.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      value: _settings.mockMode,
                      onChanged: (v) {
                        _settings.setMockMode(v);
                        _tts.haptic(HapticKind.tap);
                        _tts.speak(v ? 'تم تفعيل وضع المحاكاة' : 'تم إيقاف وضع المحاكاة');
                      },
                    ),
                  ),
                ),
                const SizedBox(height: 24),

                // ---------------- حالة الربط ----------------
                Semantics(
                  header: true,
                  child: Text('حالة الربط', style: theme.textTheme.titleLarge),
                ),
                const SizedBox(height: 8),
                _StatusRow(
                  title: 'ملف النموذج model.tflite',
                  ok: vision.modelAssetFound,
                  okText: 'موجود',
                  todoText: AppConstants.todoModelMissing,
                ),
                _StatusRow(
                  title: 'ملف الفئات labels.txt',
                  ok: vision.labelsAssetFound,
                  okText: 'موجود',
                  todoText: AppConstants.todoLabelsMissing,
                ),
                _StatusRow(
                  title: 'الاستدلال المحلي',
                  ok: vision.realInferenceReady,
                  okText: 'مفعّل',
                  todoText: AppConstants.todoRunnerMissing,
                ),
                _StatusRow(
                  title: 'المساعد السحابي (API)',
                  ok: cloud.isConfigured,
                  okText: 'مضبوط',
                  todoText: AppConstants.todoCloudMissing,
                ),
                _StatusRow(
                  title: 'خادم العائلة (Firebase/Supabase)',
                  ok: family.isBackendConfigured,
                  okText: 'مضبوط',
                  todoText: AppConstants.todoFamilyBackendMissing,
                ),
                const SizedBox(height: 8),
                InfoCard(
                  borderColor: AppColors.sky,
                  child: Text(
                    'دور الذكاء الاصطناعي: نموذج رؤية محلي يكشف العوائق بدون إنترنت، '
                    'ومساعد سحابي يصف المشهد ويقرأ النصوص، وكلاهما ينطق بالعربية.',
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
                const SizedBox(height: 24),
                Semantics(
                  header: true,
                  child: Text(
                    'أدوات الاختبار المتقدم',
                    style: theme.textTheme.titleLarge,
                  ),
                ),
                const SizedBox(height: 8),
                BigActionButton(
                  icon: Icons.science,
                  label: 'مختبر الذكاء السحابي المتقدم',
                  subtitle: 'كتابة سؤال نصي والتبديل بين Groq و Gemini',
                  hint: 'يفتح شاشة الاختبار التفصيلية للمساعد السحابي',
                  background: AppColors.surfaceHigh,
                  foreground: AppColors.sky,
                  borderColor: AppColors.sky,
                  onPressed: () {
                    Navigator.of(context).push(
                      MaterialPageRoute<void>(
                        builder: (_) => const TestCloudAiScreen(),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// صف حالة: الأيقونة + النص (لا نعتمد على اللون وحده).
class _StatusRow extends StatelessWidget {
  const _StatusRow({
    required this.title,
    required this.ok,
    required this.okText,
    required this.todoText,
  });

  final String title;
  final bool ok;
  final String okText;
  final String todoText;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final color = ok ? AppColors.success : AppColors.danger;
    final statusText = ok ? okText : 'غير جاهز';
    return Padding(
      padding: const EdgeInsets.only(bottom: AppConstants.spacing),
      child: Semantics(
        label: '$title: $statusText.${ok ? "" : " $todoText"}',
        excludeSemantics: true,
        child: InfoCard(
          borderColor: color,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(ok ? Icons.check_circle : Icons.error_outline,
                  color: color, size: 32),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('$title: $statusText', style: theme.textTheme.titleMedium),
                    if (!ok)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(todoText, style: theme.textTheme.bodyMedium),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// حوار تخصيص رسالة طلب العون بـ State مستقل يضمن تحرير TextEditingController
/// بأمان في dispose() بعد اكتمال إغلاق مسار الحوار.
class _EditHelpMessageDialog extends StatefulWidget {
  const _EditHelpMessageDialog({required this.initialMessage});

  final String initialMessage;

  @override
  State<_EditHelpMessageDialog> createState() => _EditHelpMessageDialogState();
}

class _EditHelpMessageDialogState extends State<_EditHelpMessageDialog> {
  late final TextEditingController _ctrl;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialMessage);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _ctrl.text.trim();
    if (text.isEmpty) {
      setState(() => _errorText = 'يرجى كتابة نص لرسالة العون.');
      return;
    }
    Navigator.of(context, rootNavigator: true).pop<String>(text);
  }

  void _resetDefault() {
    _ctrl.text = AppSettings.defaultHelpMessage;
    setState(() => _errorText = null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      backgroundColor: scheme.surface,
      title: const Text('تخصيص رسالة العون'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _ctrl,
              autofocus: true,
              maxLines: 3,
              minLines: 2,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              style: theme.textTheme.bodyLarge,
              decoration: const InputDecoration(
                labelText: 'نص رسالة طلب المساعدة',
                hintText: AppSettings.defaultHelpMessage,
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.error,
                ),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _resetDefault,
                icon: const Icon(Icons.restore, size: 20),
                label: const Text('استعادة النص الافتراضي'),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          child: const Text('إلغاء'),
        ),
        ElevatedButton(
          onPressed: _submit,
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}
