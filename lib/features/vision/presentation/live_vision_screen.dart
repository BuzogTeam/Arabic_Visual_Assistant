import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/camera_helper.dart';
import '../../../core/services/edge_vision_service.dart';
import '../../../core/services/offline_voice_command_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../core/widgets/voice_command_scope.dart';
import '../../../services/voice_command_router.dart';
import '../../../theme/app_theme.dart';

// =============================================================================
// ViewModel (MVVM) — يعتمد مباشرةً على الكاميرا الحية مع throttling وتهدئة النطق
// =============================================================================
class LiveVisionViewModel extends ChangeNotifier {
  LiveVisionViewModel({
    EdgeVisionService? vision,
    TtsHapticService? tts,
    Future<CameraPermissionOutcome> Function()? permissionRequester,
    Future<CameraPermissionOutcome> Function()? permissionStatusChecker,
    Future<CameraOpenResult> Function()? cameraOpener,
    Future<bool> Function()? settingsOpener,
  })  : _vision = vision ?? EdgeVisionService.instance,
        _tts = tts ?? TtsHapticService.instance,
        _permissionRequester = permissionRequester,
        _permissionStatusChecker = permissionStatusChecker,
        _cameraOpener = cameraOpener,
        _settingsOpener = settingsOpener;

  final EdgeVisionService _vision;
  final TtsHapticService _tts;
  final AutoTorchController _autoTorch = AutoTorchController();
  final Future<CameraPermissionOutcome> Function()? _permissionRequester;
  final Future<CameraPermissionOutcome> Function()? _permissionStatusChecker;
  final Future<CameraOpenResult> Function()? _cameraOpener;
  final Future<bool> Function()? _settingsOpener;

  /// فاصل معالجة الإطارات (throttling) لمنع سخونة الجهاز أو تهنيجه.
  static const int _frameCooldownMs = 350;

  /// مهلة التهدئة قبل إعادة نطق نفس العبارة/العنصر (3.5 ثانية).
  static const int _speechRepeatCooldownMs = AppConstants.repeatCooldownMs;

  static const String cameraPermissionRequiredBadge = 'إذن الكاميرا مطلوب';
  static const String cameraPermissionDeniedTitle = 'إذن الكاميرا غير مفعّل';
  static const String cameraPermissionDeniedSubtitle =
      'يرجى تفعيل إذن الكاميرا لبدء استكشاف المحيط.';

  CameraController? camera;
  bool scanning = false;
  bool muted = false;
  bool cameraPermissionDenied = false;
  bool cameraPermissionPermanentlyDenied = false;
  bool cameraUnavailable = false;
  bool _isProcessing = false;
  bool _disposed = false;
  bool _streaming = false;
  bool _announcedPermissionDenied = false;
  bool _pendingAutoStartAfterGrant = false;
  bool _requestingPermission = false;
  bool _isInBackground = false;
  bool _pausedByLifecycle = false;
  bool _wasScanningBeforeBackground = false;
  int _lastCompletedMs = 0;
  String? _lastSpokenAnnouncement;
  int _lastSpokenAnnouncementMs = 0;

  List<Detection> detections = const [];
  String statusText = 'اضغط "ابدأ الفحص" لاستكشاف ما حولك';
  int lastInferenceMs = 0;
  bool lastWasMock = false;

  bool get cameraReady =>
      !cameraPermissionDenied && camera != null && camera!.value.isInitialized;
  bool get torchEnabled => _autoTorch.torchOn;
  bool get manualFlashOverride => _autoTorch.manualOverride;

  @visibleForTesting
  bool get isInBackground => _isInBackground;

  @visibleForTesting
  bool get wasScanningBeforeBackground => _wasScanningBeforeBackground;

  @visibleForTesting
  bool get isStreaming => _streaming;

  Future<CameraPermissionOutcome> _requestCameraPermission() {
    if (_permissionRequester != null) {
      return _permissionRequester();
    }
    return CameraHelper.requestCameraPermissionStatus();
  }

  Future<CameraPermissionOutcome> _checkCameraPermission() {
    if (_permissionStatusChecker != null) {
      return _permissionStatusChecker();
    }
    if (_permissionRequester != null) {
      return _permissionRequester();
    }
    return CameraHelper.checkCameraPermissionStatus();
  }

  Future<CameraOpenResult> _openBackCamera() {
    if (_cameraOpener != null) {
      return _cameraOpener();
    }
    return CameraHelper.openBackCameraDetailed(preset: ResolutionPreset.medium);
  }

  Future<bool> _openAppSettings() {
    if (_settingsOpener != null) {
      return _settingsOpener();
    }
    return CameraHelper.openAppPermissionSettings();
  }

  Future<void> _enterCameraPermissionDenied({
    required bool permanentlyDenied,
    bool announce = true,
    bool forceAnnounce = false,
  }) async {
    final wasScanning = scanning;
    scanning = false;
    _isProcessing = false;
    detections = const [];
    lastWasMock = false;
    cameraPermissionDenied = true;
    cameraPermissionPermanentlyDenied = permanentlyDenied;
    cameraUnavailable = false;
    statusText = cameraPermissionDeniedSubtitle;

    final existingCam = camera;
    final wasStreaming = _streaming;
    camera = null;
    _streaming = false;
    _autoTorch.resetTorchOff(clearManualOverride: true);
    if (existingCam != null) {
      await _safeDisposeCamera(existingCam, wasStreaming: wasStreaming);
    }
    if (_disposed) return;

    _notify();

    if (announce && (forceAnnounce || !_announcedPermissionDenied)) {
      _announcedPermissionDenied = true;
      await _tts.feedback(
        '$cameraPermissionDeniedTitle. $cameraPermissionDeniedSubtitle',
        kind: HapticKind.warning,
      );
    } else if (wasScanning) {
      await _tts.stop();
    }
  }

  Future<void> _openCameraAndMaybeStart({required bool autoStart}) async {
    final openResult = await _openBackCamera();
    if (_disposed) {
      await _safeDisposeCamera(openResult.controller, wasStreaming: false);
      return;
    }

    if (openResult.permissionDenied) {
      await _enterCameraPermissionDenied(
        permanentlyDenied: false,
        announce: true,
      );
      return;
    }

    final openedCamera = openResult.controller;
    if (openedCamera == null) {
      scanning = false;
      detections = const [];
      lastWasMock = false;
      camera = null;
      cameraPermissionDenied = false;
      cameraPermissionPermanentlyDenied = false;
      cameraUnavailable = true;
      statusText = 'تعذر الوصول إلى الكاميرا على هذا الجهاز حالياً.';
      _notify();
      unawaited(_tts.feedback(statusText, kind: HapticKind.warning));
      return;
    }

    final previousCam = camera;
    final previousStreaming = _streaming;
    camera = openedCamera;
    _streaming = false;
    if (previousCam != null && !identical(previousCam, openedCamera)) {
      unawaited(
        _safeDisposeCamera(previousCam, wasStreaming: previousStreaming),
      );
    }

    cameraPermissionDenied = false;
    cameraPermissionPermanentlyDenied = false;
    cameraUnavailable = false;
    _announcedPermissionDenied = false;
    lastWasMock = false;
    statusText = 'اضغط "ابدأ الفحص" لاستكشاف ما حولك';
    _notify();

    if (autoStart) {
      await startScan();
    }
  }

  Future<void> init({bool autoStart = false}) async {
    _pendingAutoStartAfterGrant = autoStart;
    final outcome = await _requestCameraPermission();
    if (_disposed) return;
    if (outcome != CameraPermissionOutcome.granted) {
      await _enterCameraPermissionDenied(
        permanentlyDenied: outcome == CameraPermissionOutcome.permanentlyDenied,
        announce: true,
      );
      return;
    }
    await _openCameraAndMaybeStart(autoStart: autoStart);
  }

  /// يعيد طلب إذن الكاميرا أو يفتح إعدادات التطبيق تلقائياً إذا كان الإذن مرفوضاً دائماً.
  Future<void> requestPermissionOrOpenSettings() async {
    if (_disposed || _requestingPermission) return;
    _requestingPermission = true;
    try {
      if (cameraPermissionPermanentlyDenied) {
        _tts.haptic(HapticKind.tap);
        unawaited(
          _tts.speak('جارٍ فتح إعدادات التطبيق لتفعيل إذن الكاميرا.'),
        );
        await _openAppSettings();
        return;
      }

      final outcome = await _requestCameraPermission();
      if (_disposed) return;

      if (outcome == CameraPermissionOutcome.granted) {
        await _openCameraAndMaybeStart(autoStart: _pendingAutoStartAfterGrant);
        return;
      }

      if (outcome == CameraPermissionOutcome.permanentlyDenied) {
        await _enterCameraPermissionDenied(
          permanentlyDenied: true,
          announce: false,
        );
        if (_disposed) return;
        statusText = 'يرجى تفعيل إذن الكاميرا من إعدادات التطبيق لبدء استكشاف المحيط.';
        _notify();
        unawaited(
          _tts.feedback(
            'إذن الكاميرا مرفوض بشكل دائم. جارٍ فتح إعدادات التطبيق لتفعيله.',
            kind: HapticKind.warning,
          ),
        );
        await _openAppSettings();
        return;
      }

      await _enterCameraPermissionDenied(
        permanentlyDenied: false,
        announce: true,
        forceAnnounce: true,
      );
    } finally {
      _requestingPermission = false;
    }
  }

  /// يتحقق تلقائياً من حالة إذن الكاميرا عند عودة المستخدم من الخلفية أو إعدادات النظام،
  /// ويستأنف الفحص المحلي فقط إذا كان نشطاً قبل التصغير وبقي إذن الكاميرا ممنوحاً.
  Future<void> onAppResumed() async {
    if (_disposed) return;
    _isInBackground = false;
    final outcome = await _checkCameraPermission();
    if (_disposed) return;

    if (outcome != CameraPermissionOutcome.granted) {
      _wasScanningBeforeBackground = false;
      _pausedByLifecycle = false;
      final permanentlyDenied =
          outcome == CameraPermissionOutcome.permanentlyDenied;
      if (!cameraPermissionDenied ||
          cameraPermissionPermanentlyDenied != permanentlyDenied ||
          scanning ||
          camera != null) {
        await _enterCameraPermissionDenied(
          permanentlyDenied: permanentlyDenied,
          announce: !cameraPermissionDenied,
        );
      }
      return;
    }

    final bool shouldResumeScan =
        _pausedByLifecycle && _wasScanningBeforeBackground;
    _pausedByLifecycle = false;
    _wasScanningBeforeBackground = false;

    if (cameraPermissionDenied || !cameraReady) {
      await _openCameraAndMaybeStart(
        autoStart: shouldResumeScan || _pendingAutoStartAfterGrant,
      );
      return;
    }

    await CameraHelper.resumePreviewSafe(camera);
    if (_disposed || _isInBackground) return;

    if (shouldResumeScan) {
      await startScan(announce: false);
    } else if (statusText == 'تم إيقاف الفحص مؤقتاً في الخلفية') {
      statusText = 'اضغط "ابدأ الفحص" لاستكشاف ما حولك';
      _notify();
    }
  }

  Future<void> toggleScan() async {
    if (scanning) {
      await stopScan();
    } else {
      await startScan();
    }
  }

  Future<void> startScan({bool announce = true}) async {
    if (_disposed || _isInBackground) return;

    // منع تشغيل نموذج الكشف المحلي أو أي وضع وهمي عند غياب إذن الكاميرا.
    if (cameraPermissionDenied) {
      final outcome = await _checkCameraPermission();
      if (_disposed) return;
      if (outcome != CameraPermissionOutcome.granted) {
        await _enterCameraPermissionDenied(
          permanentlyDenied:
              outcome == CameraPermissionOutcome.permanentlyDenied,
          announce: true,
          forceAnnounce: true,
        );
        return;
      }
      await _openCameraAndMaybeStart(autoStart: false);
      if (_disposed || !cameraReady || _isInBackground) return;
    }

    if (!cameraReady) {
      await _openCameraAndMaybeStart(autoStart: false);
      if (_disposed || !cameraReady || _isInBackground) {
        scanning = false;
        detections = const [];
        lastWasMock = false;
        if (!cameraPermissionDenied && !_isInBackground) {
          statusText = 'الكاميرا غير جاهزة حالياً. تعذر بدء الفحص.';
          _notify();
          unawaited(_tts.feedback(statusText, kind: HapticKind.warning));
        }
        return;
      }
    }

    _vision.resetSession();
    _lastCompletedMs = 0;
    _lastSpokenAnnouncement = null;
    _lastSpokenAnnouncementMs = 0;
    scanning = true;
    detections = const [];
    lastWasMock = false;
    statusText = 'جارٍ الفحص… ${_vision.modeDescription}';
    _notify();
    if (announce) {
      _tts.haptic(HapticKind.success);
      if (!muted) {
        _tts.speak('بدأ الفحص المباشر');
      }
    }

    if (_streaming) return;
    try {
      _streaming = true;
      await camera!.startImageStream(_onFrame);
      if (_disposed || !scanning || _isInBackground) {
        try {
          await camera?.stopImageStream();
        } catch (_) {}
        _streaming = false;
      }
    } catch (e) {
      debugPrint('startImageStream failed: $e');
      _streaming = false;
      if (CameraHelper.isPermissionCameraException(e)) {
        await _enterCameraPermissionDenied(
          permanentlyDenied: false,
          announce: true,
          forceAnnounce: true,
        );
        return;
      }
      scanning = false;
      detections = const [];
      lastWasMock = false;
      statusText = 'تعذر تشغيل بث الكاميرا حالياً.';
      _notify();
      unawaited(_tts.feedback(statusText, kind: HapticKind.warning));
    }
  }

  Future<void> stopScan({bool announce = true}) async {
    scanning = false;
    _wasScanningBeforeBackground = false;
    _pausedByLifecycle = false;
    if (_streaming) {
      try {
        await camera?.stopImageStream();
      } catch (_) {}
      _streaming = false;
    }
    if (torchEnabled && !manualFlashOverride) {
      await _turnTorchOff();
    }
    detections = const [];
    if (!cameraPermissionDenied) {
      statusText = 'تم إيقاف الفحص';
    }
    _notify();
    if (announce && !muted) {
      _tts.haptic(HapticKind.tap);
      _tts.speak('تم إيقاف الفحص');
    } else {
      if (announce) _tts.haptic(HapticKind.tap);
      await _tts.stop();
    }
  }

  /// كتم أو تشغيل صوت تنبيهات الاستكشاف للجلسة الحالية.
  Future<void> setMuted(bool value) async {
    if (_disposed) return;
    if (muted == value) {
      _tts.haptic(HapticKind.tap);
      if (!value) {
        unawaited(_tts.speak('الصوت يعمل بالفعل', interrupt: true));
      }
      return;
    }
    muted = value;
    _notify();
    if (value) {
      await _tts.stop();
      _tts.haptic(HapticKind.tap);
      unawaited(_tts.speak('تم كتم صوت التنبيهات', interrupt: true));
    } else {
      _tts.haptic(HapticKind.success);
      unawaited(_tts.speak('تم تشغيل الصوت', interrupt: true));
    }
  }

  Future<void> toggleMuted() => setMuted(!muted);

  /// تشغيل أو إطفاء الفلاش يدوياً لحالة محددة (يتجاوز التحكم التلقائي طوال الجلسة).
  Future<void> setManualFlash(bool enabled) async {
    if (_disposed) return;
    if (kIsWeb || !cameraReady) {
      _tts.feedback('الفلاش غير متاح على هذا الجهاز.', kind: HapticKind.warning);
      return;
    }
    if (torchEnabled == enabled) {
      _autoTorch.markTorchState(enabled, manualOverride: true);
      _tts.haptic(HapticKind.tap);
      if (!muted) {
        unawaited(
          _tts.speak(
            enabled ? 'الفلاش يعمل بالفعل' : 'الفلاش متوقف بالفعل',
            interrupt: true,
          ),
        );
      }
      _notify();
      return;
    }
    final bool ok = await CameraHelper.setFlashModeSafe(
      camera,
      enabled ? FlashMode.torch : FlashMode.off,
    );
    if (_disposed) return;
    if (!ok) {
      _tts.feedback('تعذر التحكم في الفلاش على هذا الجهاز.',
          kind: HapticKind.warning);
      return;
    }
    _autoTorch.markTorchState(enabled, manualOverride: true);
    _tts.haptic(HapticKind.tap);
    if (!muted) {
      unawaited(
        _tts.speak(
          enabled ? 'تم تشغيل الفلاش يدوياً' : 'تم إيقاف الفلاش يدوياً',
          interrupt: true,
        ),
      );
    }
    _notify();
  }

  /// تبديل الفلاش يدوياً للجلسة الحالية (يتجاوز التحكم التلقائي طوال الجلسة).
  Future<void> toggleManualFlash() => setManualFlash(!torchEnabled);

  /// عند مغادرة الواجهة الأمامية (inactive بدون حوار أذونات): إيقاف الكشف والنطق مؤقتاً.
  Future<void> onAppInactive() async {
    if (_disposed || _requestingPermission) return;
    await _pauseForLifecycle(pausePreview: false);
  }

  /// عند تصغير التطبيق أو إخفائه في الخلفية: إيقاف بث الكاميرا، نموذج الكشف المحلي، الفلاش، والنطق فوراً.
  Future<void> onAppPaused() async {
    if (_disposed) return;
    await _pauseForLifecycle(pausePreview: true);
  }

  Future<void> _pauseForLifecycle({required bool pausePreview}) async {
    if (scanning) {
      _wasScanningBeforeBackground = true;
    }
    _pausedByLifecycle = true;
    _isInBackground = true;
    scanning = false;
    _isProcessing = false;
    detections = const [];

    final tasks = <Future<void>>[];
    if (_streaming) {
      _streaming = false;
      final cam = camera;
      if (cam != null) {
        tasks.add(cam.stopImageStream().catchError((Object _) {}));
      }
    }
    tasks.add(_turnTorchOff());
    if (pausePreview) {
      tasks.add(CameraHelper.pausePreviewSafe(camera));
    }
    if (!cameraPermissionDenied && _wasScanningBeforeBackground) {
      statusText = 'تم إيقاف الفحص مؤقتاً في الخلفية';
    }
    tasks.add(_tts.stop());
    _notify();
    await Future.wait<void>(tasks);
  }

  Future<void> _turnTorchOff() async {
    await CameraHelper.setFlashModeSafe(camera, FlashMode.off);
    _autoTorch.resetTorchOff();
  }

  Future<void> _handleAutoTorch(double? luminance) async {
    if (luminance == null ||
        _disposed ||
        !scanning ||
        kIsWeb ||
        !cameraReady) {
      return;
    }
    final FlashMode? desired = _autoTorch.evaluateLuminance(luminance);
    if (desired == null) return;

    final bool ok = await CameraHelper.setFlashModeSafe(camera, desired);
    if (_disposed || !ok) return;

    final bool nowOn = desired == FlashMode.torch;
    _autoTorch.markTorchState(nowOn);
    if (nowOn && !muted && !OfflineVoiceCommandService.instance.isBusy) {
      unawaited(_tts.speak('تم تشغيل الفلاش تلقائياً', interrupt: true));
    }
    _notify();
  }

  Future<void> _onFrame(CameraImage image) async {
    // سياسة أحدث إطار فقط: إسقاط أي إطار وارد أثناء المعالجة أو في الخلفية أو خلال نافذة التهدئة (350ms).
    if (!scanning ||
        _disposed ||
        _isProcessing ||
        cameraPermissionDenied ||
        _isInBackground) {
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastCompletedMs < _frameCooldownMs) return;

    _isProcessing = true;
    try {
      // حساب متوسط سطوع المشهد من قناة Y (أو BGRA) فورياً دون تخزين CameraImage.
      final double? luminance = CameraHelper.estimateLuminance(image);

      final desc = camera?.description;
      final sensorOrientation = desc?.sensorOrientation ?? 90;
      final deviceOrientation =
          camera?.value.deviceOrientation ?? DeviceOrientation.portraitUp;
      final rotation = EdgeVisionService.computeImageRotation(
        sensorOrientation,
        deviceOrientation,
        lensDirection: desc?.lensDirection ?? CameraLensDirection.back,
      );
      final result = await _vision.analyzeCameraImage(image, rotation);
      if (!scanning || _disposed || _isInBackground) return;

      await _handleAutoTorch(luminance);
      if (!scanning || _disposed || _isInBackground) return;

      _apply(result);
    } catch (e) {
      debugPrint('frame failed: $e');
    } finally {
      _lastCompletedMs = DateTime.now().millisecondsSinceEpoch;
      _isProcessing = false;
    }
  }

  void _apply(VisionFrameResult result) {
    if (!scanning || _disposed || cameraPermissionDenied || _isInBackground) {
      return;
    }
    detections = result.detections;
    lastInferenceMs = result.inferenceMs;
    lastWasMock = result.isMock;

    final speech = result.speech;
    if (speech != null) {
      final now = DateTime.now().millisecondsSinceEpoch;
      final isSameWithinCooldown = _lastSpokenAnnouncement == speech &&
          now - _lastSpokenAnnouncementMs < _speechRepeatCooldownMs;
      statusText = speech;

      // لا نقاطع جلسة الاستماع الصوتي الجارية؛ ويستمر اهتزاز الخطر القريب حتى أثناء كتم الصوت.
      if (!isSameWithinCooldown &&
          !OfflineVoiceCommandService.instance.isBusy) {
        _lastSpokenAnnouncement = speech;
        _lastSpokenAnnouncementMs = now;
        if (result.hasDanger) {
          _tts.haptic(HapticKind.danger);
        } else if (!muted) {
          _tts.haptic(HapticKind.warning);
        }
        if (!muted) {
          // interrupt: true يمنع تكديس إعلانات قديمة خلف الإطارات الحية.
          unawaited(_tts.speak(speech, interrupt: true));
        }
      }
    } else if (result.detections.isEmpty) {
      statusText = 'لا أرى عوائق الآن';
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _safeDisposeCamera(
    CameraController? controller, {
    required bool wasStreaming,
  }) async {
    if (controller == null) return;
    await CameraHelper.setFlashModeSafe(controller, FlashMode.off);
    if (wasStreaming) {
      try {
        await controller.stopImageStream();
      } catch (_) {}
    }
    try {
      await controller.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    scanning = false;
    final cam = camera;
    final wasStreaming = _streaming;
    camera = null;
    _streaming = false;
    _autoTorch.resetTorchOff(clearManualOverride: true);
    unawaited(_safeDisposeCamera(cam, wasStreaming: wasStreaming));
    _tts.stop();
    super.dispose();
  }
}

// =============================================================================
// الشاشة
// =============================================================================
class LiveVisionScreen extends StatefulWidget {
  const LiveVisionScreen({
    super.key,
    this.autoStartScan = false,
    this.viewModel,
  });

  static const Key previewContainerKey = Key('live_vision_preview_container');

  /// عند الفتح بالأمر الصوتي (مثل "كشف" أو "أمامي"): يبدأ الفحص المباشر تلقائياً.
  final bool autoStartScan;

  /// يتيح حقن ViewModel مخصص في اختبارات الواجهة فقط.
  final LiveVisionViewModel? viewModel;

  @override
  State<LiveVisionScreen> createState() => _LiveVisionScreenState();
}

class _LiveVisionScreenState extends State<LiveVisionScreen>
    with WidgetsBindingObserver {
  late final LiveVisionViewModel _vm;
  late final bool _ownsViewModel;

  @override
  void initState() {
    super.initState();
    _ownsViewModel = widget.viewModel == null;
    _vm = widget.viewModel ?? LiveVisionViewModel();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initViewModel());
  }

  Future<void> _initViewModel() async {
    await _vm.init(autoStart: widget.autoStartScan);
    if (!mounted ||
        widget.autoStartScan ||
        _vm.cameraPermissionDenied ||
        _vm.cameraUnavailable) {
      return;
    }
    TtsHapticService.instance.speak(
      'استكشاف المحيط. وجّه الكاميرا أمامك ثم اضغط على زر ابدأ الفحص، أو قل: ابدأ.',
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
        unawaited(_vm.onAppInactive());
        break;
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        unawaited(_vm.onAppPaused());
        break;
      case AppLifecycleState.resumed:
        unawaited(_vm.onAppResumed());
        break;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_ownsViewModel) {
      _vm.dispose();
    }
    super.dispose();
  }

  static const List<VoiceGuideItem> _contextualGuideItems = <VoiceGuideItem>[
    VoiceGuideItem(
      phrase: 'ابدأ',
      aliases: <String>['ابدأ الفحص'],
      description: 'بدء الفحص المباشر للعوائق',
      intent: VoiceCommandIntent.exploreStart,
    ),
    VoiceGuideItem(
      phrase: 'أوقف',
      aliases: <String>['أوقف الفحص'],
      description: 'إيقاف الفحص المباشر للعوائق',
      intent: VoiceCommandIntent.exploreStop,
    ),
    VoiceGuideItem(
      phrase: 'شغل الفلاش',
      description: 'تشغيل فلاش الكاميرا يدوياً',
      intent: VoiceCommandIntent.exploreFlashOn,
    ),
    VoiceGuideItem(
      phrase: 'طف الفلاش',
      description: 'إطفاء فلاش الكاميرا يدوياً',
      intent: VoiceCommandIntent.exploreFlashOff,
    ),
    VoiceGuideItem(
      phrase: 'كتم',
      aliases: <String>['كتم الصوت'],
      description: 'كتم صوت تنبيهات الكشف مؤقتاً',
      intent: VoiceCommandIntent.exploreMute,
    ),
    VoiceGuideItem(
      phrase: 'شغل الصوت',
      aliases: <String>['إلغاء الكتم'],
      description: 'إعادة تشغيل النطق الصوتي للعوائق',
      intent: VoiceCommandIntent.exploreUnmute,
    ),
  ];

  Map<VoiceCommandIntent, VoiceCommandCallback> get _voiceHandlers =>
      <VoiceCommandIntent, VoiceCommandCallback>{
        VoiceCommandIntent.navigateExplore: () async {
          if (!_vm.scanning) {
            await _vm.startScan();
          } else {
            await TtsHapticService.instance.speak('الفحص المباشر يعمل الآن.');
          }
        },
        VoiceCommandIntent.exploreStart: () => _vm.startScan(),
        VoiceCommandIntent.exploreStop: () => _vm.stopScan(),
        VoiceCommandIntent.exploreFlashOn: () => _vm.setManualFlash(true),
        VoiceCommandIntent.exploreFlashOff: () => _vm.setManualFlash(false),
        VoiceCommandIntent.exploreMute: () => _vm.setMuted(true),
        VoiceCommandIntent.exploreUnmute: () => _vm.setMuted(false),
        VoiceCommandIntent.aiRepeat: () =>
            TtsHapticService.instance.repeatLast(),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    return VoiceCommandScope(
      screenId: VoiceScreenId.explore,
      screenTitle: 'استكشاف المحيط',
      handlers: _voiceHandlers,
      guideItems: _contextualGuideItems,
      onBeforeLeave: () => _vm.stopScan(announce: false),
      helpText:
          'أنت في استكشاف المحيط. يمكنك أن تقول: ابدأ، أوقف، شغل الفلاش، طف الفلاش، '
          'كتم، شغل الصوت، أو أوامر التنقل مثل المساعد الذكي، العائلة، الإعدادات، رجوع، وتوقف لإيقاف الصوت فوراً.',
      child: ListenableBuilder(
        listenable: _vm,
        builder: (context, _) {
          final flashIcon = _vm.torchEnabled
              ? Icons.flash_on_rounded
              : (_vm.manualFlashOverride
                  ? Icons.flash_off_rounded
                  : Icons.flash_auto_rounded);
          final flashLabel = _vm.torchEnabled
              ? 'إيقاف الفلاش'
              : (_vm.manualFlashOverride
                  ? 'تشغيل الفلاش يدوياً'
                  : 'الفلاش التلقائي مفعّل، اضغط للتبديل يدوياً');

          return Scaffold(
            appBar: AppBar(
              title: const Text('استكشاف المحيط'),
              leading: Semantics(
                button: true,
                label: 'رجوع إلى الشاشة الرئيسية',
                excludeSemantics: true,
                child: IconButton(
                  icon: const Icon(Icons.arrow_back),
                  iconSize: 28,
                  onPressed: () {
                    if (!mounted) return;
                    TtsHapticService.instance.haptic(HapticKind.tap);
                    Navigator.of(context).pop();
                  },
                ),
              ),
              actions: [
                Semantics(
                  button: true,
                  label: _vm.muted ? 'تشغيل صوت التنبيهات' : 'كتم صوت التنبيهات',
                  hint: 'يكتم أو يشغّل نطق العوائق في هذه الشاشة',
                  excludeSemantics: true,
                  child: IconButton(
                    tooltip: _vm.muted ? 'تشغيل الصوت' : 'كتم الصوت',
                    icon: Icon(
                      _vm.muted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      color: _vm.muted ? scheme.error : scheme.onSurface,
                    ),
                    iconSize: 26,
                    onPressed: () {
                      if (!mounted) return;
                      _vm.toggleMuted();
                    },
                  ),
                ),
                Semantics(
                  button: true,
                  label: flashLabel,
                  hint: 'يتحكم في فلاش الكاميرا لهذه الجلسة',
                  excludeSemantics: true,
                  child: IconButton(
                    tooltip: flashLabel,
                    icon: Icon(
                      flashIcon,
                      color: _vm.torchEnabled
                          ? scheme.primary
                          : scheme.onSurface,
                    ),
                    iconSize: 26,
                    onPressed: () {
                      if (!mounted) return;
                      _vm.toggleManualFlash();
                    },
                  ),
                ),
              ],
            ),
            body: SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // شريط حالة الكشف خارج نافذة الكاميرا لإبقاء المعاينة نظيفة تماماً
                    Row(
                      children: [
                        Expanded(
                          child: Align(
                            alignment: AlignmentDirectional.centerStart,
                            child: AiBadge(
                              text: _vm.cameraPermissionDenied
                                  ? LiveVisionViewModel
                                      .cameraPermissionRequiredBadge
                                  : (_vm.scanning
                                      ? EdgeVisionService
                                          .instance.modeDescription
                                      : 'ذكاء اصطناعي يعمل على هاتفك'),
                              icon: _vm.cameraPermissionDenied
                                  ? Icons.no_photography_rounded
                                  : Icons.auto_awesome,
                              isWarning: _vm.cameraPermissionDenied,
                            ),
                          ),
                        ),
                        if (_vm.scanning && !_vm.cameraPermissionDenied) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: scheme.surface,
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: extras.isHighContrast
                                    ? scheme.primary
                                    : scheme.outline,
                                width: extras.interactiveBorderWidth,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_vm.torchEnabled) ...[
                                  Icon(
                                    Icons.flash_on_rounded,
                                    size: 15,
                                    color: scheme.primary,
                                  ),
                                  const SizedBox(width: 4),
                                ],
                                Text(
                                  'فحص مباشر',
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: scheme.onSurface,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),

                    // نافذة الكاميرا الحية الموسّعة — نظيفة تماماً دون أي شارات عائمة فوقها
                    Expanded(child: _PreviewWithBoxes(vm: _vm)),

                    const SizedBox(height: 10),
                    // آخر نتيجة منطوقة بتصميم مدمج يحافظ على اتساع نافذة الكاميرا.
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: extras.isHighContrast
                              ? scheme.primary
                              : scheme.secondary,
                          width: extras.interactiveBorderWidth,
                        ),
                      ),
                      child: Semantics(
                        liveRegion: true,
                        label: 'آخر نتيجة: ${_vm.statusText}',
                        excludeSemantics: true,
                        child: Text(
                          _vm.statusText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontSize: 17,
                          ),
                        ),
                      ),
                    ),

                    const SizedBox(height: 10),
                    // صف التحكم السفلي (≥ 68dp للزر الرئيسي، ≥ 48dp للزر الثانوي)
                    Row(
                      children: [
                        Expanded(
                          flex: 3,
                          child: _DockActionButton(
                            icon: _vm.scanning
                                ? Icons.stop_circle_rounded
                                : Icons.play_circle_rounded,
                            label: _vm.scanning ? 'إيقاف الفحص' : 'ابدأ الفحص',
                            hint: _vm.scanning
                                ? 'يوقف نطق العوائق'
                                : 'يبدأ التعرف على العوائق من حولك وينطقها',
                            background:
                                _vm.scanning ? scheme.error : scheme.primary,
                            foreground: _vm.scanning
                                ? scheme.onError
                                : scheme.onPrimary,
                            borderColor: extras.isHighContrast
                                ? scheme.onSurface
                                : null,
                            onPressed: () {
                              if (!mounted) return;
                              _vm.toggleScan();
                            },
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: _DockActionButton(
                            icon: Icons.replay_rounded,
                            label: 'كرر النطق',
                            hint: 'يعيد آخر جملة قالها التطبيق',
                            background: scheme.surface,
                            foreground: scheme.onSurface,
                            borderColor: extras.isHighContrast
                                ? scheme.primary
                                : scheme.secondary,
                            onPressed: () {
                              if (!mounted) return;
                              TtsHapticService.instance.haptic(HapticKind.tap);
                              TtsHapticService.instance.repeatLast();
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _DockActionButton extends StatelessWidget {
  const _DockActionButton({
    required this.icon,
    required this.label,
    required this.hint,
    required this.background,
    required this.foreground,
    required this.onPressed,
    this.borderColor,
  });

  final IconData icon;
  final String label;
  final String hint;
  final Color background;
  final Color foreground;
  final Color? borderColor;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final extras = BasiraThemeExtras.of(context);
    final radius = BorderRadius.circular(18);
    final effectiveBorder = borderColor ?? background;
    final borderWidth =
        extras.isHighContrast ? 2.0 : (borderColor != null ? 1.75 : 1.0);

    return Semantics(
      button: true,
      label: label,
      hint: hint,
      excludeSemantics: true,
      onTap: onPressed,
      child: Material(
        color: background,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: effectiveBorder, width: borderWidth),
        ),
        child: InkWell(
          borderRadius: radius,
          onTap: onPressed,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 68),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, size: 26, color: foreground),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 17.5,
                        fontWeight: FontWeight.w800,
                        color: foreground,
                      ),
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

// =============================================================================
// المعاينة + رسم المربعات (ملء النافذة بتناسب طولي صحيح ودقة محاذاة كاملة)
// =============================================================================
class _PreviewWithBoxes extends StatelessWidget {
  const _PreviewWithBoxes({required this.vm});

  final LiveVisionViewModel vm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    if (vm.cameraPermissionDenied) {
      return ClipRRect(
        key: LiveVisionScreen.previewContainerKey,
        borderRadius: BorderRadius.circular(AppConstants.radius),
        child: PermissionGuardPanel(
          icon: Icons.no_photography_rounded,
          title: LiveVisionViewModel.cameraPermissionDeniedTitle,
          subtitle: LiveVisionViewModel.cameraPermissionDeniedSubtitle,
          secondaryHint: vm.cameraPermissionPermanentlyDenied
              ? 'سيتم فتح إعدادات التطبيق لتفعيل إذن الكاميرا.'
              : null,
          actionLabel: 'تفعيل إذن الكاميرا',
          actionIcon: vm.cameraPermissionPermanentlyDenied
              ? Icons.settings_rounded
              : Icons.videocam_rounded,
          actionHint: vm.cameraPermissionPermanentlyDenied
              ? 'يفتح إعدادات التطبيق لتفعيل إذن الكاميرا'
              : 'يطلب منح إذن الكاميرا لبدء استكشاف المحيط',
          onAction: vm.requestPermissionOrOpenSettings,
        ),
      );
    }

    final overlay = CustomPaint(
      painter: _BoxesPainter(
        vm.detections,
        primaryColor: extras.detectionPrimary,
        secondaryColor: extras.detectionSecondary,
        labelTextColor: extras.onDetectionLabel,
      ),
      child: const SizedBox.expand(),
    );

    final Widget inner;
    if (vm.cameraReady) {
      // ملء نافذة المعاينة من الحافة إلى الحافة مع نسبة الطول الحقيقية ومحاذاة مربعات YOLO.
      inner = LayoutBuilder(
        builder: (context, constraints) {
          final double ar = CameraHelper.portraitAspectRatio(vm.camera!);
          final double baseW =
              constraints.maxWidth.isFinite && constraints.maxWidth > 0
                  ? constraints.maxWidth
                  : 360.0;
          final double baseH = baseW / ar;
          return ClipRect(
            child: FittedBox(
              fit: BoxFit.cover,
              alignment: Alignment.center,
              child: SizedBox(
                width: baseW,
                height: baseH,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    CameraPreview(vm.camera!),
                    overlay,
                  ],
                ),
              ),
            ),
          );
        },
      );
    } else {
      inner = Container(
        color: scheme.surface,
        alignment: Alignment.center,
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.videocam_off_rounded,
              size: 56,
              color: extras.subtleText,
            ),
            const SizedBox(height: 10),
            Text(
              vm.cameraUnavailable
                  ? 'الكاميرا غير متاحة على هذا الجهاز حالياً'
                  : 'جارٍ تجهيز الكاميرا…',
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 16.5,
                fontWeight: FontWeight.w700,
                color: scheme.onSurface,
              ),
            ),
          ],
        ),
      );
    }

    return Semantics(
      label: 'معاينة الكاميرا الحية مع مربعات الأجسام المكتشفة',
      excludeSemantics: true,
      child: ClipRRect(
        key: LiveVisionScreen.previewContainerKey,
        borderRadius: BorderRadius.circular(AppConstants.radius),
        child: Container(
          color: Colors.black,
          child: SizedBox.expand(child: inner),
        ),
      ),
    );
  }
}

class _BoxesPainter extends CustomPainter {
  _BoxesPainter(
    this.detections, {
    required this.primaryColor,
    required this.secondaryColor,
    required this.labelTextColor,
  });

  final List<Detection> detections;
  final Color primaryColor;
  final Color secondaryColor;
  final Color labelTextColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (detections.isEmpty) return;

    // الأكبر مساحة (الأقرب) بلون الهوية الأساسي، والبقية باللون الثانوي.
    final sorted = List<Detection>.from(detections)
      ..sort((a, b) => b.areaRatio.compareTo(a.areaRatio));

    for (var i = 0; i < sorted.length; i++) {
      final d = sorted[i];
      final color = i == 0 ? primaryColor : secondaryColor;
      final rect = Rect.fromLTRB(
        d.left * size.width,
        d.top * size.height,
        d.right * size.width,
        d.bottom * size.height,
      );
      canvas.drawRect(
        rect,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4,
      );

      final tp = TextPainter(
        text: TextSpan(
          text:
              '${d.arabicLabel} ${(d.confidence * 100).round()}% ${d.direction.short}',
          style: TextStyle(
            color: labelTextColor,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.rtl,
      )..layout(maxWidth: size.width);

      final labelTop =
          (rect.top - tp.height - 6).clamp(0.0, size.height).toDouble();
      final labelLeft = rect.left
          .clamp(0.0, math.max(0.0, size.width - tp.width - 12))
          .toDouble();
      canvas.drawRect(
        Rect.fromLTWH(labelLeft, labelTop, tp.width + 12, tp.height + 6),
        Paint()..color = color,
      );
      tp.paint(canvas, Offset(labelLeft + 6, labelTop + 3));
    }
  }

  @override
  bool shouldRepaint(covariant _BoxesPainter oldDelegate) =>
      oldDelegate.detections != detections ||
      oldDelegate.primaryColor != primaryColor ||
      oldDelegate.secondaryColor != secondaryColor ||
      oldDelegate.labelTextColor != labelTextColor;
}
