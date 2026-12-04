import 'dart:async';

import 'package:flutter/material.dart';

import '../../services/voice_command_router.dart';
import '../../theme/app_theme.dart';
import '../constants/app_constants.dart';
import '../services/offline_voice_command_service.dart';
import '../services/tts_haptic_service.dart';

/// نافذة الدليل الصوتي السياقي (Contextual Voice Guide).
///
/// تتكيف ديناميكياً مع السمة النشطة (داكن / فاتح / تباين عالٍ) وتعرض:
/// 1) أوامر الشاشة النشطة حالياً
/// 2) أمر الإيقاف الفوري
/// 3) أوامر التنقل العام
/// 4) أوامر المظهر وإمكانية الوصول
class VoiceGuideSheet extends StatelessWidget {
  const VoiceGuideSheet({super.key, this.router});

  final VoiceCommandRouter? router;

  static Future<void> show(
    BuildContext context, {
    VoiceCommandRouter? router,
  }) async {
    final activeRouter = router ?? VoiceCommandRouter.instance;
    final guide = activeRouter.getContextualGuide();
    TtsHapticService.instance.haptic(HapticKind.tap);
    unawaited(
      TtsHapticService.instance.speak(
        'دليل الأوامر الصوتية في ${guide.screenTitle}. '
        'اضغط استمع للدليل لسماع جميع الأوامر، أو اختر أي أمر لتنفيذه مباشرة.',
      ),
    );

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => VoiceGuideSheet(router: activeRouter),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeRouter = router ?? VoiceCommandRouter.instance;

    return ListenableBuilder(
      listenable: activeRouter,
      builder: (context, _) {
        final guide = activeRouter.getContextualGuide();
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final extras = BasiraThemeExtras.of(context);
        final maxHeight = MediaQuery.sizeOf(context).height * 0.84;

        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: maxHeight),
          child: Container(
            decoration: BoxDecoration(
              color: theme.scaffoldBackgroundColor,
              borderRadius: const BorderRadius.vertical(
                top: Radius.circular(24),
              ),
              border: Border(
                top: BorderSide(
                  color:
                      extras.isHighContrast ? scheme.primary : scheme.outline,
                  width: extras.interactiveBorderWidth,
                ),
              ),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // مقبض السحب العلوي
                Center(
                  child: Container(
                    margin: const EdgeInsets.only(top: 10, bottom: 6),
                    width: 44,
                    height: 5,
                    decoration: BoxDecoration(
                      color: extras.isHighContrast
                          ? scheme.primary
                          : scheme.outline,
                      borderRadius: BorderRadius.circular(999),
                    ),
                  ),
                ),

                // الرأس: العنوان + شارة الشاشة الحالية + زر الإغلاق
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
                  child: Row(
                    children: [
                      Container(
                        width: 46,
                        height: 46,
                        decoration: BoxDecoration(
                          color: extras.surfaceElevated,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: extras.isHighContrast
                                ? scheme.primary
                                : scheme.outline,
                            width: extras.interactiveBorderWidth,
                          ),
                        ),
                        child: Icon(
                          Icons.record_voice_over_rounded,
                          color: scheme.primary,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'دليل الأوامر الصوتية',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.titleLarge?.copyWith(
                                fontSize: 20,
                                fontWeight: FontWeight.w800,
                                color: scheme.onSurface,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'الشاشة الحالية: ${guide.screenTitle}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w700,
                                color: extras.isHighContrast
                                    ? scheme.primary
                                    : extras.subtleText,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: 'إغلاق دليل الأوامر الصوتية',
                        excludeSemantics: true,
                        child: IconButton(
                          tooltip: 'إغلاق',
                          icon: const Icon(Icons.close_rounded, size: 26),
                          onPressed: () {
                            TtsHapticService.instance.haptic(HapticKind.tap);
                            Navigator.of(context).pop();
                          },
                        ),
                      ),
                    ],
                  ),
                ),

                // شريط الإجراءات السريعة: استمع للدليل + تحدث بأمر الآن
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                  child: Row(
                    children: [
                      Expanded(
                        child: Semantics(
                          button: true,
                          label: 'استمع للدليل الصوتي للشاشة الحالية',
                          excludeSemantics: true,
                          child: ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              minimumSize: const Size(0, 52),
                              backgroundColor: scheme.primary,
                              foregroundColor: scheme.onPrimary,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: () {
                              unawaited(activeRouter.speakContextualGuide());
                            },
                            icon: const Icon(Icons.volume_up_rounded, size: 22),
                            label: const Text('استمع للدليل'),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Semantics(
                          button: true,
                          label: 'تحدث بأمر صوتي الآن',
                          excludeSemantics: true,
                          child: OutlinedButton.icon(
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 52),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14),
                              ),
                            ),
                            onPressed: () {
                              Navigator.of(context).pop();
                              unawaited(
                                OfflineVoiceCommandService.instance.activate(),
                              );
                            },
                            icon: const Icon(Icons.mic_rounded, size: 22),
                            label: const Text('تحدث بأمر'),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),

                Divider(height: 1, color: scheme.outline),

                // قائمة الأوامر المنظمة حسب السياق
                Flexible(
                  child: ListView(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                    shrinkWrap: true,
                    children: [
                      if (guide.contextualItems.isNotEmpty) ...[
                        _GuideSection(
                          title: 'أوامر هذه الشاشة (${guide.screenTitle})',
                          icon: Icons.auto_awesome_rounded,
                          items: guide.contextualItems,
                          highlighted: true,
                          onSelectItem: (item) =>
                              _triggerItem(context, activeRouter, item),
                        ),
                        const SizedBox(height: 16),
                      ],
                      _GuideSection(
                        title: 'إيقاف النطق الفوري (أولوية قصوى)',
                        icon: Icons.stop_circle_outlined,
                        items: guide.interruptItems,
                        onSelectItem: (item) =>
                            _triggerItem(context, activeRouter, item),
                      ),
                      const SizedBox(height: 16),
                      _GuideSection(
                        title: 'التنقل العام بين الشاشات',
                        icon: Icons.explore_outlined,
                        items: guide.navigationItems,
                        onSelectItem: (item) =>
                            _triggerItem(context, activeRouter, item),
                      ),
                      const SizedBox(height: 16),
                      _GuideSection(
                        title: 'المظهر وإمكانية الوصول',
                        icon: Icons.contrast_rounded,
                        items: guide.accessibilityItems,
                        onSelectItem: (item) =>
                            _triggerItem(context, activeRouter, item),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _triggerItem(
    BuildContext context,
    VoiceCommandRouter activeRouter,
    VoiceGuideItem item,
  ) {
    Navigator.of(context).pop();
    unawaited(
      activeRouter.executeIntent(
        item.intent,
        rawInput: item.phrase,
      ),
    );
  }
}

class _GuideSection extends StatelessWidget {
  const _GuideSection({
    required this.title,
    required this.icon,
    required this.items,
    required this.onSelectItem,
    this.highlighted = false,
  });

  final String title;
  final IconData icon;
  final List<VoiceGuideItem> items;
  final ValueChanged<VoiceGuideItem> onSelectItem;
  final bool highlighted;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final isLight = theme.brightness == Brightness.light;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          header: true,
          child: Row(
            children: [
              Icon(
                icon,
                size: 20,
                color: highlighted
                    ? scheme.primary
                    : (isLight ? scheme.secondary : scheme.primary),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        for (final item in items) ...[
          _CommandGuideTile(
            item: item,
            highlighted: highlighted,
            onTap: () => onSelectItem(item),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

class _CommandGuideTile extends StatelessWidget {
  const _CommandGuideTile({
    required this.item,
    required this.highlighted,
    required this.onTap,
  });

  final VoiceGuideItem item;
  final bool highlighted;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final radius = BorderRadius.circular(AppConstants.radius - 4);

    final borderColor = highlighted
        ? (extras.isHighContrast ? scheme.primary : scheme.secondary)
        : (extras.isHighContrast ? scheme.primary : scheme.outline);

    final aliasLine = item.aliases.isEmpty
        ? null
        : 'بدائل: ${item.aliases.join(' · ')}';

    return Semantics(
      button: true,
      label: 'أمر ${item.phrase}. ${item.description}',
      hint: 'اضغط لتنفيذ هذا الأمر الآن',
      excludeSemantics: true,
      onTap: onTap,
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: borderColor,
            width: highlighted ? extras.interactiveBorderWidth : 1.25,
          ),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 58),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          '«${item.phrase}»',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: highlighted
                                ? scheme.primary
                                : scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.description,
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 14.5,
                            color: extras.subtleText,
                          ),
                        ),
                        if (aliasLine != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            aliasLine,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: extras.subtleText,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Icon(
                    Icons.play_arrow_rounded,
                    size: 24,
                    color: scheme.primary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
