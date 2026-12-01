import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../data/services/live_help_call_service.dart';
import 'widgets/family_ui_components.dart';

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

  Color _statusColor(BuildContext context, CallConnectionState state) {
    final scheme = Theme.of(context).colorScheme;
    switch (state) {
      case CallConnectionState.connected:
        return AppColors.success;
      case CallConnectionState.failed:
        return scheme.error;
      default:
        return scheme.primary;
    }
  }

  IconData _statusIcon(CallConnectionState state) {
    switch (state) {
      case CallConnectionState.connected:
        return Icons.videocam_rounded;
      case CallConnectionState.failed:
        return Icons.error_outline_rounded;
      default:
        return Icons.wifi_tethering_rounded;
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
    final statusColor = _statusColor(context, _connState);

    return Scaffold(
      appBar: AppBar(
        title: const Text('المساعدة المباشرة'),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return SingleChildScrollView(
              padding: const EdgeInsets.all(FamilyDesign.pagePadding),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: constraints.maxHeight -
                      (FamilyDesign.pagePadding * 2),
                ),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Spacer(),
                      Semantics(
                        liveRegion: true,
                        label: 'حالة الاتصال مع $helperName: $statusText',
                        child: FamilyCard(
                          borderColor: statusColor.withValues(alpha: 0.45),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 28,
                          ),
                          child: Column(
                            children: [
                              Icon(
                                _statusIcon(_connState),
                                size: 56,
                                color: statusColor,
                              ),
                              const SizedBox(height: 16),
                              Text(
                                'مع: $helperName',
                                textAlign: TextAlign.center,
                                style: theme.textTheme.titleLarge,
                              ),
                              const SizedBox(height: 10),
                              FamilyStatusBadge(
                                label: _connState ==
                                        CallConnectionState.connected
                                    ? 'متصل الآن'
                                    : _connState == CallConnectionState.failed
                                        ? 'فشل الاتصال'
                                        : 'جارٍ الاتصال',
                                color: statusColor,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                statusText,
                                textAlign: TextAlign.center,
                                style: theme.textTheme.bodyMedium,
                              ),
                            ],
                          ),
                        ),
                      ),
                      const Spacer(),
                      const SizedBox(height: FamilyDesign.sectionGap),
                      FamilyActionButton(
                        icon: Icons.call_end_rounded,
                        label: 'إنهاء المساعدة',
                        hint: 'ينهي المكالمة ويغلق الكاميرا والميكروفون',
                        tone: FamilyButtonTone.danger,
                        minHeight: 68,
                        isLoading: _ending,
                        haptic: HapticKind.warning,
                        speakOnPress: '',
                        onPressed: _ending ? null : _endHelp,
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
