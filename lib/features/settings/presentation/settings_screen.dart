import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/app_settings.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';

/// شاشة الإعدادات في "بصيرة": مرتبة وهادئة ومخصصة لاحتياجات المستخدم الكفيف.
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
      _tts.speak(
        'الإعدادات. يمكنك ضبط سرعة النطق أو تخصيص رسالة طلب العون.',
      );
    });
  }

  Future<void> _changeRate(double delta) async {
    final next = (_settings.speechRate + delta)
        .clamp(AppConstants.minSpeechRate, AppConstants.maxSpeechRate)
        .toDouble();
    await _settings.setSpeechRate(next);
    await _tts.applySpeechRate(next);
    _tts.haptic(HapticKind.tap);
    _tts.speak('سرعة النطق ${_rateLabel(next)}');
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
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) {
        return Scaffold(
          backgroundColor: AppColors.background,
          appBar: AppBar(
            backgroundColor: AppColors.background,
            elevation: 0,
            centerTitle: true,
            title: const Text(
              'الإعدادات',
              style: TextStyle(
                color: AppColors.navy,
                fontSize: 22,
                fontWeight: FontWeight.w800,
              ),
            ),
            leading: Semantics(
              button: true,
              label: 'رجوع إلى الشاشة الرئيسية',
              excludeSemantics: true,
              child: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded,
                    color: AppColors.navy),
                iconSize: 24,
                onPressed: () {
                  _tts.haptic(HapticKind.tap);
                  Navigator.of(context).pop();
                },
              ),
            ),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
              children: [
                // 1. قسم سرعة النطق (مدمج في بطاقة واحدة نظيفة)
                const _SectionTitle(
                  icon: Icons.record_voice_over_rounded,
                  title: 'سرعة النطق الصوتي',
                ),
                const SizedBox(height: 10),
                InfoCard(
                  child: Column(
                    children: [
                      Semantics(
                        label:
                            'سرعة النطق الحالية ${_rateLabel(_settings.speechRate)}',
                        excludeSemantics: true,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                          decoration: BoxDecoration(
                            color: AppColors.tealSoft,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            _rateLabel(_settings.speechRate),
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: AppColors.navy,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          Expanded(
                            child: _CompactRateButton(
                              icon: Icons.remove_rounded,
                              label: 'أبطأ',
                              background: AppColors.surfaceHigh,
                              foreground: AppColors.navy,
                              onTap: () => _changeRate(-0.1),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _CompactRateButton(
                              icon: Icons.add_rounded,
                              label: 'أسرع',
                              background: AppColors.navy,
                              foreground: AppColors.white,
                              onTap: () => _changeRate(0.1),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      SizedBox(
                        width: double.infinity,
                        height: 54,
                        child: OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.teal,
                            side: const BorderSide(
                                color: AppColors.teal, width: 1.5),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () {
                            _tts.haptic(HapticKind.tap);
                            _tts.speak(
                                'مرحباً، هذا اختبار لسرعة الصوت في بصيرة');
                          },
                          icon: const Icon(Icons.volume_up_rounded, size: 24),
                          label: const Text(
                            'تجربة الصوت',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // 2. قسم رسالة طلب العون للعائلة
                const _SectionTitle(
                  icon: Icons.family_restroom_rounded,
                  title: 'رسالة طلب العون',
                ),
                const SizedBox(height: 10),
                InfoCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Semantics(
                        label:
                            'رسالة طلب العون الحالية: ${_settings.helpMessage}',
                        excludeSemantics: true,
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.surfaceHigh,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Text(
                            _settings.helpMessage,
                            style: const TextStyle(
                              fontSize: 16,
                              height: 1.45,
                              color: AppColors.navy,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 14),
                      SizedBox(
                        height: 56,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: AppColors.teal,
                            foregroundColor: AppColors.white,
                            elevation: 0,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () {
                            _tts.haptic(HapticKind.tap);
                            _editHelpMessageDialog();
                          },
                          icon: const Icon(Icons.edit_rounded, size: 22),
                          label: const Text(
                            'تعديل رسالة العون',
                            style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // 3. خيارات العرض التجريبي (مطوية بهدوء حتى لا تزعج المستخدم)
                Container(
                  decoration: BoxDecoration(
                    color: AppColors.white,
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: AppColors.border, width: 1.5),
                  ),
                  child: Theme(
                    data: Theme.of(context)
                        .copyWith(dividerColor: Colors.transparent),
                    child: ExpansionTile(
                      tilePadding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 4),
                      iconColor: AppColors.navy,
                      collapsedIconColor: AppColors.textSecondary,
                      title: const Text(
                        'خيارات العرض التجريبي',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                          color: AppColors.navy,
                        ),
                      ),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            activeColor: AppColors.teal,
                            title: const Text(
                              'وضع المحاكاة التجريبي',
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                                color: AppColors.navy,
                              ),
                            ),
                            subtitle: const Text(
                              'يعرض نتائج تجريبية عند عدم توفر الكاميرا أو النموذج.',
                              style: TextStyle(
                                fontSize: 13.5,
                                color: AppColors.textSecondary,
                              ),
                            ),
                            value: _settings.mockMode,
                            onChanged: (v) {
                              _settings.setMockMode(v);
                              _tts.haptic(HapticKind.tap);
                              _tts.speak(v
                                  ? 'تم تفعيل وضع المحاكاة'
                                  : 'تم إيقاف وضع المحاكاة');
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      header: true,
      child: Row(
        children: [
          Icon(icon, color: AppColors.teal, size: 22),
          const SizedBox(width: 8),
          Text(
            title,
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: AppColors.navy,
            ),
          ),
        ],
      ),
    );
  }
}

class _CompactRateButton extends StatelessWidget {
  const _CompactRateButton({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            height: 60,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: background == AppColors.surfaceHigh
                    ? AppColors.border
                    : background,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: foreground, size: 24),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    color: foreground,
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
    return AlertDialog(
      backgroundColor: AppColors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      title: const Text(
        'تخصيص رسالة العون',
        style: TextStyle(color: AppColors.navy, fontWeight: FontWeight.w800),
      ),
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
              style: const TextStyle(fontSize: 16, color: AppColors.navy),
              decoration: InputDecoration(
                labelText: 'نص رسالة طلب المساعدة',
                hintText: AppSettings.defaultHelpMessage,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Text(
                _errorText!,
                style: const TextStyle(color: AppColors.danger, fontSize: 14),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _resetDefault,
                icon: const Icon(Icons.restore_rounded,
                    size: 20, color: AppColors.teal),
                label: const Text(
                  'استعادة النص الافتراضي',
                  style: TextStyle(color: AppColors.teal),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          child: const Text('إلغاء',
              style: TextStyle(color: AppColors.textSecondary)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.navy,
            foregroundColor: AppColors.white,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
          onPressed: _submit,
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}
