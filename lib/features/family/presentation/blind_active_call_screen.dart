import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../data/services/live_help_call_service.dart';

/// شاشة البث النشط للكفيف (مبسطة جداً: حالة الاتصال + زر إنهاء المساعدة).
class BlindActiveCallScreen extends StatefulWidget {
  const BlindActiveCallScreen({
    super.key,
    required this.request,
  });

  final HelpRequestModel request;

  @override
  State<BlindActiveCallScreen> createState() => _BlindActiveCallScreenState();
}

class _BlindActiveCallScreenState extends State<BlindActiveCallScreen> {
  final FamilyHelpService _service = FamilyHelpService.instance;

  StreamSubscription<CallConnectionState>? _connSub;
  CallConnectionState _connState = CallConnectionState.connecting;
  bool _ending = false;

  @override
  void initState() {
    super.initState();
    final callService = _service.callService;
    _connState = callService.currentState;
    _connSub = callService.connectionStateStream.listen((state) {
      if (!mounted) return;
      setState(() => _connState = state);
      if (state == CallConnectionState.disconnected && !_ending) {
        Navigator.of(context).pop();
      }
    });
  }

  Future<void> _endHelp() async {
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

  String _statusLabel(CallConnectionState state) {
    switch (state) {
      case CallConnectionState.waitingApproval:
        return 'بانتظار موافقة الخصوصية…';
      case CallConnectionState.connecting:
        return 'جارٍ الاتصال بالمتطوع…';
      case CallConnectionState.connected:
        return 'البث المباشر نشط — الكاميرا الخلفية تعمل الآن';
      case CallConnectionState.reconnecting:
        return 'جارٍ إعادة الاتصال…';
      case CallConnectionState.disconnected:
        return 'تم إنهاء المكالمة';
      case CallConnectionState.failed:
        return 'تعذر الاتصال بالبث المباشر';
      case CallConnectionState.idle:
        return 'جاهز للاتصال';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final helperName =
        (widget.request.acceptedByName?.trim().isNotEmpty ?? false)
            ? widget.request.acceptedByName!.trim()
            : 'فرد العائلة';
    final statusText = _statusLabel(_connState);

    return Scaffold(
      appBar: AppBar(
        title: const Text('المساعدة المباشرة'),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppConstants.screenPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              Semantics(
                liveRegion: true,
                label: 'حالة الاتصال مع $helperName: $statusText',
                child: InfoCard(
                  borderColor: _connState == CallConnectionState.connected
                      ? AppColors.success
                      : AppColors.yellow,
                  child: Column(
                    children: [
                      Icon(
                        _connState == CallConnectionState.connected
                            ? Icons.videocam
                            : Icons.wifi_tethering,
                        size: 64,
                        color: _connState == CallConnectionState.connected
                            ? AppColors.success
                            : AppColors.yellow,
                      ),
                      const SizedBox(height: AppConstants.spacing),
                      Text(
                        'مع: $helperName',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        statusText,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyLarge,
                      ),
                    ],
                  ),
                ),
              ),
              const Spacer(),
              BigActionButton(
                icon: Icons.call_end,
                label: 'إنهاء المساعدة',
                hint: 'ينهي المكالمة ويغلق الكاميرا والميكروفون',
                background: AppColors.danger,
                foreground: AppColors.onAccent,
                haptic: HapticKind.warning,
                speakOnPress: '',
                onPressed: _ending ? null : _endHelp,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
