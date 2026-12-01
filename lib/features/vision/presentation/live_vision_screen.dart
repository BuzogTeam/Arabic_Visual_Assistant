import 'dart:async';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/camera_helper.dart';
import '../../../core/services/edge_vision_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';

// =============================================================================
// ViewModel (MVVM)
// =============================================================================
class LiveVisionViewModel extends ChangeNotifier {
  final EdgeVisionService _vision = EdgeVisionService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  CameraController? camera;
  bool scanning = false;
  bool _busy = false;
  bool _disposed = false;
  bool _streaming = false;
  int _lastFrameMs = 0;
  Timer? _mockTimer;

  List<Detection> detections = const [];
  String statusText = 'اضغط "ابدأ الفحص" لاستكشاف ما حولك';
  int lastInferenceMs = 0;
  bool lastWasMock = true;

  bool get cameraReady => camera != null && camera!.value.isInitialized;

  Future<void> init() async {
    final granted = await CameraHelper.ensureCameraPermission();
    if (!granted) {
      statusText = 'إذن الكاميرا غير ممنوح. سيعمل الاستكشاف بوضع المحاكاة فقط.';
      _tts.speak('إذن الكاميرا غير ممنوح. سأعمل بوضع المحاكاة.');
      _notify();
      return;
    }
    camera = await CameraHelper.openBackCamera(preset: ResolutionPreset.medium);
    if (camera == null) {
      statusText = 'لا توجد كاميرا متاحة. سيعمل الاستكشاف بوضع المحاكاة.';
    }
    _notify();
  }

  Future<void> toggleScan() async {
    if (scanning) {
      await stopScan();
    } else {
      await startScan();
    }
  }

  Future<void> startScan() async {
    _vision.resetSession();
    scanning = true;
    detections = const [];
    statusText = 'جارٍ الفحص… ${_vision.modeDescription}';
    _notify();
    _tts.haptic(HapticKind.success);
    _tts.speak('بدأ الفحص');

    if (cameraReady) {
      try {
        _streaming = true;
        await camera!.startImageStream(_onFrame);
      } catch (e) {
        debugPrint('startImageStream failed: $e');
        _streaming = false;
        _startMockTimer();
      }
    } else {
      // لا كاميرا: العرض التجريبي يعمل بمؤقت (مفيد للمحاكي وللجنة التحكيم).
      _startMockTimer();
    }
  }

  void _startMockTimer() {
    _mockTimer?.cancel();
    _mockTimer = Timer.periodic(
      const Duration(milliseconds: AppConstants.frameIntervalMs),
      (_) => _apply(_vision.analyzeMockFrame()),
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
    detections = const [];
    statusText = 'تم إيقاف الفحص';
    _notify();
    if (announce) {
      _tts.haptic(HapticKind.tap);
      _tts.speak('تم إيقاف الفحص');
    }
  }

  Future<void> _onFrame(CameraImage image) async {
    final now = DateTime.now().millisecondsSinceEpoch;
    // 3 إطارات/ثانية فقط لتوفير البطارية.
    if (_busy || now - _lastFrameMs < AppConstants.frameIntervalMs) return;
    _busy = true;
    _lastFrameMs = now;
    try {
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
      _apply(result);
    } catch (e) {
      debugPrint('frame failed: $e');
    } finally {
      _busy = false;
    }
  }

  void _apply(VisionFrameResult result) {
    if (!scanning || _disposed) return;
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
      _tts.speak(result.speech!);
    } else if (result.detections.isEmpty) {
      statusText = 'لا أرى عوائق الآن';
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _mockTimer?.cancel();
    if (_streaming) {
      try {
        camera?.stopImageStream();
      } catch (_) {}
    }
    camera?.dispose();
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

class _LiveVisionScreenState extends State<LiveVisionScreen> {
  final LiveVisionViewModel _vm = LiveVisionViewModel();

  @override
  void initState() {
    super.initState();
    _vm.init();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      TtsHapticService.instance.speak(
        'استكشاف المحيط. وجّه الكاميرا أمامك ثم اضغط على زر ابدأ الفحص.',
      );
    });
  }

  @override
  void dispose() {
    _vm.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('استكشاف المحيط'),
            leading: Semantics(
              button: true,
              label: 'رجوع إلى الشاشة الرئيسية',
              excludeSemantics: true,
              child: IconButton(
                icon: const Icon(Icons.arrow_forward),
                iconSize: 32,
                onPressed: () {
                  TtsHapticService.instance.haptic(HapticKind.tap);
                  Navigator.of(context).pop();
                },
              ),
            ),
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppConstants.screenPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AiBadge(
                    text: _vm.scanning
                        ? EdgeVisionService.instance.modeDescription
                        : 'ذكاء اصطناعي يعمل على هاتفك',
                  ),
                  const SizedBox(height: AppConstants.spacing),
                  Expanded(child: _PreviewWithBoxes(vm: _vm)),
                  const SizedBox(height: AppConstants.spacing),
                  // آخر نتيجة منطوقة (للضعاف البصر والتحكيم).
                  InfoCard(
                    borderColor: AppColors.sky,
                    child: Semantics(
                      label: 'آخر نتيجة: ${_vm.statusText}',
                      excludeSemantics: true,
                      child: Text(
                        _vm.statusText,
                        textAlign: TextAlign.center,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppConstants.spacing),
                  BigActionButton(
                    icon: _vm.scanning ? Icons.stop_circle : Icons.play_circle,
                    label: _vm.scanning ? 'إيقاف الفحص' : 'ابدأ الفحص',
                    hint: _vm.scanning
                        ? 'يوقف نطق العوائق'
                        : 'يبدأ التعرف على العوائق من حولك وينطقها',
                    background:
                        _vm.scanning ? AppColors.danger : AppColors.yellow,
                    speakOnPress: '', // الـ ViewModel ينطق بنفسه
                    onPressed: _vm.toggleScan,
                  ),
                  const SizedBox(height: AppConstants.spacing),
                  BigActionButton(
                    icon: Icons.replay,
                    label: 'كرر آخر نطق',
                    hint: 'يعيد آخر جملة قالها التطبيق',
                    background: AppColors.surfaceHigh,
                    foreground: AppColors.sky,
                    borderColor: AppColors.sky,
                    speakOnPress: '',
                    onPressed: TtsHapticService.instance.repeatLast,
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

// =============================================================================
// المعاينة + رسم المربعات (للتجربة والتحكيم)
// =============================================================================
class _PreviewWithBoxes extends StatelessWidget {
  const _PreviewWithBoxes({required this.vm});

  final LiveVisionViewModel vm;

  @override
  Widget build(BuildContext context) {
    final overlay = CustomPaint(
      painter: _BoxesPainter(vm.detections),
      child: const SizedBox.expand(),
    );

    final Widget inner;
    if (vm.cameraReady) {
      // معاينة بنسبة الكاميرا الحقيقية (طولية) ليتطابق رسم المربعات مع الصورة.
      inner = Center(
        child: AspectRatio(
          aspectRatio: 1 / vm.camera!.value.aspectRatio,
          child: Stack(
            fit: StackFit.expand,
            children: [CameraPreview(vm.camera!), overlay],
          ),
        ),
      );
    } else {
      inner = Stack(
        fit: StackFit.expand,
        children: [
          Container(
            color: AppColors.surface,
            alignment: Alignment.center,
            child: const Icon(Icons.videocam_off,
                size: 64, color: AppColors.textSecondary),
          ),
          overlay,
        ],
      );
    }

    return Semantics(
      label: 'معاينة الكاميرا مع مربعات الأجسام المكتشفة',
      excludeSemantics: true,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppConstants.radius),
        child: Container(
          color: Colors.black,
          child: Stack(
            fit: StackFit.expand,
            children: [
              inner,
              if (vm.scanning)
                Positioned(
                  top: 8,
                  left: 8,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    color: AppColors.background,
                    child: Text(
                      '${vm.lastWasMock ? "محاكاة" : "حقيقي"} · ${vm.lastInferenceMs} ms',
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.yellow,
                      ),
                    ),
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
  _BoxesPainter(this.detections);

  final List<Detection> detections;

  @override
  void paint(Canvas canvas, Size size) {
    if (detections.isEmpty) return;

    // الأكبر مساحة (الأقرب) بالأصفر، والبقية بالسماوي.
    final sorted = List<Detection>.from(detections)
      ..sort((a, b) => b.areaRatio.compareTo(a.areaRatio));

    for (var i = 0; i < sorted.length; i++) {
      final d = sorted[i];
      final color = i == 0 ? AppColors.yellow : AppColors.sky;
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
          style: const TextStyle(
            color: AppColors.onAccent,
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
      oldDelegate.detections != detections;
}
