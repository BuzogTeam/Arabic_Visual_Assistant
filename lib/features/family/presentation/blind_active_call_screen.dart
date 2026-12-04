import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../theme/app_theme.dart';
import '../../cloud_ai/presentation/cloud_ask_screen.dart';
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
  bool _switchingToAi = false;
  bool _popped = false;

  void _safePop() {
    if (_popped || !mounted) return;
    _popped = true;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  void initState() {
    super.initState();
    final callService = _service.callService;
    _connState = callService.currentState;
    if (_connState == CallConnectionState.disconnected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _safePop());
    } else if (_connState != CallConnectionState.connected) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        TtsHapticService.instance.speak(
          'جارٍ الاتصال بالمساعدة المباشرة. يمكنك الضغط على زر اسأل المساعد الذكي الآن في أي وقت.',
        );
      });
    }
    _connSub = callService.connectionStateStream.listen((state) {
      if (!mounted) return;
      setState(() => _connState = state);
      if (state == CallConnectionState.disconnected &&
          !_ending &&
          !_switchingToAi) {
        _safePop();
      }
    });
  }

  Future<void> _switchToAiNow() async {
    if (_ending || _switchingToAi) return;
    setState(() {
      _ending = true;
      _switchingToAi = true;
    });
    _connSub?.cancel();
    await _service.cancelCurrentRequest(requestId: widget.request.requestId);
    await _service.endLiveCall();
    if (!mounted) return;
    TtsHapticService.instance.haptic(HapticKind.tap);
    unawaited(
      TtsHapticService.instance.speak(
        'تم إنهاء الاتصال المعلق والانتقال إلى المساعد الذكي.',
      ),
    );
    _popped = true;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const CloudAskScreen(),
      ),
    );
  }

  Future<void> _endHelp() async {
    if (_ending) return;
    setState(() => _ending = true);
    await _service.cancelCurrentRequest(requestId: widget.request.requestId);
    await _service.endLiveCall();
    _safePop();
  }

  @override
  void dispose() {
    _connSub?.cancel();
    // تحرير موارد الكاميرا والصوت عند مغادرة شاشة المكالمة إذا لم تكن قد أُنهيت بعد.
    if (!_ending) {
      unawaited(_service.endLiveCall());
    }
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
        return _service.callService.usingTcpCloudProxy
            ? 'جارٍ تأمين الاتصال الصوتي والمرئي…'
            : 'جارٍ إعادة الاتصال…';
      case CallConnectionState.disconnected:
        return 'تم إنهاء المكالمة';
      case CallConnectionState.failed:
        return _service.callService.lastErrorMessage ??
            'تعذر الاتصال بالبث المباشر';
      case CallConnectionState.idle:
        return 'جاهز للاتصال';
    }
  }

  Color _statusColor(BuildContext context, CallConnectionState state) {
    final scheme = Theme.of(context).colorScheme;
    final extras = BasiraThemeExtras.of(context);
    switch (state) {
      case CallConnectionState.connected:
        return extras.success;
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_endHelp());
        }
      },
      child: Scaffold(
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
                  minHeight: math.max(
                    0.0,
                    constraints.maxHeight - (FamilyDesign.pagePadding * 2),
                  ),
                ),
                child: IntrinsicHeight(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Spacer(),
                      Semantics(
                        liveRegion: true,
                        label: 'حالة الاتصال مع $helperName: $statusText',
                        excludeSemantics: true,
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
                      if (_connState != CallConnectionState.connected) ...[
                        FamilyActionButton(
                          icon: Icons.auto_awesome_rounded,
                          label: 'اسأل المساعد الذكي الآن',
                          subtitle: 'يلغي الاتصال المعلق ويفتح المساعد الذكي فوراً',
                          hint:
                              'يلغي الاتصال المعلق وينقلك فوراً إلى المساعد الذكي',
                          tone: FamilyButtonTone.primary,
                          minHeight: 74,
                          isLoading: _switchingToAi,
                          speakOnPress: '',
                          onPressed: _ending ? null : _switchToAiNow,
                        ),
                        const SizedBox(height: FamilyDesign.itemGap),
                      ],
                      FamilyActionButton(
                        icon: Icons.call_end_rounded,
                        label: 'إنهاء المساعدة',
                        hint: 'ينهي المكالمة ويغلق الكاميرا والميكروفون',
                        tone: FamilyButtonTone.danger,
                        minHeight: 68,
                        isLoading: _ending && !_switchingToAi,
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
    ),
    );
  }
}
