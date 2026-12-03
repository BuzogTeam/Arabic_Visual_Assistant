import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/camera_helper.dart';
import '../../../core/services/edge_vision_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../theme/app_theme.dart';

// =============================================================================
// ViewModel (MVVM)
// =============================================================================
class LiveVisionViewModel extends ChangeNotifier {
  final EdgeVisionService _vision = EdgeVisionService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;
  final ImagePicker _imagePicker = ImagePicker();
  final AutoTorchController _autoTorch = AutoTorchController();

  static const int _frameCooldownMs = 350;

  CameraController? camera;
  Uint8List? _selectedImageBytes;
  bool scanning = false;
  bool _isProcessing = false;
  bool _disposed = false;
  bool _streaming = false;
  bool _wasScanningBeforeImage = false;
  int _lastCompletedMs = 0;
  Timer? _mockTimer;

  List<Detection> detections = const [];
  String statusText = 'اضغط "ابدأ الفحص" لاستكشاف ما حولك';
  int lastInferenceMs = 0;
  bool lastWasMock = true;

  bool get cameraReady => camera != null && camera!.value.isInitialized;
  Uint8List? get selectedImageBytes => _selectedImageBytes;
  bool get hasSelectedImage => _selectedImageBytes != null;
  bool get torchEnabled => _autoTorch.torchOn;
  bool get manualFlashOverride => _autoTorch.manualOverride;

  Future<void> init() async {
    final granted = await CameraHelper.ensureCameraPermission();
    if (_disposed) return;
    if (!granted) {
      statusText = 'إذن الكاميرا غير ممنوح. سيعمل الاستكشاف بوضع المحاكاة فقط.';
      _tts.speak('إذن الكاميرا غير ممنوح. سأعمل بوضع المحاكاة.');
      _notify();
      return;
    }
    final openedCamera =
        await CameraHelper.openBackCamera(preset: ResolutionPreset.medium);
    if (_disposed) {
      await _safeDisposeCamera(openedCamera, wasStreaming: false);
      return;
    }
    camera = openedCamera;
    if (camera == null) {
      statusText = 'لا توجد كاميرا متاحة. سيعمل الاستكشاف بوضع المحاكاة.';
    }
    _notify();
  }

  Future<void> toggleScan() async {
    if (hasSelectedImage) {
      await returnToCamera(resumeScan: true);
      return;
    }
    if (scanning) {
      await stopScan();
    } else {
      await startScan();
    }
  }

  Future<void> startScan() async {
    if (_disposed) return;
    if (hasSelectedImage) {
      _selectedImageBytes = null;
      await CameraHelper.resumePreviewSafe(camera);
    }
    _mockTimer?.cancel();
    _mockTimer = null;
    _vision.resetSession();
    _lastCompletedMs = 0;
    scanning = true;
    detections = const [];
    statusText = 'جارٍ الفحص… ${_vision.modeDescription}';
    _notify();
    _tts.haptic(HapticKind.success);
    _tts.speak('بدأ الفحص');

    if (cameraReady) {
      if (_streaming) return;
      try {
        _streaming = true;
        await camera!.startImageStream(_onFrame);
        if (_disposed || !scanning || hasSelectedImage) {
          try {
            await camera?.stopImageStream();
          } catch (_) {}
          _streaming = false;
        }
      } catch (e) {
        debugPrint('startImageStream failed: $e');
        _streaming = false;
        if (scanning && !_disposed && !hasSelectedImage) {
          _startMockTimer();
        }
      }
    } else {
      // لا كاميرا: العرض التجريبي يعمل بمؤقت (مفيد للمحاكي وللجنة التحكيم).
      _startMockTimer();
    }
  }

  void _startMockTimer() {
    _mockTimer?.cancel();
    _mockTimer = Timer.periodic(
      const Duration(milliseconds: _frameCooldownMs),
      (_) {
        if (!scanning || _disposed || _isProcessing || hasSelectedImage) return;
        final now = DateTime.now().millisecondsSinceEpoch;
        if (now - _lastCompletedMs < _frameCooldownMs) return;
        _isProcessing = true;
        try {
          _apply(_vision.analyzeMockFrame());
        } catch (e) {
          debugPrint('mock frame failed: $e');
        } finally {
          _lastCompletedMs = DateTime.now().millisecondsSinceEpoch;
          _isProcessing = false;
        }
      },
    );
  }

  Future<void> stopScan({bool announce = true}) async {
    scanning = false;
    _mockTimer?.cancel();
    _mockTimer = null;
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
    statusText = 'تم إيقاف الفحص';
    _notify();
    if (announce) {
      _tts.haptic(HapticKind.tap);
      _tts.speak('تم إيقاف الفحص');
    } else {
      _tts.stop();
    }
  }

  /// تبديل الفلاش يدوياً للجلسة الحالية (يتجاوز التحكم التلقائي طوال الجلسة).
  Future<void> toggleManualFlash() async {
    if (_disposed) return;
    if (kIsWeb || !cameraReady) {
      _tts.feedback('الفلاش غير متاح على هذا الجهاز.', kind: HapticKind.warning);
      return;
    }
    final bool nextOn = !torchEnabled;
    final bool ok = await CameraHelper.setFlashModeSafe(
      camera,
      nextOn ? FlashMode.torch : FlashMode.off,
    );
    if (_disposed) return;
    if (!ok) {
      _tts.feedback('تعذر التحكم في الفلاش على هذا الجهاز.',
          kind: HapticKind.warning);
      return;
    }
    _autoTorch.markTorchState(nextOn, manualOverride: true);
    _tts.haptic(HapticKind.tap);
    unawaited(
      _tts.speak(
        nextOn ? 'تم تشغيل الفلاش يدوياً' : 'تم إيقاف الفلاش يدوياً',
        interrupt: true,
      ),
    );
    _notify();
  }

  /// اختيار/رفع صورة لعرضها مكان معاينة الكاميرا مع إيقاف معالجة الإطارات الحية مؤقتاً.
  Future<void> pickImageFromGallery() async {
    if (_disposed) return;
    try {
      final XFile? picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
      );
      if (picked == null || _disposed) return;
      final Uint8List bytes = await picked.readAsBytes();
      if (_disposed || bytes.isEmpty) return;

      _wasScanningBeforeImage = scanning;
      scanning = false;
      _mockTimer?.cancel();
      _mockTimer = null;
      if (_streaming) {
        try {
          await camera?.stopImageStream();
        } catch (_) {}
        _streaming = false;
      }
      await _turnTorchOff();
      await CameraHelper.pausePreviewSafe(camera);
      if (_disposed) return;

      _selectedImageBytes = bytes;
      detections = const [];
      statusText = 'تم عرض الصورة المختارة. اضغط "العودة للكاميرا" للاستئناف.';
      _notify();
      _tts.feedback(
        'تم عرض الصورة المختارة. اضغط العودة للكاميرا لاستئناف الكاميرا المباشرة.',
        kind: HapticKind.success,
      );
    } catch (e) {
      debugPrint('LiveVision pickImageFromGallery failed: $e');
      _tts.feedback('تعذر اختيار الصورة من المعرض.', kind: HapticKind.warning);
    }
  }

  /// مسح الصورة المختارة واستئناف معاينة الكاميرا المباشرة.
  Future<void> returnToCamera({bool? resumeScan}) async {
    if (_disposed) return;
    final bool shouldResumeScan = resumeScan ?? _wasScanningBeforeImage;
    _wasScanningBeforeImage = false;
    _selectedImageBytes = null;
    detections = const [];
    statusText = 'تمت العودة إلى الكاميرا المباشرة';
    await CameraHelper.resumePreviewSafe(camera);
    if (_disposed) return;
    _notify();

    if (shouldResumeScan) {
      await startScan();
    } else {
      _tts.haptic(HapticKind.tap);
      unawaited(_tts.speak('تمت العودة إلى الكاميرا المباشرة', interrupt: true));
    }
  }

  /// عند إيقاف التطبيق مؤقتاً في الخلفية: إطفاء الفلاش دائماً لحماية البطارية والخصوصية.
  Future<void> onAppPaused() async {
    if (_disposed) return;
    await _turnTorchOff();
    _notify();
  }

  Future<void> _turnTorchOff() async {
    await CameraHelper.setFlashModeSafe(camera, FlashMode.off);
    _autoTorch.resetTorchOff();
  }

  Future<void> _handleAutoTorch(double? luminance) async {
    if (luminance == null ||
        _disposed ||
        !scanning ||
        hasSelectedImage ||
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
    if (nowOn) {
      unawaited(_tts.speak('تم تشغيل الفلاش تلقائياً', interrupt: true));
    }
    _notify();
  }

  Future<void> _onFrame(CameraImage image) async {
    // سياسة أحدث إطار فقط: إسقاط أي إطار وارد أثناء المعالجة أو خلال نافذة التهدئة (350ms).
    if (!scanning || _disposed || _isProcessing || hasSelectedImage) return;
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
      if (!scanning || _disposed || hasSelectedImage) return;

      await _handleAutoTorch(luminance);
      if (!scanning || _disposed || hasSelectedImage) return;

      _apply(result);
    } catch (e) {
      debugPrint('frame failed: $e');
    } finally {
      _lastCompletedMs = DateTime.now().millisecondsSinceEpoch;
      _isProcessing = false;
    }
  }

  void _apply(VisionFrameResult result) {
    if (!scanning || _disposed || hasSelectedImage) return;
    detections = result.detections;
    lastInferenceMs = result.inferenceMs;
    lastWasMock = result.isMock;

    if (result.speech != null) {
      statusText = result.speech!;
      if (result.hasDanger) {
        _tts.haptic(HapticKind.danger);
      } else {
        _tts.haptic(HapticKind.warning);
      }
      // interrupt: true يمنع تكديس إعلانات قديمة خلف الإطارات الحية.
      unawaited(_tts.speak(result.speech!, interrupt: true));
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
    _mockTimer?.cancel();
    _mockTimer = null;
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
  const LiveVisionScreen({super.key});

  @override
  State<LiveVisionScreen> createState() => _LiveVisionScreenState();
}

class _LiveVisionScreenState extends State<LiveVisionScreen>
    with WidgetsBindingObserver {
  final LiveVisionViewModel _vm = LiveVisionViewModel();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _vm.init();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      TtsHapticService.instance.speak(
        'استكشاف المحيط. وجّه الكاميرا أمامك ثم اضغط على زر ابدأ الفحص.',
      );
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      unawaited(_vm.onAppPaused());
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    return ListenableBuilder(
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
                  onPressed: _vm.hasSelectedImage
                      ? null
                      : () {
                          if (!mounted) return;
                          _vm.toggleManualFlash();
                        },
                ),
              ),
              Semantics(
                button: true,
                label: 'اختيار صورة من المعرض',
                hint: 'يعرض صورة محفوظة مكان الكاميرا ويوقف البث الحي مؤقتاً',
                excludeSemantics: true,
                child: IconButton(
                  tooltip: 'اختيار صورة من المعرض',
                  icon: const Icon(Icons.photo_library_rounded),
                  iconSize: 26,
                  onPressed: () {
                    if (!mounted) return;
                    _vm.pickImageFromGallery();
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
                  // نافذة الكاميرا الموسّعة (~70-75% من ارتفاع الشاشة)
                  Expanded(child: _PreviewWithBoxes(vm: _vm)),

                  if (_vm.hasSelectedImage) ...[
                    const SizedBox(height: 10),
                    _ReturnToCameraButton(
                      onPressed: () {
                        if (!mounted) return;
                        _vm.returnToCamera();
                      },
                    ),
                  ],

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
                          foreground:
                              _vm.scanning ? scheme.onError : scheme.onPrimary,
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
    );
  }
}

class _ReturnToCameraButton extends StatelessWidget {
  const _ReturnToCameraButton({required this.onPressed});

  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final extras = BasiraThemeExtras.of(context);
    return Semantics(
      button: true,
      label: 'العودة للكاميرا',
      hint: 'يغلق الصورة المختارة ويعيد تشغيل معاينة الكاميرا المباشرة',
      excludeSemantics: true,
      onTap: onPressed,
      child: SizedBox(
        width: double.infinity,
        child: ElevatedButton.icon(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(double.infinity, 52),
            backgroundColor: scheme.secondary,
            foregroundColor: scheme.onSecondary,
            side: extras.isHighContrast
                ? BorderSide(color: scheme.primary, width: 2)
                : null,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
          ),
          onPressed: onPressed,
          icon: const Icon(Icons.videocam_rounded, size: 24),
          label: const Text(
            'العودة للكاميرا',
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
        ),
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
    if (vm.selectedImageBytes != null) {
      // عرض الصورة المرفوعة كاملة بـ BoxFit.contain حتى لا تُقص الحواف أو النصوص.
      inner = Container(
        color: Colors.black,
        alignment: Alignment.center,
        child: Image.memory(
          vm.selectedImageBytes!,
          fit: BoxFit.contain,
          gaplessPlayback: true,
        ),
      );
    } else if (vm.cameraReady) {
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
      inner = Stack(
        fit: StackFit.expand,
        children: [
          Container(
            color: scheme.surface,
            alignment: Alignment.center,
            child: Icon(
              Icons.videocam_off,
              size: 64,
              color: extras.subtleText,
            ),
          ),
          overlay,
        ],
      );
    }

    return Semantics(
      label: vm.hasSelectedImage
          ? 'معاينة الصورة المختارة'
          : 'معاينة الكاميرا مع مربعات الأجسام المكتشفة',
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppConstants.radius),
        child: Container(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              inner,
              // شارة وضع الاستكشاف العلوية المدمجة داخل نافذة المعاينة
              Positioned(
                top: 10,
                right: 10,
                left: 10,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Flexible(
                      child: AiBadge(
                        text: vm.hasSelectedImage
                            ? 'صورة مختارة · البث متوقف'
                            : vm.scanning
                                ? EdgeVisionService.instance.modeDescription
                                : 'ذكاء اصطناعي يعمل على هاتفك',
                        icon: vm.hasSelectedImage
                            ? Icons.image_rounded
                            : Icons.auto_awesome,
                      ),
                    ),
                    if (vm.scanning && !vm.hasSelectedImage) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: scheme.surface.withValues(alpha: 0.90),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(
                            color: extras.isHighContrast
                                ? scheme.primary
                                : scheme.outline,
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (vm.torchEnabled) ...[
                              Icon(
                                Icons.flash_on_rounded,
                                size: 15,
                                color: scheme.primary,
                              ),
                              const SizedBox(width: 4),
                            ],
                            Text(
                              '${vm.lastWasMock ? "محاكاة" : "حقيقي"} · ${vm.lastInferenceMs} ms',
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
              ),
            ],
          ),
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
