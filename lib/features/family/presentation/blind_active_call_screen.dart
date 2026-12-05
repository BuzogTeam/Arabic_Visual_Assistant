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

/// شاشة البث النشط للكفيف (مبسطة جداً: حالة الاتصال + زر إعادة المحاولة عند الفشل + زر إنهاء المساعدة).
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
  StreamSubscription<bool>? _cameraSub;
  CallConnectionState _connState = CallConnectionState.connecting;
  bool _isFrontCamera = false;
  bool _switchingCamera = false;
  bool _ending = false;
  bool _retrying = false;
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
    _isFrontCamera = callService.isFrontCamera;
    if (_connState == CallConnectionState.disconnected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _safePop());
    } else if (_connState != CallConnectionState.connected &&
        _connState != CallConnectionState.failed) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _ending) return;
        TtsHapticService.instance.speak(
          'جارٍ الاتصال بالمساعدة المباشرة. يمكنك الضغط على زر اسأل المساعد الذكي الآن في أي وقت.',
        );
      });
    }
    _cameraSub = callService.isFrontCameraStream.listen((isFront) {
      if (!mounted || _ending) return;
      if (_isFrontCamera != isFront) {
        setState(() => _isFrontCamera = isFront);
      }
    });
    _connSub = callService.connectionStateStream.listen((state) {
      if (!mounted || _ending) return;
      setState(() {
        _connState = state;
        if (state != CallConnectionState.failed) {
          _retrying = false;
        }
      });
      if (state == CallConnectionState.disconnected &&
          !_ending &&
          !_switchingToAi) {
        _safePop();
      }
    });
  }

  Future<void> _switchCamera() async {
    if (_ending || _switchingCamera || _popped) return;
    setState(() => _switchingCamera = true);
    try {
      final switched = await _service.callService.switchCamera();
      if (!mounted) return;
      if (switched) {
        setState(() {
          _isFrontCamera = _service.callService.isFrontCamera;
        });
      }
    } finally {
      if (mounted) {
        setState(() => _switchingCamera = false);
      }
    }
  }

  void _retryCall() {
    if (_ending || _retrying) return;
    setState(() {
      _retrying = true;
      _connState = CallConnectionState.connecting;
    });
    unawaited(_service.retryBlindLiveCall(widget.request));
    if (mounted) {
      setState(() => _retrying = false);
    }
  }

  void _switchToAiNow() {
    if (_ending || _switchingToAi || _popped) return;
    _ending = true;
    _switchingToAi = true;
    _connSub?.cancel();
    _connSub = null;
    _cameraSub?.cancel();
    _cameraSub = null;
    unawaited(TtsHapticService.instance.stop());
    unawaited(TtsHapticService.instance.haptic(HapticKind.tap));
    _service.endLiveCallInBackground(
      requestId: widget.request.requestId,
      status: HelpRequestStatus.cancelled,
      notifyFamilyCancelled: true,
    );
    unawaited(
      TtsHapticService.instance.speak(
        'تم إنهاء الاتصال المعلق والانتقال إلى المساعد الذكي.',
      ),
    );
    _popped = true;
    if (mounted) {
      unawaited(
        Navigator.of(context).pushReplacement(
          MaterialPageRoute<void>(
            builder: (_) => const CloudAskScreen(),
          ),
        ),
      );
    }
  }

  void _endHelp() {
    if (_ending || _popped) return;
    _ending = true;
    _connSub?.cancel();
    _connSub = null;
    _cameraSub?.cancel();
    _cameraSub = null;
    final endStatus = _connState == CallConnectionState.connected
        ? HelpRequestStatus.ended
        : HelpRequestStatus.cancelled;
    final notifyCancelled = _connState != CallConnectionState.connected;

    final helperName =
        (widget.request.acceptedByName?.trim().isNotEmpty ?? false)
            ? widget.request.acceptedByName!.trim()
            : 'فرد العائلة';

    // إيقاف أي نطق أو تنبيه صوتي نشط وإغلاق الشاشة فوراً دون انتظار Agora أو Firestore.
    unawaited(TtsHapticService.instance.stop());
    _safePop();

    // تحرير Agora وتحديث حالة الطلب في Firestore بالخلفية بشكل معزول عن حالة الواجهة.
    _service.endLiveCallInBackground(
      requestId: widget.request.requestId,
      status: endStatus,
      notifyFamilyCancelled: notifyCancelled,
      peerName: helperName,
    );
  }

  @override
  void dispose() {
    _connSub?.cancel();
    _connSub = null;
    _cameraSub?.cancel();
    _cameraSub = null;
    // تحرير موارد الكاميرا والصوت بالخلفية عند مغادرة شاشة المكالمة إذا لم تكن قد أُنهيت بعد.
    if (!_ending) {
      _ending = true;
      _service.endLiveCallInBackground(
        requestId: widget.request.requestId,
        status: _connState == CallConnectionState.connected
            ? HelpRequestStatus.ended
            : HelpRequestStatus.cancelled,
        peerName: widget.request.acceptedByName,
      );
    }
    super.dispose();
  }

  String _statusLabel(CallConnectionState state) {
    switch (state) {
      case CallConnectionState.waitingApproval:
        return 'بانتظار موافقة الخصوصية…';
      case CallConnectionState.connecting:
        return _service.callService.usingCloudProxy
            ? 'جارٍ تأمين الاتصال الصوتي والمرئي…'
            : 'جارٍ الاتصال بالمتطوع…';
      case CallConnectionState.connected:
        return _isFrontCamera
            ? 'البث المباشر نشط — الكاميرا الأمامية تعمل الآن'
            : 'البث المباشر نشط — الكاميرا الخلفية تعمل الآن';
      case CallConnectionState.reconnecting:
        return _service.callService.usingCloudProxy
            ? 'جارٍ تأمين الاتصال الصوتي والمرئي…'
            : 'جارٍ إعادة الاتصال…';
      case CallConnectionState.disconnected:
        return 'تم إنهاء المكالمة';
      case CallConnectionState.failed:
        return _service.callService.lastErrorMessage ??
            LiveHelpCallService.genericCallFailureMessage;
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
    final isFailed = _connState == CallConnectionState.failed;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _endHelp();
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
                                      : isFailed
                                          ? 'تعذّر الاتصال'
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
                        if (isFailed) ...[
                          FamilyActionButton(
                            icon: Icons.refresh_rounded,
                            label: 'إعادة المحاولة',
                            hint: 'يعيد محاولة بدء المكالمة المرئية مع $helperName',
                            tone: FamilyButtonTone.primary,
                            minHeight: 72,
                            isLoading: _retrying,
                            speakOnPress: 'جارٍ إعادة محاولة الاتصال',
                            onPressed: (_ending || _retrying) ? null : _retryCall,
                          ),
                          const SizedBox(height: FamilyDesign.itemGap),
                        ],
                        if (_connState == CallConnectionState.connected) ...[
                          FamilyActionButton(
                            icon: Icons.cameraswitch_rounded,
                            label: 'تبديل الكاميرا',
                            subtitle: _isFrontCamera
                                ? 'الكاميرا الحالية: الأمامية · اضغط للتبديل للخلفية'
                                : 'الكاميرا الحالية: الخلفية · اضغط للتبديل للأمامية',
                            hint: _isFrontCamera
                                ? 'يبدّل الكاميرا من الأمامية إلى الخلفية'
                                : 'يبدّل الكاميرا من الخلفية إلى الأمامية',
                            tone: FamilyButtonTone.secondary,
                            minHeight: 72,
                            isLoading: _switchingCamera,
                            speakOnPress: '',
                            onPressed:
                                (_ending || _switchingCamera) ? null : _switchCamera,
                          ),
                          const SizedBox(height: FamilyDesign.itemGap),
                        ],
                        if (_connState != CallConnectionState.connected) ...[
                          FamilyActionButton(
                            icon: Icons.auto_awesome_rounded,
                            label: 'اسأل المساعد الذكي الآن',
                            subtitle:
                                'يلغي الاتصال المعلق ويفتح المساعد الذكي فوراً',
                            hint:
                                'يلغي الاتصال المعلق وينقلك فوراً إلى المساعد الذكي',
                            tone: isFailed
                                ? FamilyButtonTone.secondary
                                : FamilyButtonTone.primary,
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
