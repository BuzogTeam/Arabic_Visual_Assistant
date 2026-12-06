import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../theme/app_theme.dart';
import '../../cloud_ai/presentation/cloud_ask_screen.dart';
import '../data/services/live_help_call_service.dart';
import 'widgets/family_ui_components.dart';

/// شاشة البث النشط للكفيف بخلفية داكنة مريحة خالية من التوهج،
/// مع معاينة حية نظيفة للكاميرا المحلية وأزرار تحكم عالية التباين.
class BlindActiveCallScreen extends StatefulWidget {
  const BlindActiveCallScreen({
    super.key,
    required this.request,
  });

  /// مفتاح شريط الحالة العلوي (خارج نافذة الكاميرا).
  static const Key topStatusBarKey = ValueKey<String>(
    'blind_call_top_status_bar',
  );

  /// مفتاح حاوية معاينة الكاميرا المحلية النظيفة (بدون أي عناصر عائمة فوق الفيديو).
  static const Key previewContainerKey = ValueKey<String>(
    'blind_call_camera_preview_container',
  );

  /// مفتاح العرض البديل الداكن عند عدم جاهزية المحرك أو المعاينة.
  static const Key previewPlaceholderKey = ValueKey<String>(
    'blind_call_preview_placeholder',
  );

  final HelpRequestModel request;

  @override
  State<BlindActiveCallScreen> createState() => _BlindActiveCallScreenState();
}

class _BlindActiveCallScreenState extends State<BlindActiveCallScreen>
    with WidgetsBindingObserver {
  static const Color _highContrastPureBlack = Color(0xFF000000);
  static const Color _darkPreviewBackground = Color(0xFF06111D);
  static const Color _liveRedDark = Color(0xFFEF4444);
  static const Color _liveRedHighContrast = Color(0xFFFF5252);

  final FamilyHelpService _service = FamilyHelpService.instance;

  StreamSubscription<CallConnectionState>? _connSub;
  StreamSubscription<bool>? _cameraSub;
  StreamSubscription<bool>? _previewSub;

  VideoViewController? _localVideoController;
  RtcEngine? _controllerEngine;

  CallConnectionState _connState = CallConnectionState.connecting;
  bool _isFrontCamera = false;
  bool _isLocalPreviewReady = false;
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

  VideoViewController _getOrCreateLocalVideoController(RtcEngine engine) {
    if (_localVideoController != null && identical(_controllerEngine, engine)) {
      return _localVideoController!;
    }
    _disposeLocalVideoController();
    _controllerEngine = engine;
    _localVideoController = VideoViewController(
      rtcEngine: engine,
      canvas: const VideoCanvas(
        uid: 0,
        renderMode: RenderModeType.renderModeHidden,
      ),
    );
    return _localVideoController!;
  }

  void _disposeLocalVideoController() {
    final controller = _localVideoController;
    _localVideoController = null;
    _controllerEngine = null;
    if (controller != null) {
      unawaited(controller.dispose());
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    final callService = _service.callService;
    final helperName =
        (widget.request.acceptedByName?.trim().isNotEmpty ?? false)
            ? widget.request.acceptedByName!.trim()
            : 'فرد العائلة';
    callService.registerActiveCallMetadata(
      ActiveCallMetadata(
        request: widget.request,
        isBlindUser: true,
        peerName: helperName,
      ),
    );
    callService.setCallScreenVisible(true);
    _connState = callService.currentState;
    _isFrontCamera = callService.isFrontCamera;
    _isLocalPreviewReady = callService.isLocalPreviewReady;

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

    _previewSub = callService.localPreviewReadyStream.listen((ready) {
      if (!mounted || _ending) return;
      if (!ready) {
        _disposeLocalVideoController();
      }
      if (_isLocalPreviewReady != ready) {
        setState(() => _isLocalPreviewReady = ready);
      }
    });

    _connSub = callService.connectionStateStream.listen((state) {
      if (!mounted || _ending) return;
      if (state == CallConnectionState.failed ||
          state == CallConnectionState.disconnected) {
        _disposeLocalVideoController();
      }
      setState(() {
        _connState = state;
        _isLocalPreviewReady = callService.isLocalPreviewReady;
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
        .areCallPermissionsCurrentlyGranted(requireCamera: true);
    if (!mounted || _ending || !granted) return;
    _retryCall();
  }

  Future<void> _enablePermissionsAndRetry() async {
    if (_ending || _retrying) return;
    setState(() => _retrying = true);
    try {
      final granted = await _service.callService
          .requestCallPermissionsOrOpenSettings(requireCamera: true);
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
      _isLocalPreviewReady = _service.callService.isLocalPreviewReady;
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
    _cancelSubscriptions();
    _disposeLocalVideoController();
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

  /// يصغّر شاشة المكالمة ويعود للشاشة السابقة مع إبقاء اتصال Agora نشطاً بالكامل
  /// وظهور الزر العائم «مكالمة عون جارية • اضغط للعودة» أعلى الشاشة.
  void _minimizeCall() {
    if (_ending || _popped) return;
    _service.callService.setCallScreenVisible(false);
    unawaited(TtsHapticService.instance.haptic(HapticKind.tap));
    _safePop();
  }

  void _endHelp() {
    if (_ending || _popped) return;
    _ending = true;
    _service.callService.setCallScreenVisible(false);
    _cancelSubscriptions();
    _disposeLocalVideoController();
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

  void _cancelSubscriptions() {
    _connSub?.cancel();
    _connSub = null;
    _cameraSub?.cancel();
    _cameraSub = null;
    _previewSub?.cancel();
    _previewSub = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _cancelSubscriptions();
    _disposeLocalVideoController();
    // مغادرة الشاشة أو تصغيرها لا تنهي المكالمة؛ فقط نخفي حالة ظهور الشاشة لإظهار الزر العائم.
    _service.callService.setCallScreenVisible(false);
    super.dispose();
  }

  String _cameraFacingLabel() =>
      _isFrontCamera ? 'الكاميرا الأمامية' : 'الكاميرا الخلفية';

  String _liveHeaderText(String helperName) {
    switch (_connState) {
      case CallConnectionState.connected:
        return 'بث مباشر إلى $helperName';
      case CallConnectionState.connecting:
        return _service.callService.usingCloudProxy
            ? 'جارٍ تأمين الاتصال إلى $helperName…'
            : 'جارٍ الاتصال بـ $helperName…';
      case CallConnectionState.reconnecting:
        return _service.callService.usingCloudProxy
            ? 'جارٍ تأمين الاتصال إلى $helperName…'
            : 'جارٍ إعادة الاتصال بـ $helperName…';
      case CallConnectionState.waitingApproval:
        return 'بانتظار موافقة الخصوصية…';
      case CallConnectionState.failed:
        return _service.callService.isPermissionDenied
            ? 'الأذونات المطلوبة غير مفعّلة'
            : 'تعذّر الاتصال مع $helperName';
      case CallConnectionState.disconnected:
        return 'تم إنهاء المكالمة';
      case CallConnectionState.idle:
        return 'جاهز للاتصال بـ $helperName';
    }
  }

  Color _liveDotColor(ThemeData callTheme, bool isHighContrast) {
    final scheme = callTheme.colorScheme;
    switch (_connState) {
      case CallConnectionState.connected:
        return isHighContrast ? _liveRedHighContrast : _liveRedDark;
      case CallConnectionState.failed:
        return scheme.error;
      default:
        return scheme.primary;
    }
  }

  Color _previewBorderColor(
    ThemeData callTheme,
    BasiraThemeExtras callExtras,
  ) {
    final scheme = callTheme.colorScheme;
    switch (_connState) {
      case CallConnectionState.connected:
        return callExtras.isHighContrast
            ? callExtras.success
            : callExtras.success.withValues(alpha: 0.55);
      case CallConnectionState.failed:
        return callExtras.isHighContrast
            ? scheme.error
            : scheme.error.withValues(alpha: 0.65);
      default:
        return callExtras.isHighContrast ? scheme.outline : scheme.outline;
    }
  }

  Widget _buildTopStatusBar({
    required ThemeData callTheme,
    required BasiraThemeExtras callExtras,
    required String helperName,
  }) {
    final scheme = callTheme.colorScheme;
    final headerText = _liveHeaderText(helperName);
    final cameraLabel = _cameraFacingLabel();
    final dotColor = _liveDotColor(callTheme, callExtras.isHighContrast);
    final barBg = callExtras.isHighContrast
        ? BasiraBrandColors.highContrastSurface
        : BasiraBrandColors.darkSurface;
    final barBorder = _connState == CallConnectionState.failed
        ? scheme.error.withValues(alpha: callExtras.isHighContrast ? 1.0 : 0.6)
        : _connState == CallConnectionState.connected
            ? (callExtras.isHighContrast
                ? callExtras.success
                : callExtras.success.withValues(alpha: 0.45))
            : scheme.outline;

    return Semantics(
      key: BlindActiveCallScreen.topStatusBarKey,
      liveRegion: true,
      label: '$headerText. $cameraLabel',
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: barBg,
          borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
          border: Border.all(
            color: barBorder,
            width: callExtras.interactiveBorderWidth,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 10,
              height: 10,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                headerText,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: callTheme.textTheme.titleMedium?.copyWith(
                  color: scheme.onSurface,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: callExtras.surfaceElevated,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(
                  color: callExtras.isHighContrast
                      ? scheme.primary
                      : scheme.primary.withValues(alpha: 0.45),
                  width: callExtras.isHighContrast ? 2 : 1.25,
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    _isFrontCamera
                        ? Icons.camera_front_rounded
                        : Icons.camera_rear_rounded,
                    size: 15,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    cameraLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: callTheme.textTheme.bodyMedium?.copyWith(
                      color: scheme.onSurface,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPreviewBox({
    required ThemeData callTheme,
    required BasiraThemeExtras callExtras,
  }) {
    final callService = _service.callService;
    final engine = callService.engine;
    final canRenderLivePreview = !_ending &&
        engine != null &&
        _isLocalPreviewReady &&
        callService.isLocalPreviewReady &&
        _connState != CallConnectionState.failed &&
        _connState != CallConnectionState.disconnected;

    final borderWidth = callExtras.interactiveBorderWidth;
    final innerRadius = (20.0 - borderWidth).clamp(12.0, 20.0);
    final previewBg = callExtras.isHighContrast
        ? _highContrastPureBlack
        : _darkPreviewBackground;

    return Container(
      key: BlindActiveCallScreen.previewContainerKey,
      decoration: BoxDecoration(
        color: previewBg,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: _previewBorderColor(callTheme, callExtras),
          width: borderWidth,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(innerRadius),
        child: canRenderLivePreview
            ? Semantics(
                label: _isFrontCamera
                    ? 'معاينة الكاميرا الأمامية المباشرة'
                    : 'معاينة الكاميرا الخلفية المباشرة',
                child: AgoraVideoView(
                  controller: _getOrCreateLocalVideoController(engine),
                ),
              )
            : _buildDarkPreviewPlaceholder(
                callTheme: callTheme,
                callExtras: callExtras,
              ),
      ),
    );
  }

  Widget _buildDarkPreviewPlaceholder({
    required ThemeData callTheme,
    required BasiraThemeExtras callExtras,
  }) {
    final scheme = callTheme.colorScheme;
    final isFailed = _connState == CallConnectionState.failed;
    final isConnected = _connState == CallConnectionState.connected;

    final IconData iconData;
    final Color iconColor;
    final String headline;
    final String? caption;

    if (isFailed) {
      final isPermDenied = _service.callService.isPermissionDenied;
      iconData = isPermDenied
          ? Icons.no_photography_rounded
          : Icons.videocam_off_rounded;
      iconColor = scheme.error;
      headline = isPermDenied
          ? 'أذونات الكاميرا والميكروفون غير مفعّلة'
          : (_service.callService.lastErrorMessage ??
              LiveHelpCallService.genericCallFailureMessage);
      caption = isPermDenied
          ? (_service.callService.lastErrorMessage ??
              'يرجى تفعيل أذونات الكاميرا والميكروفون لبدء المكالمة المرئية.')
          : null;
    } else if (isConnected) {
      iconData = Icons.videocam_rounded;
      iconColor = callExtras.success;
      headline = 'الكاميرا تبث الآن';
      caption = _isFrontCamera
          ? 'الكاميرا الأمامية نشطة والصوت يعمل'
          : 'الكاميرا الخلفية نشطة والصوت يعمل';
    } else {
      iconData = Icons.videocam_rounded;
      iconColor = scheme.primary;
      headline = 'جارٍ تشغيل معاينة الكاميرا...';
      caption = _connState == CallConnectionState.waitingApproval
          ? 'بانتظار موافقة الخصوصية…'
          : _service.callService.usingCloudProxy
              ? 'جارٍ تأمين الاتصال الصوتي والمرئي…'
              : 'ستظهر معاينة الكاميرا فور جهوزية البث';
    }

    final badgeBg = callExtras.isHighContrast
        ? BasiraBrandColors.highContrastSurface
        : iconColor.withValues(alpha: 0.14);

    return Semantics(
      key: BlindActiveCallScreen.previewPlaceholderKey,
      liveRegion: true,
      label: caption == null ? headline : '$headline. $caption',
      excludeSemantics: true,
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                width: 68,
                height: 68,
                decoration: BoxDecoration(
                  color: badgeBg,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: callExtras.isHighContrast
                        ? iconColor
                        : iconColor.withValues(alpha: 0.45),
                    width: callExtras.interactiveBorderWidth,
                  ),
                ),
                child: Icon(iconData, size: 34, color: iconColor),
              ),
              const SizedBox(height: 14),
              Text(
                headline,
                textAlign: TextAlign.center,
                style: callTheme.textTheme.titleMedium?.copyWith(
                  color: scheme.onSurface,
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                ),
              ),
              if (caption != null) ...[
                const SizedBox(height: 6),
                Text(
                  caption,
                  textAlign: TextAlign.center,
                  style: callTheme.textTheme.bodyMedium?.copyWith(
                    color: callExtras.subtleText,
                    fontSize: 14.5,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildBottomControls(String helperName) {
    final isFailed = _connState == CallConnectionState.failed;
    final canSwitchCamera = _connState == CallConnectionState.connected ||
        _connState == CallConnectionState.reconnecting;
    final compactHeight = isFailed ? 56.0 : 68.0;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (isFailed) ...[
          if (_service.callService.isPermissionDenied)
            FamilyActionButton(
              icon: Icons.lock_open_rounded,
              label: 'تفعيل الأذونات',
              hint:
                  'يطلب تفعيل أذونات الكاميرا والميكروفون أو يفتح إعدادات التطبيق',
              tone: FamilyButtonTone.primary,
              minHeight: compactHeight,
              isLoading: _retrying,
              speakOnPress: '',
              onPressed: (_ending || _retrying)
                  ? null
                  : () => unawaited(_enablePermissionsAndRetry()),
            )
          else
            FamilyActionButton(
              icon: Icons.refresh_rounded,
              label: 'إعادة المحاولة',
              hint: 'يعيد محاولة بدء المكالمة المرئية مع $helperName',
              tone: FamilyButtonTone.primary,
              minHeight: compactHeight,
              isLoading: _retrying,
              speakOnPress: 'جارٍ إعادة محاولة الاتصال',
              onPressed: (_ending || _retrying) ? null : _retryCall,
            ),
          const SizedBox(height: 10),
        ],
        if (canSwitchCamera) ...[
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
            minHeight: 68,
            isLoading: _switchingCamera,
            speakOnPress: '',
            onPressed: (_ending || _switchingCamera) ? null : _switchCamera,
          ),
          const SizedBox(height: 10),
        ],
        if (!canSwitchCamera) ...[
          FamilyActionButton(
            icon: Icons.auto_awesome_rounded,
            label: 'اسأل المساعد الذكي الآن',
            subtitle: 'يلغي الاتصال المعلق ويفتح المساعد الذكي فوراً',
            hint: 'يلغي الاتصال المعلق وينقلك فوراً إلى المساعد الذكي',
            tone: isFailed
                ? FamilyButtonTone.secondary
                : FamilyButtonTone.primary,
            minHeight: compactHeight,
            isLoading: _switchingToAi,
            speakOnPress: '',
            onPressed: _ending ? null : _switchToAiNow,
          ),
          const SizedBox(height: 10),
        ],
        FamilyActionButton(
          icon: Icons.call_end_rounded,
          label: 'إنهاء المكالمة',
          hint: 'ينهي المكالمة ويغلق الكاميرا والميكروفون',
          tone: FamilyButtonTone.danger,
          minHeight: compactHeight,
          haptic: HapticKind.warning,
          speakOnPress: '',
          onPressed: _ending ? null : _endHelp,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final parentExtras = BasiraThemeExtras.of(context);
    final isHighContrast = parentExtras.isHighContrast;
    final callScaffoldBg = isHighContrast
        ? _highContrastPureBlack
        : BasiraBrandColors.darkScaffold;
    final baseCallTheme = isHighContrast ? AppTheme.highContrast : AppTheme.dark;
    final callTheme = baseCallTheme.copyWith(
      scaffoldBackgroundColor: callScaffoldBg,
      appBarTheme: baseCallTheme.appBarTheme.copyWith(
        backgroundColor: callScaffoldBg,
      ),
    );
    final callExtras = callTheme.extension<BasiraThemeExtras>() ??
        (isHighContrast ? AppTheme.highContrastExtras : AppTheme.darkExtras);

    final helperName =
        (widget.request.acceptedByName?.trim().isNotEmpty ?? false)
            ? widget.request.acceptedByName!.trim()
            : 'فرد العائلة';

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _minimizeCall();
        }
      },
      child: Theme(
        data: callTheme,
        child: Scaffold(
          backgroundColor: callScaffoldBg,
          appBar: AppBar(
            backgroundColor: callScaffoldBg,
            title: const Text('المساعدة المباشرة'),
            leading: FamilyBackButton(
              label: 'تصغير المكالمة والعودة',
              hint: 'يبقي المكالمة جارية ويظهر زر العودة إليها',
              onPressed: _minimizeCall,
            ),
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                FamilyDesign.pagePadding,
                8,
                FamilyDesign.pagePadding,
                12,
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final statusBar = _buildTopStatusBar(
                    callTheme: callTheme,
                    callExtras: callExtras,
                    helperName: helperName,
                  );
                  final previewBox = _buildPreviewBox(
                    callTheme: callTheme,
                    callExtras: callExtras,
                  );
                  final bottomControls = _buildBottomControls(helperName);

                  // عندما تكون الشاشة قصيرة جداً (مثلاً وضع أفقي مزدحم) نتيح التمرير
                  // مع تثبيت ارتفاع واضح لصندوق الكاميرا لتفادي أي overflow.
                  if (constraints.maxHeight < 420) {
                    return SingleChildScrollView(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          statusBar,
                          const SizedBox(height: 12),
                          SizedBox(height: 200, child: previewBox),
                          const SizedBox(height: 12),
                          bottomControls,
                        ],
                      ),
                    );
                  }

                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      statusBar,
                      const SizedBox(height: 12),
                      Expanded(child: previewBox),
                      const SizedBox(height: 12),
                      bottomControls,
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
