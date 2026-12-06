import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../services/voice_command_router.dart';
import '../../theme/app_theme.dart';
import '../constants/app_constants.dart';
import '../services/offline_voice_command_service.dart';
import 'accessible_widgets.dart';
import 'voice_guide_sheet.dart';

/// يلفّ شاشة كاملة (Scaffold) ويضيف لها:
///  - زر ميكروفون عائم ضخم أسفل الشاشة بجانبه زر الدليل الصوتي السياقي.
///  - تفعيل الأوامر بالضغط المطوّل على أي مكان فارغ.
///  - مؤشر موجة صوتية أثناء الاستماع.
///  - تسجيل أوامر الشاشة ودليلها السياقي في [VoiceCommandRouter] وإلغاؤها عند الإغلاق.
class VoiceCommandScope extends StatefulWidget {
  const VoiceCommandScope({
    super.key,
    required this.child,
    this.screenId = VoiceScreenId.other,
    this.screenTitle = AppConstants.appName,
    this.handlers = const <VoiceCommandIntent, VoiceCommandCallback>{},
    this.guideItems = const <VoiceGuideItem>[],
    this.helpText = '',
    this.onBeforeLeave,
    this.onInterrupt,
    this.showMicBar = true,
    this.showGuideButton = true,
  });

  /// الشاشة (عادة Scaffold).
  final Widget child;

  /// معرف الشاشة النشطة لتفعيل التوجيه العالمي السليم والدليل السياقي.
  final VoiceScreenId screenId;

  /// الاسم المقروء للشاشة الحالية داخل الدليل الصوتي السياقي.
  final String screenTitle;

  /// الأوامر السياقية التي تدعمها هذه الشاشة ودوال تنفيذها.
  final Map<VoiceCommandIntent, VoiceCommandCallback> handlers;

  /// قائمة الأوامر السياقية المعروضة في الدليل الصوتي لهذه الشاشة.
  final List<VoiceGuideItem> guideItems;

  /// نص مخصص يُنطق عند قول "دليل الأوامر" أو "تعليمات" أو "ماذا أقول" داخل هذه الشاشة.
  final String helpText;

  /// دالة تنظيف اختيارية تُستدعى قبل مغادرة الشاشة عبر أمر تنقل صوتي.
  final VoiceCommandCallback? onBeforeLeave;

  /// دالة اختيارية تُستدعى عند أمر الإيقاف الفوري (بجانب `tts.stop()`).
  final VoiceCommandCallback? onInterrupt;

  /// إظهار شريط الميكروفون والدليل الصوتي أسفل الشاشة.
  final bool showMicBar;

  /// إظهار زر الدليل الصوتي السياقي بجانب زر الميكروفون.
  final bool showGuideButton;

  @override
  State<VoiceCommandScope> createState() => _VoiceCommandScopeState();
}

class _VoiceCommandScopeState extends State<VoiceCommandScope>
    with WidgetsBindingObserver {
  final OfflineVoiceCommandService _service =
      OfflineVoiceCommandService.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service.registerScreen(
      owner: this,
      screenId: widget.screenId,
      screenTitle: widget.screenTitle,
      handlers: widget.handlers,
      guideItems: widget.guideItems,
      spokenGuide: widget.helpText,
      onBeforeLeave: widget.onBeforeLeave,
      onInterrupt: widget.onInterrupt,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_service.refreshMicrophonePermissionOnResume());
    }
  }

  @override
  void didUpdateWidget(covariant VoiceCommandScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _service.updateScreen(
      owner: this,
      screenId: widget.screenId,
      screenTitle: widget.screenTitle,
      handlers: widget.handlers,
      guideItems: widget.guideItems,
      spokenGuide: widget.helpText,
      onBeforeLeave: widget.onBeforeLeave,
      onInterrupt: widget.onInterrupt,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _service.unregisterScreen(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ColoredBox(
      color: theme.scaffoldBackgroundColor,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // ضغط مطوّل في أي مكان فارغ يفعّل الاستماع.
        onLongPress: () => _service.activate(),
        child: Column(
          children: [
            Expanded(
              // الشريط السفلي يتولى هامش الأمان السفلي عند عرضه، فنزيله من الشاشة المحتواة لتفادي تكراره.
              child: widget.showMicBar
                  ? MediaQuery.removePadding(
                      context: context,
                      removeBottom: true,
                      child: widget.child,
                    )
                  : widget.child,
            ),
            if (widget.showMicBar)
              SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppConstants.screenPadding,
                    6,
                    AppConstants.screenPadding,
                    12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ListenableBuilder(
                        listenable: _service,
                        builder: (context, _) {
                          if (!_service.microphonePermissionDenied) {
                            return widget.showGuideButton
                                ? _VoiceGuideHintBanner(
                                    service: _service,
                                    onTap: () => VoiceGuideSheet.show(context),
                                  )
                                : const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: PermissionWarningBanner(
                              icon: Icons.mic_off_rounded,
                              title: 'إذن الميكروفون غير مفعّل',
                              subtitle: OfflineVoiceCommandService
                                  .micPermissionDeniedMessage,
                              actionLabel: 'تفعيل إذن الميكروفون',
                              actionHint:
                                  _service.microphonePermissionPermanentlyDenied
                                      ? 'يفتح إعدادات التطبيق لتفعيل إذن الميكروفون'
                                      : 'يطلب منح إذن الميكروفون لاستخدام الأوامر الصوتية',
                              onAction: _service
                                  .requestMicrophonePermissionOrOpenSettings,
                            ),
                          );
                        },
                      ),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(child: _MicButton(service: _service)),
                          if (widget.showGuideButton) ...[
                            const SizedBox(width: 10),
                            _VoiceGuideButton(
                              screenTitle: widget.screenTitle,
                              onTap: () => VoiceGuideSheet.show(context),
                              onLongPress: () => unawaited(
                                VoiceCommandRouter.instance
                                    .speakContextualGuide(),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// تلميح بصري مدمج وعالي التباين فوق شريط الميكروفون لاكتشاف الدليل الصوتي والمكتوب.
///
/// مُستبعَد من TalkBack (`ExcludeSemantics`) لتفادي التكرار مع زر الميكروفون وزر الدليل المجاور،
/// ويختفي تلقائياً أثناء الاستماع أو على الشاشات شديدة الصغر لتفادي الازدحام أو الفيضان.
class _VoiceGuideHintBanner extends StatelessWidget {
  const _VoiceGuideHintBanner({
    required this.service,
    required this.onTap,
  });

  final OfflineVoiceCommandService service;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final screenHeight = MediaQuery.sizeOf(context).height;
    if (screenHeight < 580) return const SizedBox.shrink();

    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        if (service.state != VoiceUiState.idle) {
          return const SizedBox.shrink();
        }
        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final extras = BasiraThemeExtras.of(context);
        final isLight = theme.brightness == Brightness.light;
        final iconColor = extras.isHighContrast
            ? scheme.primary
            : (isLight ? scheme.secondary : scheme.primary);
        final highlightColor = isLight ? scheme.onSurface : scheme.primary;
        final baseTextColor = isLight ? scheme.onSurface : extras.subtleText;

        return ExcludeSemantics(
          child: Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: MediaQuery.withClampedTextScaling(
              minScaleFactor: 1.0,
              maxScaleFactor: 1.3,
              child: Material(
                color: scheme.surface,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color:
                        extras.isHighContrast ? scheme.primary : scheme.outline,
                    width: extras.isHighContrast ? 2.0 : 1.0,
                  ),
                ),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: onTap,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.record_voice_over_outlined,
                          size: 15,
                          color: iconColor,
                        ),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text.rich(
                            TextSpan(
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                                color: baseTextColor,
                                height: 1.2,
                              ),
                              children: [
                                const TextSpan(text: 'قل '),
                                TextSpan(
                                  text: '«دليل الأوامر»',
                                  style: TextStyle(
                                    color: highlightColor,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                                const TextSpan(
                                  text: ' لسماعها • الدليل في الإعدادات',
                                ),
                              ],
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _VoiceGuideButton extends StatelessWidget {
  const _VoiceGuideButton({
    required this.screenTitle,
    required this.onTap,
    required this.onLongPress,
  });

  final String screenTitle;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final radius = BorderRadius.circular(24);
    final iconColor = extras.isHighContrast
        ? scheme.primary
        : (theme.brightness == Brightness.light
            ? scheme.secondary
            : scheme.primary);

    return Semantics(
      button: true,
      label: 'دليل الأوامر الصوتية في $screenTitle',
      hint: 'اضغط لعرض الأوامر المتاحة، أو اضغط مطولاً لسماع الدليل الصوتي فوراً',
      excludeSemantics: true,
      onTap: onTap,
      onLongPress: onLongPress,
      child: Material(
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(
            color: extras.isHighContrast ? scheme.primary : scheme.outline,
            width: extras.interactiveBorderWidth,
          ),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onTap,
          onLongPress: onLongPress,
          child: SizedBox(
            width: 72,
            height: 84,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.help_outline_rounded, size: 28, color: iconColor),
                const SizedBox(height: 4),
                Text(
                  'الدليل',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w800,
                    color: scheme.onSurface,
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

class _MicButton extends StatelessWidget {
  const _MicButton({required this.service});

  final OfflineVoiceCommandService service;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) {
        final state = service.state;
        final listening = state == VoiceUiState.listening;
        final active = state != VoiceUiState.idle;

        final String title;
        final String? subtitle;
        final IconData icon;
        switch (state) {
          case VoiceUiState.idle:
            title = service.microphonePermissionDenied
                ? 'إذن الميكروفون غير مفعّل'
                : 'تحدّث بالأوامر الصوتية';
            subtitle = service.statusHint ??
                'اضغط هنا أو اضغط مطولاً في أي مكان فارغ';
            icon = service.microphonePermissionDenied
                ? Icons.mic_off_rounded
                : Icons.mic;
            break;
          case VoiceUiState.prompting:
            title = 'تفضل، أنا أستمع إليك';
            subtitle = null;
            icon = Icons.volume_up;
            break;
          case VoiceUiState.listening:
            title = 'أستمع إليك…';
            subtitle = service.heardText.isEmpty ? null : service.heardText;
            icon = Icons.graphic_eq;
            break;
          case VoiceUiState.processing:
            title = 'لحظة…';
            subtitle = service.heardText.isEmpty ? null : service.heardText;
            icon = Icons.hourglass_top;
            break;
        }

        final theme = Theme.of(context);
        final scheme = theme.colorScheme;
        final extras = BasiraThemeExtras.of(context);

        final bg = active
            ? (extras.isHighContrast ? scheme.primary : scheme.secondary)
            : scheme.primary;
        final fg = active
            ? (extras.isHighContrast ? scheme.onPrimary : scheme.onSecondary)
            : scheme.onPrimary;
        final radius = BorderRadius.circular(28);

        return Semantics(
          button: true,
          liveRegion: active,
          label: listening
              ? 'الميكروفون يستمع الآن للأوامر الصوتية. اضغط لإيقاف الاستماع'
              : state == VoiceUiState.prompting
                  ? 'جارٍ تنبيهك لبدء التحدث بالأمر الصوتي'
                  : state == VoiceUiState.processing
                      ? 'جارٍ تنفيذ الأمر الصوتي'
                      : 'زر التحكم الصوتي الشامل، تحدّث بالأوامر الصوتية',
          hint:
              'اضغط ثم قل أمراً مثل: استكشاف المحيط، المساعد الذكي، العائلة، الإعدادات، توقف، أو دليل الأوامر',
          excludeSemantics: true,
          onTap: () => service.activate(),
          child: Material(
            color: Colors.transparent,
            elevation: 0,
            child: Ink(
              decoration: BoxDecoration(
                borderRadius: radius,
                color: extras.isHighContrast ? bg : null,
                gradient: extras.isHighContrast
                    ? null
                    : LinearGradient(
                        begin: AlignmentDirectional.centerStart,
                        end: AlignmentDirectional.centerEnd,
                        colors: active
                            ? [scheme.secondary, scheme.primary]
                            : [
                                bg,
                                Color.lerp(bg, scheme.secondary, 0.25) ?? bg,
                              ],
                      ),
                border: extras.isHighContrast
                    ? Border.all(color: scheme.onSurface, width: 2)
                    : null,
                boxShadow: extras.isHighContrast
                    ? null
                    : [
                        BoxShadow(
                          color: bg.withValues(alpha: 0.28),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
              ),
              child: InkWell(
                borderRadius: radius,
                onTap: () => service.activate(),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 84),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 12),
                    child: Row(
                      children: [
                        Icon(icon, size: 36, color: fg),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontSize: AppConstants.fontBodyLarge,
                                  fontWeight: FontWeight.w800,
                                  color: fg,
                                ),
                              ),
                              if (subtitle != null)
                                Text(
                                  subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w600,
                                    color: fg.withValues(alpha: 0.92),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        _VoiceWaves(active: listening, color: fg),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// موجة صوتية متحركة (أعمدة) تظهر أثناء الاستماع فقط.
class _VoiceWaves extends StatefulWidget {
  const _VoiceWaves({required this.active, required this.color});

  final bool active;
  final Color color;

  @override
  State<_VoiceWaves> createState() => _VoiceWavesState();
}

class _VoiceWavesState extends State<_VoiceWaves>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.active) _controller.repeat();
  }

  @override
  void didUpdateWidget(covariant _VoiceWaves oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active && !_controller.isAnimating) {
      _controller.repeat();
    } else if (!widget.active && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active) return const SizedBox(width: 4);
    return ExcludeSemantics(
      child: SizedBox(
        width: 50,
        height: 44,
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, _) {
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                for (var i = 0; i < 5; i++)
                  Container(
                    width: 6,
                    height: 10 +
                        30 *
                            (0.5 +
                                0.5 *
                                    math.sin(
                                      _controller.value * 2 * math.pi +
                                          i * 0.9,
                                    )),
                    decoration: BoxDecoration(
                      color: widget.color,
                      borderRadius: BorderRadius.circular(3),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}
