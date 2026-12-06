import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../theme/app_theme.dart';
import '../data/services/incoming_call_bridge.dart';
import '../data/services/live_help_call_service.dart';
import 'widgets/family_ui_components.dart';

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

class _HelperLiveVideoScreenState extends State<HelperLiveVideoScreen>
    with WidgetsBindingObserver {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  StreamSubscription<CallConnectionState>? _connSub;
  CallConnectionState _connState = CallConnectionState.connecting;
  bool _isMuted = false;
  bool _isTorchOn = false;
  bool _ending = false;
  bool _retrying = false;
  bool _popped = false;

  VideoViewController? _remoteVideoController;
  RtcEngine? _controllerEngine;
  int? _controllerRemoteUid;

  void _safePop() {
    if (_popped || !mounted) return;
    _popped = true;
    if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  VideoViewController _getOrCreateVideoController(
    RtcEngine engine,
    int remoteUid,
  ) {
    if (_remoteVideoController != null &&
        identical(_controllerEngine, engine) &&
        _controllerRemoteUid == remoteUid) {
      return _remoteVideoController!;
    }
    _remoteVideoController?.dispose();
    _controllerEngine = engine;
    _controllerRemoteUid = remoteUid;
    _remoteVideoController = VideoViewController.remote(
      rtcEngine: engine,
      canvas: VideoCanvas(
        uid: remoteUid,
        renderMode: RenderModeType.renderModeFit,
      ),
      connection: RtcConnection(
        channelId: widget.request.agoraChannelId,
      ),
    );
    return _remoteVideoController!;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final callService = _service.callService;
    callService.registerActiveCallMetadata(
      ActiveCallMetadata(
        request: widget.request,
        isBlindUser: false,
        peerName: widget.blindUserName,
      ),
    );
    callService.setCallScreenVisible(true);
    _connState = callService.currentState;
    _isMuted = callService.isMuted;
    _isTorchOn = callService.isTorchOn;

    if (_connState == CallConnectionState.disconnected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _safePop());
    }

    _connSub = callService.connectionStateStream.listen((state) {
      if (!mounted || _ending) return;
      setState(() {
        _connState = state;
        if (state != CallConnectionState.failed) {
          _retrying = false;
        }
      });
      if (state == CallConnectionState.disconnected && !_ending) {
        _safePop();
      }
    });
  }

  Future<void> _toggleMute() async {
    if (_ending) return;
    final next = !_isMuted;
    await _service.callService.toggleMute(next);
    if (!mounted || _ending) return;
    setState(() => _isMuted = next);
    unawaited(_tts.haptic(HapticKind.tap));
  }

  Future<void> _toggleTorch() async {
    if (_ending) return;
    final next = !_isTorchOn;
    await _service.callService.setTorchEnabled(next);
    if (!mounted || _ending) return;
    setState(() => _isTorchOn = next);
    unawaited(_tts.haptic(HapticKind.tap));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed &&
        !_ending &&
        !_retrying &&
        _connState == CallConnectionState.failed &&
        _service.callService.isPermissionDenied) {
      unawaited(_checkPermissionsAndAutoRetry());
    }
  }

  Future<void> _checkPermissionsAndAutoRetry() async {
    final granted = await _service.callService
        .areCallPermissionsCurrentlyGranted(requireCamera: false);
    if (!mounted || _ending || !granted) return;
    _retryCall();
  }

  Future<void> _enablePermissionsAndRetry() async {
    if (_ending || _retrying) return;
    setState(() => _retrying = true);
    try {
      final granted = await _service.callService
          .requestCallPermissionsOrOpenSettings(requireCamera: false);
      if (!mounted || _ending) return;
      if (granted) {
        setState(() => _retrying = false);
        _retryCall();
        return;
      }
      setState(() => _retrying = false);
    } catch (_) {
      if (mounted) {
        setState(() => _retrying = false);
      }
    }
  }

  void _retryCall() {
    if (_ending || _retrying) return;
    setState(() {
      _retrying = true;
      _connState = CallConnectionState.connecting;
    });
    unawaited(
      _service.joinAsHelperLiveCall(
        widget.request,
        callerName: widget.blindUserName,
      ),
    );
    if (mounted) {
      setState(() => _retrying = false);
    }
  }

  /// يصغّر شاشة المكالمة ويعود للخلف مع إبقاء مكالمة Agora جارية وإظهار الزر العائم للعودة.
  void _minimizeCall() {
    if (_ending || _popped) return;
    _service.callService.setCallScreenVisible(false);
    unawaited(_tts.haptic(HapticKind.tap));
    _safePop();
  }

  void _endCall() {
    if (_ending || _popped) return;
    _ending = true;
    _service.callService.setCallScreenVisible(false);
    _connSub?.cancel();
    _connSub = null;

    // إيقاف أي نطق أو رنين نشط وإغلاق الشاشة فوراً دون حجب الواجهة.
    unawaited(_tts.stop());
    unawaited(_tts.haptic(HapticKind.tap));
    unawaited(
      IncomingCallBridge.instance.dismissIncomingCall(
        widget.request.requestId,
      ),
    );
    IncomingCallBridge.instance.releaseCallNavigation(
      widget.request.agoraChannelId,
    );
    _safePop();

    // تحرير Agora وتحديث حالة الطلب في Firestore في الخلفية بأمان ومعزل عن الواجهة.
    _service.endLiveCallInBackground(
      requestId: widget.request.requestId,
      status: HelpRequestStatus.ended,
      peerName: widget.blindUserName,
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _connSub?.cancel();
    _connSub = null;
    _remoteVideoController?.dispose();
    _remoteVideoController = null;
    // مغادرة شاشة المكالمة بالرجوع تُبقي الاتصال نشطاً وتُظهر الزر العائم للعودة.
    _service.callService.setCallScreenVisible(false);
    if (!_service.hasActiveCall) {
      IncomingCallBridge.instance.releaseCallNavigation(
        widget.request.agoraChannelId,
      );
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final callService = _service.callService;
    final engine = callService.engine;
    final remoteUid = callService.remoteUid;
    final hasVideo = !_ending && engine != null && remoteUid != null;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _minimizeCall();
        }
      },
      child: Scaffold(
        backgroundColor: hasVideo
            ? const Color(0xFF06111D)
            : theme.scaffoldBackgroundColor,
        body: Stack(
          fit: StackFit.expand,
          children: [
            // عرض فيديو كاميرا الكفيف بدقة عالية وتناسب أصلي دون مطّ أو قصّ
            if (hasVideo)
              ColoredBox(
                color: const Color(0xFF06111D),
                child: AgoraVideoView(
                  controller: _getOrCreateVideoController(engine, remoteUid),
                ),
              )
            else
              SafeArea(
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(
                      FamilyDesign.pagePadding,
                      88,
                      FamilyDesign.pagePadding,
                      112,
                    ),
                    child: _connState == CallConnectionState.failed
                        ? FamilyErrorCard(
                            message: callService.lastErrorMessage ??
                                LiveHelpCallService.genericCallFailureMessage,
                            retryLabel: callService.isPermissionDenied
                                ? 'تفعيل الأذونات'
                                : 'إعادة المحاولة',
                            retryHint: callService.isPermissionDenied
                                ? 'يطلب تفعيل إذن الميكروفون أو يفتح إعدادات التطبيق'
                                : 'يعيد محاولة بدء المكالمة المرئية',
                            isRetrying: _retrying,
                            onRetry: (_ending || _retrying)
                                ? null
                                : (callService.isPermissionDenied
                                    ? () =>
                                        unawaited(_enablePermissionsAndRetry())
                                    : _retryCall),
                          )
                        : FamilyLoadingCard(
                            message: callService.usingCloudProxy
                                ? 'جارٍ تأمين الاتصال لاستقبال بث ${widget.blindUserName}…'
                                : 'جارٍ استقبال بث كاميرا ${widget.blindUserName}…',
                          ),
                  ),
                ),
              ),

            // شريط علوي هادئ لحالة الاتصال مع زر تصغير/رجوع يُبقي المكالمة نشطة
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Container(
                  margin: const EdgeInsets.all(12),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.90),
                    borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
                    border: Border.all(
                      color: FamilyDesign.subtleBorder(context),
                      width: extras.interactiveBorderWidth,
                    ),
                  ),
                  child: Row(
                    children: [
                      FamilyBackButton(
                        label: 'تصغير المكالمة والعودة',
                        hint: 'يبقي المكالمة جارية ويظهر زر العودة إليها',
                        onPressed: _minimizeCall,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          'مساعدة ${widget.blindUserName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontSize: 18,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      FamilyStatusBadge(
                        label: hasVideo
                            ? 'متصل'
                            : _connState == CallConnectionState.failed
                                ? (callService.isPermissionDenied
                                    ? 'إذن مطلوب'
                                    : 'تعذّر الاتصال')
                                : 'جارٍ الاتصال',
                        color: hasVideo
                            ? extras.success
                            : _connState == CallConnectionState.failed
                                ? scheme.error
                                : scheme.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // شريط تحكم سفلي موحّد (ارتفاع ≥ 64px)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: scheme.surface.withValues(alpha: 0.92),
                    border: Border(
                      top: BorderSide(
                        color: FamilyDesign.subtleBorder(context),
                        width: extras.interactiveBorderWidth,
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: _ControlButton(
                          icon: _isMuted
                              ? Icons.mic_off_rounded
                              : Icons.mic_rounded,
                          label: _isMuted ? 'تشغيل الصوت' : 'كتم الصوت',
                          hint: 'يكتم أو يشغّل الميكروفون',
                          toggled: _isMuted,
                          background: _isMuted
                              ? scheme.primary
                              : extras.surfaceElevated,
                          foreground:
                              _isMuted ? scheme.onPrimary : scheme.onSurface,
                          onPressed: _ending ? null : _toggleMute,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _ControlButton(
                          icon: _isTorchOn
                              ? Icons.flashlight_on_rounded
                              : Icons.flashlight_off_rounded,
                          label: _isTorchOn ? 'إطفاء الفلاش' : 'تشغيل الفلاش',
                          hint: 'يتحكم في فلاش كاميرا الكفيف',
                          toggled: _isTorchOn,
                          background: _isTorchOn
                              ? scheme.primary
                              : extras.surfaceElevated,
                          foreground:
                              _isTorchOn ? scheme.onPrimary : scheme.onSurface,
                          onPressed: _ending ? null : _toggleTorch,
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: _ControlButton(
                          icon: Icons.call_end_rounded,
                          label: 'إنهاء',
                          hint: 'ينهي المكالمة المرئية',
                          background: scheme.error,
                          foreground: scheme.onError,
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
    this.toggled,
  });

  final IconData icon;
  final String label;
  final String hint;
  final Color background;
  final Color foreground;
  final VoidCallback? onPressed;
  final bool? toggled;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      enabled: onPressed != null,
      toggled: toggled,
      label: label,
      hint: hint,
      excludeSemantics: true,
      onTap: onPressed,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
        child: InkWell(
          borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: foreground, size: 26),
                  const SizedBox(height: 4),
                  Text(
                    label,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground,
                      fontSize: 14,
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
