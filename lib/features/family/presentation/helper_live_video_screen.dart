import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../data/services/live_help_call_service.dart';

/// شاشة تقديم المساعدة المباشرة لفرد العائلة (فيديو الكفيف بملء الشاشة + تحكم).
class HelperLiveVideoScreen extends StatefulWidget {
  const HelperLiveVideoScreen({
    super.key,
    required this.request,
    this.blindUserName = 'أحد أفراد العائلة',
  });

  final HelpRequestModel request;
  final String blindUserName;

  @override
  State<HelperLiveVideoScreen> createState() => _HelperLiveVideoScreenState();
}

class _HelperLiveVideoScreenState extends State<HelperLiveVideoScreen> {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  StreamSubscription<CallConnectionState>? _connSub;
  CallConnectionState _connState = CallConnectionState.connecting;
  bool _isMuted = false;
  bool _isTorchOn = false;
  bool _ending = false;

  @override
  void initState() {
    super.initState();
    final callService = _service.callService;
    _connState = callService.currentState;
    _isMuted = callService.isMuted;
    _isTorchOn = callService.isTorchOn;

    _connSub = callService.connectionStateStream.listen((state) {
      if (!mounted) return;
      setState(() => _connState = state);
      if (state == CallConnectionState.disconnected && !_ending) {
        Navigator.of(context).pop();
      }
    });
  }

  Future<void> _toggleMute() async {
    final next = !_isMuted;
    await _service.callService.toggleMute(next);
    if (!mounted) return;
    setState(() => _isMuted = next);
    _tts.haptic(HapticKind.tap);
  }

  Future<void> _toggleTorch() async {
    final next = !_isTorchOn;
    await _service.callService.setTorchEnabled(next);
    if (!mounted) return;
    setState(() => _isTorchOn = next);
    _tts.haptic(HapticKind.tap);
  }

  Future<void> _endCall() async {
    if (_ending) return;
    setState(() => _ending = true);
    await _service.endLiveCall();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _connSub?.cancel();
    // تحرير موارد الكاميرا والصوت عند مغادرة شاشة المكالمة.
    unawaited(_service.endLiveCall());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final callService = _service.callService;
    final engine = callService.engine;
    final remoteUid = callService.remoteUid;

    return Scaffold(
      backgroundColor: AppColors.background,
      body: Stack(
        fit: StackFit.expand,
        children: [
          // عرض فيديو كاميرا الكفيف بملء الشاشة
          if (engine != null && remoteUid != null)
            AgoraVideoView(
              controller: VideoViewController.remote(
                rtcEngine: engine,
                canvas: VideoCanvas(uid: remoteUid),
                connection: RtcConnection(
                  channelId: widget.request.agoraChannelId,
                ),
              ),
            )
          else
            Center(
              child: Padding(
                padding: const EdgeInsets.all(AppConstants.screenPadding),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: AppColors.yellow),
                    const SizedBox(height: AppConstants.spacing),
                    Text(
                      _connState == CallConnectionState.failed
                          ? 'تعذر الاتصال ببث الكاميرا.'
                          : 'جارٍ استقبال بث كاميرا ${widget.blindUserName}…',
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleLarge,
                    ),
                  ],
                ),
              ),
            ),

          // شريط علوي لحالة الاتصال
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Container(
                margin: const EdgeInsets.all(12),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                decoration: BoxDecoration(
                  color: AppColors.background.withValues(alpha: 0.78),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.border, width: 1.5),
                ),
                child: Text(
                  'مساعدة ${widget.blindUserName}',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
              ),
            ),
          ),

          // شريط تحكم سفلي بأزرار واضحة (ارتفاع ≥ 64px)
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: SafeArea(
              child: Container(
                padding: const EdgeInsets.all(12),
                color: AppColors.background.withValues(alpha: 0.85),
                child: Row(
                  children: [
                    Expanded(
                      child: _ControlButton(
                        icon: _isMuted ? Icons.mic_off : Icons.mic,
                        label: _isMuted ? 'تشغيل الصوت' : 'كتم الصوت',
                        hint: 'يكتم أو يشغّل الميكروفون',
                        background: _isMuted
                            ? AppColors.yellow
                            : AppColors.surfaceHigh,
                        foreground: _isMuted
                            ? AppColors.onAccent
                            : AppColors.textPrimary,
                        onPressed: _toggleMute,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ControlButton(
                        icon:
                            _isTorchOn ? Icons.flashlight_on : Icons.flashlight_off,
                        label: _isTorchOn ? 'إطفاء الفلاش' : 'تشغيل الفلاش',
                        hint: 'يتحكم في فلاش كاميرا الكفيف',
                        background: _isTorchOn
                            ? AppColors.sky
                            : AppColors.surfaceHigh,
                        foreground: _isTorchOn
                            ? AppColors.onAccent
                            : AppColors.textPrimary,
                        onPressed: _toggleTorch,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ControlButton(
                        icon: Icons.call_end,
                        label: 'إنهاء',
                        hint: 'ينهي المكالمة المرئية',
                        background: AppColors.danger,
                        foreground: AppColors.onAccent,
                        onPressed: _ending ? null : _endCall,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ControlButton extends StatelessWidget {
  const _ControlButton({
    required this.icon,
    required this.label,
    required this.hint,
    required this.background,
    required this.foreground,
    required this.onPressed,
  });

  final IconData icon;
  final String label;
  final String hint;
  final Color background;
  final Color foreground;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onPressed != null,
      label: label,
      hint: hint,
      excludeSemantics: true,
      onTap: onPressed,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(AppConstants.radius),
        child: InkWell(
          borderRadius: BorderRadius.circular(AppConstants.radius),
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 72),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: foreground, size: 28),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontSize: AppConstants.fontBody,
                      fontWeight: FontWeight.w800,
                    ),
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
