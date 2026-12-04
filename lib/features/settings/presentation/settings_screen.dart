import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/app_settings.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../core/widgets/voice_command_scope.dart';
import '../../../core/widgets/voice_guide_sheet.dart';
import '../../../services/voice_command_router.dart';
import '../../../theme/app_theme.dart';

/// شاشة الإعدادات في "بصيرة": المظهر، التباين العالي، سرعة النطق، رسالة العون، وعن التطبيق.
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
      if (!mounted) return;
      _tts.speak(
        'الإعدادات. يمكنك اختيار مظهر التطبيق، تفعيل وضع التباين العالي، '
        'ضبط سرعة النطق، أو تخصيص رسالة طلب العون.',
      );
    });
  }

  Future<void> _selectTheme(AppThemePreference mode, String spokenLabel) async {
    await _settings.setThemePreference(mode);
    _tts.haptic(HapticKind.tap);
    _tts.speak(spokenLabel);
  }

  Future<void> _toggleHighContrast(bool enabled) async {
    await _settings.setHighContrast(enabled);
    _tts.haptic(HapticKind.tap);
    _tts.speak(
      enabled
          ? 'تم تفعيل وضع التباين العالي لضعاف البصر'
          : 'تم إيقاف وضع التباين العالي',
    );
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
    return VoiceCommandScope(
      screenId: VoiceScreenId.settings,
      screenTitle: 'الإعدادات',
      guideItems: const <VoiceGuideItem>[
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
      ],
      helpText:
          'أنت في شاشة الإعدادات. يمكنك قول: تباين عالي، وضع ليلي، وضع نهاري، '
          'استكشاف المحيط، المساعد الذكي، العائلة، رجوع، أو توقف لإيقاف الصوت فوراً.',
      child: ListenableBuilder(
      listenable: _settings,
      builder: (context, _) {
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final extras = BasiraThemeExtras.of(context);

        return Scaffold(
          backgroundColor: theme.scaffoldBackgroundColor,
          appBar: AppBar(
            title: const Text('الإعدادات'),
            leading: Semantics(
              button: true,
              label: 'رجوع إلى الشاشة الرئيسية',
              excludeSemantics: true,
              child: IconButton(
                icon: const Icon(Icons.arrow_back),
                iconSize: 26,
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
                // 1. قسم المظهر وإمكانية الوصول
                const _SectionTitle(
                  icon: Icons.contrast_rounded,
                  title: 'المظهر وإمكانية الوصول',
                ),
                const SizedBox(height: 10),
                InfoCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _ThemeOptionButton(
                              icon: Icons.dark_mode_rounded,
                              label: 'الوضع الداكن',
                              selected: _settings.isDarkTheme,
                              onTap: () => _selectTheme(
                                AppThemePreference.dark,
                                'تم اختيار الوضع الداكن الهادئ',
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _ThemeOptionButton(
                              icon: Icons.light_mode_rounded,
                              label: 'الوضع الفاتح',
                              selected: _settings.isLightTheme,
                              onTap: () => _selectTheme(
                                AppThemePreference.light,
                                'تم اختيار الوضع الفاتح',
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Divider(color: scheme.outline),
                      MergeSemantics(
                        child: SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          secondary: ExcludeSemantics(
                            child: Icon(
                              Icons.visibility_rounded,
                              color: scheme.primary,
                              size: 26,
                            ),
                          ),
                          title: Text(
                            'وضع التباين العالي',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          subtitle: Text(
                            'خلفية سوداء داكنة مع نص أبيض وأزرار صفراء بحدود واضحة لضعاف البصر.',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 14,
                            ),
                          ),
                          value: _settings.isHighContrast,
                          onChanged: _toggleHighContrast,
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // 2. قسم سرعة النطق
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
                            color: extras.surfaceElevated,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: scheme.outline,
                              width: extras.interactiveBorderWidth,
                            ),
                          ),
                          child: Text(
                            _rateLabel(_settings.speechRate),
                            textAlign: TextAlign.center,
                            style: theme.textTheme.headlineMedium?.copyWith(
                              fontSize: 26,
                              fontWeight: FontWeight.w800,
                              color: scheme.onSurface,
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
                              background: extras.surfaceElevated,
                              foreground: scheme.onSurface,
                              borderColor: extras.isHighContrast
                                  ? scheme.primary
                                  : scheme.outline,
                              onTap: () => _changeRate(-0.1),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: _CompactRateButton(
                              icon: Icons.add_rounded,
                              label: 'أسرع',
                              background: scheme.primary,
                              foreground: scheme.onPrimary,
                              borderColor: extras.isHighContrast
                                  ? scheme.onSurface
                                  : scheme.primary,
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
                          onPressed: () {
                            _tts.haptic(HapticKind.tap);
                            _tts.speak(
                                'مرحباً، هذا اختبار لسرعة الصوت في بصيرة');
                          },
                          icon: Icon(
                            Icons.volume_up_rounded,
                            size: 24,
                            color: theme.brightness == Brightness.light
                                ? scheme.secondary
                                : scheme.primary,
                          ),
                          label: const Text('تجربة الصوت'),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // 3. قسم رسالة طلب العون للعائلة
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
                            color: extras.surfaceElevated,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: scheme.outline,
                              width: extras.interactiveBorderWidth,
                            ),
                          ),
                          child: Text(
                            _settings.helpMessage,
                            style: theme.textTheme.bodyLarge?.copyWith(
                              fontSize: 16.5,
                              height: 1.45,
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
                            backgroundColor: extras.isHighContrast
                                ? scheme.primary
                                : scheme.secondary,
                            foregroundColor: extras.isHighContrast
                                ? scheme.onPrimary
                                : scheme.onSecondary,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () {
                            _tts.haptic(HapticKind.tap);
                            _editHelpMessageDialog();
                          },
                          icon: const Icon(Icons.edit_rounded, size: 22),
                          label: const Text('تعديل رسالة العون'),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),

                // 4. دليل الأوامر الصوتية (عرض مكتوب وقراءة صوتية لجميع الأوامر)
                Semantics(
                  button: true,
                  label: 'دليل الأوامر الصوتية',
                  hint:
                      'يعرض ويقرأ جميع الأوامر الصوتية المتاحة للتنقل والتحكم في بصيرة',
                  excludeSemantics: true,
                  onTap: () => VoiceGuideSheet.show(context),
                  child: Material(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(AppConstants.radius),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppConstants.radius),
                      onTap: () => VoiceGuideSheet.show(context),
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          borderRadius:
                              BorderRadius.circular(AppConstants.radius),
                          border: Border.all(
                            color: extras.isHighContrast
                                ? scheme.primary
                                : scheme.secondary,
                            width: extras.interactiveBorderWidth,
                          ),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 52,
                              height: 52,
                              decoration: BoxDecoration(
                                color: extras.surfaceElevated,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: extras.isHighContrast
                                      ? scheme.primary
                                      : scheme.outline,
                                ),
                              ),
                              child: Icon(
                                Icons.record_voice_over_rounded,
                                color: theme.brightness == Brightness.light
                                    ? scheme.secondary
                                    : scheme.primary,
                                size: 28,
                              ),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'دليل الأوامر الصوتية',
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    'استعرض الأوامر المكتوبة أو استمع إليها بالصوت',
                                    style:
                                        theme.textTheme.bodyMedium?.copyWith(
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.arrow_forward_ios_rounded,
                              color: theme.brightness == Brightness.light
                                  ? scheme.secondary
                                  : scheme.primary,
                              size: 20,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                const SizedBox(height: 16),

                // 5. عن تطبيق بصيرة (يعرض الشعار الرسمي وحوار التعريف)
                Semantics(
                  button: true,
                  label: 'عن تطبيق ${AppConstants.appName}',
                  hint: 'يعرض معلومات وهوية تطبيق بصيرة',
                  excludeSemantics: true,
                  child: Material(
                    color: scheme.surface,
                    borderRadius: BorderRadius.circular(AppConstants.radius),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(AppConstants.radius),
                      onTap: () {
                        _tts.haptic(HapticKind.tap);
                        showBasiraAboutDialog(context);
                      },
                      child: Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          borderRadius:
                              BorderRadius.circular(AppConstants.radius),
                          border: Border.all(
                            color: extras.isHighContrast
                                ? scheme.primary
                                : scheme.outline,
                            width: extras.interactiveBorderWidth,
                          ),
                        ),
                        child: Row(
                          children: [
                            const BasiraLogoMark(size: 52),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'عن تطبيق ${AppConstants.appName}',
                                    style:
                                        theme.textTheme.titleMedium?.copyWith(
                                      fontSize: 18,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    AppConstants.appTagline,
                                    style:
                                        theme.textTheme.bodyMedium?.copyWith(
                                      fontSize: 14,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              Icons.info_outline_rounded,
                              color: theme.brightness == Brightness.light
                                  ? scheme.secondary
                                  : scheme.primary,
                              size: 26,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
      ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.icon, required this.title});

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;

    return Semantics(
      header: true,
      child: Row(
        children: [
          Icon(
            icon,
            color: isLight ? scheme.secondary : scheme.primary,
            size: 22,
          ),
          const SizedBox(width: 8),
          Text(
            title,
            style: theme.textTheme.titleMedium?.copyWith(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }
}

class _ThemeOptionButton extends StatelessWidget {
  const _ThemeOptionButton({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    final bg = selected ? scheme.primary : extras.surfaceElevated;
    final fg = selected ? scheme.onPrimary : scheme.onSurface;
    final border = selected
        ? (extras.isHighContrast ? scheme.onSurface : scheme.primary)
        : (extras.isHighContrast ? scheme.primary : scheme.outline);

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: Container(
            constraints: const BoxConstraints(minHeight: 58),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: border,
                width: extras.isHighContrast ? 2 : 1.5,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: fg, size: 22),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelLarge?.copyWith(
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                      color: fg,
                    ),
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

class _CompactRateButton extends StatelessWidget {
  const _CompactRateButton({
    required this.icon,
    required this.label,
    required this.background,
    required this.foreground,
    required this.borderColor,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final Color background;
  final Color foreground;
  final Color borderColor;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final extras = BasiraThemeExtras.of(context);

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
                color: borderColor,
                width: extras.interactiveBorderWidth,
              ),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(icon, color: foreground, size: 24),
                const SizedBox(width: 6),
                Text(
                  label,
                  style: theme.textTheme.labelLarge?.copyWith(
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
      const msg = 'يرجى كتابة نص لرسالة العون.';
      setState(() => _errorText = msg);
      TtsHapticService.instance.feedback(msg, kind: HapticKind.warning);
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
    final extras = BasiraThemeExtras.of(context);

    return AlertDialog(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppConstants.radius),
        side: BorderSide(
          color: scheme.outline,
          width: extras.interactiveBorderWidth,
        ),
      ),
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
              style: theme.textTheme.bodyLarge?.copyWith(fontSize: 16.5),
              decoration: InputDecoration(
                labelText: 'نص رسالة طلب المساعدة',
                hintText: AppSettings.defaultHelpMessage,
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 8),
              Semantics(
                liveRegion: true,
                child: Text(
                  _errorText!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.error,
                    fontSize: 14.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 8),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                onPressed: _resetDefault,
                icon: Icon(
                  Icons.restore_rounded,
                  size: 20,
                  color: theme.brightness == Brightness.light
                      ? scheme.secondary
                      : scheme.primary,
                ),
                label: Text(
                  'استعادة النص الافتراضي',
                  style: TextStyle(color: scheme.primary),
                ),
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          child: Text('إلغاء', style: TextStyle(color: extras.subtleText)),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(88, 48),
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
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
