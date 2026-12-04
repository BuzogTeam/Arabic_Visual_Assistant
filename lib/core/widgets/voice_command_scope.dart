import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../services/offline_voice_command_service.dart';
import '../../theme/app_theme.dart';

/// يلفّ شاشة كاملة (Scaffold) ويضيف لها:
///  - زر ميكروفون عائم ضخم أسفل الشاشة.
///  - تفعيل الأوامر بالضغط المطوّل على أي مكان فارغ.
///  - مؤشر موجة صوتية أثناء الاستماع.
///  - تسجيل أوامر الشاشة في [OfflineVoiceCommandService] وإلغاؤها عند الإغلاق.
class VoiceCommandScope extends StatefulWidget {
  const VoiceCommandScope({
    super.key,
    required this.child,
    required this.handlers,
    required this.helpText,
    this.showMicBar = true,
  });

  /// الشاشة (عادة Scaffold).
  final Widget child;

  /// الأوامر التي تدعمها هذه الشاشة ودوال تنفيذها.
  final Map<VoiceCommand, VoiceAction> handlers;

  /// نص يُنطق عند قول "تعليمات" أو "الأوامر" أو "ماذا أقول" داخل هذه الشاشة.
  final String helpText;

  /// إظهار زر الميكروفون العائم أسفل الشاشة (يمكن إخفاؤه في شاشات تحتوي زراً صوتياً خاصاً بها).
  final bool showMicBar;

  @override
  State<VoiceCommandScope> createState() => _VoiceCommandScopeState();
}

class _VoiceCommandScopeState extends State<VoiceCommandScope> {
  final OfflineVoiceCommandService _service =
      OfflineVoiceCommandService.instance;

  @override
  void initState() {
    super.initState();
    _service.registerScope(this, widget.handlers, widget.helpText);
  }

  @override
  void didUpdateWidget(covariant VoiceCommandScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    _service.updateScope(this, widget.handlers, widget.helpText);
  }

  @override
  void dispose() {
    _service.unregisterScope(this);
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
              // الزر يتولى هامش الأمان السفلي عند عرضه، فنزيله من الشاشة المحتواة لتفادي تكراره.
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
                    8,
                    AppConstants.screenPadding,
                    12,
                  ),
                  child: _MicButton(service: _service),
                ),
              ),
          ],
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
            title = 'تحدّث بالأوامر الصوتية';
            subtitle = service.statusHint ??
                'اضغط هنا أو اضغط مطولاً في أي مكان فارغ';
            icon = Icons.mic;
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
              'اضغط ثم قل أمراً مثل: كشف، مساعدة، وصف، اقرأ، توقف، رجوع، أو تعليمات',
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
                        horizontal: 20, vertical: 12),
                    child: Row(
                      children: [
                        Icon(icon, size: 38, color: fg),
                        const SizedBox(width: 14),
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
                                  fontSize: AppConstants.fontBodyLarge + 1,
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
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: fg.withValues(alpha: 0.92),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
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
    if (!widget.active) return const SizedBox(width: 8);
    return ExcludeSemantics(
      child: SizedBox(
        width: 56,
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
