import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../services/offline_voice_command_service.dart';
import '../theme/app_colors.dart';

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
  });

  /// الشاشة (عادة Scaffold).
  final Widget child;

  /// الأوامر التي تدعمها هذه الشاشة ودوال تنفيذها.
  final Map<VoiceCommand, VoiceAction> handlers;

  /// نص يُنطق عند قول "ماذا أقول" داخل هذه الشاشة.
  final String helpText;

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
    return ColoredBox(
      color: AppColors.background,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        // ضغط مطوّل في أي مكان فارغ يفعّل الاستماع.
        onLongPress: () => _service.activate(),
        child: Column(
          children: [
            Expanded(
              // الزر يتولى هامش الأمان السفلي، فنزيله من الشاشة المحتواة لتفادي تكراره.
              child: MediaQuery.removePadding(
                context: context,
                removeBottom: true,
                child: widget.child,
              ),
            ),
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
            subtitle = 'اضغط هنا أو اضغط مطولاً في أي مكان فارغ';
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

        final base = active ? AppColors.sky : AppColors.yellow;
        final radius = BorderRadius.circular(28);

        return Semantics(
          button: true,
          label: listening
              ? 'الميكروفون يستمع الآن. اضغط لإنهاء الاستماع'
              : 'زر الأوامر الصوتية',
          hint: 'اضغط ثم قل أمراً مثل: افتح العائلة، أو: ماذا أقول',
          excludeSemantics: true,
          onTap: () => service.activate(),
          child: Material(
            color: Colors.transparent,
            elevation: 0,
            child: Ink(
              decoration: BoxDecoration(
                borderRadius: radius,
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color.lerp(base, Colors.white, 0.08) ?? base,
                    Color.lerp(base, Colors.black, 0.12) ?? base,
                  ],
                ),
                boxShadow: [
                  BoxShadow(
                    color: base.withAlpha(70),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: InkWell(
                borderRadius: radius,
                onTap: () => service.activate(),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minHeight: 88),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 12),
                    child: Row(
                      children: [
                        Icon(icon, size: 40, color: AppColors.onAccent),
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
                                style: const TextStyle(
                                  fontSize: AppConstants.fontBodyLarge + 2,
                                  fontWeight: FontWeight.w800,
                                  color: AppColors.onAccent,
                                ),
                              ),
                              if (subtitle != null)
                                Text(
                                  subtitle,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.onAccent,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        _VoiceWaves(active: listening),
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
  const _VoiceWaves({required this.active});

  final bool active;

  @override
  State<_VoiceWaves> createState() => _VoiceWavesState();
}

class _VoiceWavesState extends State<_VoiceWaves>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void initState() {
    super.initState();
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
                      color: AppColors.onAccent,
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
