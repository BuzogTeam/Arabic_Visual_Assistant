import 'dart:math' as math;
// import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../constants/app_constants.dart';
import 'app_settings.dart';
import 'tflite_edge_runner.dart';

// =============================================================================
// نماذج البيانات
// =============================================================================

enum ObjectDirection { left, center, right }

extension ObjectDirectionArabic on ObjectDirection {
  /// عبارة النطق: "على يمينك" / "أمامك" / "على يسارك".
  String get spoken {
    switch (this) {
      case ObjectDirection.left:
        return 'على يسارك';
      case ObjectDirection.center:
        return 'أمامك';
      case ObjectDirection.right:
        return 'على يمينك';
    }
  }

  /// كلمة مختصرة للعرض على الشاشة: يسار / أمامك / يمين.
  String get short {
    switch (this) {
      case ObjectDirection.left:
        return 'يسار';
      case ObjectDirection.center:
        return 'أمامك';
      case ObjectDirection.right:
        return 'يمين';
    }
  }
}

/// جسم مكتشف. الإحداثيات نسبية (0..1) بالنسبة للصورة الأصلية بعد التدوير لتكون مستقيمة.
class Detection {
  const Detection({
    required this.label,
    required this.classId,
    required this.confidence,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final String label; // الاسم كما في labels.txt
  final int classId;
  final double confidence;
  final double left;
  final double top;
  final double right;
  final double bottom;

  String get arabicLabel => AppConstants.arabicLabelFor(label);
  double get centerX => (left + right) / 2;

  /// المساحة النسبية من الإطار (كلما زادت كان الجسم أقرب).
  double get areaRatio =>
      ((right - left) * (bottom - top)).clamp(0.0, 1.0).toDouble();

  ObjectDirection get direction {
    final cx = centerX;
    if (cx < AppConstants.leftBoundary) return ObjectDirection.left;
    if (cx > AppConstants.rightBoundary) return ObjectDirection.right;
    return ObjectDirection.center;
  }

  bool get isVeryClose => areaRatio >= AppConstants.veryCloseAreaRatio;
}

/// نتيجة معالجة إطار واحد.
class VisionFrameResult {
  const VisionFrameResult({
    required this.detections,
    required this.speech,
    required this.inferenceMs,
    required this.isMock,
    this.hasDanger = false,
  });

  final List<Detection> detections;

  /// الجملة التي يجب نطقها الآن (null = لا نطق في هذا الإطار).
  final String? speech;
  final int inferenceMs;
  final bool isMock;

  /// true إذا ظهر جسم قريب جداً (لاهتزاز التحذير).
  final bool hasDanger;
}

/// نتيجة المعالجة المسبقة: المصفوفة + معلومات Letterbox لإعادة الإحداثيات للصورة الأصلية.
class PreprocessResult {
  const PreprocessResult({
    required this.tensor,
    required this.scale,
    required this.padX,
    required this.padY,
    required this.uprightWidth,
    required this.uprightHeight,
  });

  /// Float32 بترتيب NCHW طوله 3 × 320 × 320 (قيم 0..1، RGB).
  final Float32List tensor;
  final double scale;
  final int padX;
  final int padY;
  final int uprightWidth;
  final int uprightHeight;
}

// =============================================================================
// واجهة محرك الاستدلال (للربط مع tflite_flutter / litert لاحقاً)
// =============================================================================

/// عقد بسيط بين الخدمة والمحرك الحقيقي.
/// يستقبل المصفوفة المسطحة [3×320×320] ويعيد الخرج المسطح بترتيب القنوات أولاً
/// [84 × 2100] أي: out[c * 2100 + i].
abstract class EdgeInferenceRunner {
  Future<Float32List> run(Float32List input);
  void dispose();
}

// =============================================================================
// منطق النطق الذكي
// =============================================================================

/// قواعد النطق:
///  1) أكبر 3 أجسام فقط (بحسب المساحة النسبية).
///  2) الجسم يجب أن يثبت في إطارين متتاليين.
///  3) لا تكرار لنفس العنصر قبل 3.5 ثانية (تهدئة النطق لمنع الإزعاج).
class SmartSpeechGate {
  Set<String> _previousLabels = <String>{};
  final Map<String, int> _lastSpokenMs = <String, int>{};

  void reset() {
    _previousLabels = <String>{};
    _lastSpokenMs.clear();
  }

  String? evaluate(List<Detection> detections, {int? nowMs}) {
    final now = nowMs ?? DateTime.now().millisecondsSinceEpoch;

    final sorted = List<Detection>.from(detections)
      ..sort((a, b) => b.areaRatio.compareTo(a.areaRatio));

    // أخذ أقرب نسخة واحدة فقط لكل فئة مكتشفة في نفس الإطار حتى لا يتكرر اسم العنصر.
    final seenInFrame = <String>{};
    final top = <Detection>[];
    for (final d in sorted) {
      if (seenInFrame.add(d.label)) {
        top.add(d);
        if (top.length >= AppConstants.maxObjectsToSpeak) break;
      }
    }

    // ثبات الجسم: كان موجوداً (بنفس الفئة) في الإطار السابق.
    final stable = top.where((d) => _previousLabels.contains(d.label)).toList();
    _previousLabels = detections.map((d) => d.label).toSet();

    // منع تكرار نطق نفس العنصر قبل انقضاء مدة التهدئة (3.5 ثانية).
    final fresh = stable.where((d) {
      final last = _lastSpokenMs[d.label];
      return last == null || now - last >= AppConstants.repeatCooldownMs;
    }).toList();

    if (fresh.isEmpty) return null;

    for (final d in fresh) {
      _lastSpokenMs[d.label] = now;
    }

    return fresh.map((d) {
      final near = d.isVeryClose ? ' قريب جداً' : '';
      return '${d.arabicLabel}$near ${d.direction.spoken}';
    }).join('، ');
  }
}

// =============================================================================
// الخدمة الرئيسية
// =============================================================================

class EdgeVisionService {
  EdgeVisionService._();
  static final EdgeVisionService instance = EdgeVisionService._();

  final SmartSpeechGate _gate = SmartSpeechGate();

  /// أسماء الفئات (من labels.txt إن وُجد، وإلا قائمة COCO الافتراضية).
  List<String> labels = AppConstants.cocoLabels;

  bool modelAssetFound = false;
  bool labelsAssetFound = false;

  /// المحرك الحقيقي. يبقى null حتى يفعّله عضو الذكاء الاصطناعي (انظر TODO أسفل الملف).
  EdgeInferenceRunner? _runner;

  int _mockTick = 0;

  bool get realInferenceReady => _runner != null;

  /// هل نستخدم المحاكاة الآن؟ (إعداد المستخدم أو عدم جاهزية النموذج).
  bool get usingMock => AppSettings.instance.mockMode || !realInferenceReady;

  /// وصف الحالة لعرضه في الواجهة.
  String get modeDescription {
    if (!AppSettings.instance.mockMode && !realInferenceReady) {
      return 'النموذج غير مربوط بعد، يعمل وضع المحاكاة';
    }
    return usingMock
        ? 'وضع المحاكاة (تجريبي)'
        : 'ذكاء اصطناعي محلي بدون إنترنت';
  }

  // ---------------------------------------------------------------------------
  // التهيئة
  // ---------------------------------------------------------------------------
  Future<void> init() async {
    // 1) ملف الفئات
    try {
      final text = await rootBundle.loadString(AppConstants.labelsAssetPath);
      final parsed = text
          .split('\n')
          .map((l) => l.trim())
          .where((l) => l.isNotEmpty)
          .toList();
      if (parsed.isNotEmpty) {
        labels = parsed;
        labelsAssetFound = true;
      }
    } catch (_) {
      labelsAssetFound = false;
      // TODO (عضو الذكاء الاصطناعي): ضع labels.txt في assets/models/ وفعّل assets.
      debugPrint(AppConstants.todoLabelsMissing);
    }

    // 2) ملف النموذج + تفعيل المحرك الحقيقي (TfliteEdgeRunner)
    Uint8List? modelBytes;
    try {
      final ByteData data = await rootBundle.load(AppConstants.modelAssetPath);
      modelBytes = data.buffer.asUint8List(
        data.offsetInBytes,
        data.lengthInBytes,
      );
      modelAssetFound = true;
    } catch (_) {
      modelAssetFound = false;
      debugPrint(AppConstants.todoModelMissing);
    }

    // 3) تهيئة المحرك الحقيقي عبر tflite_flutter
    if (modelAssetFound && modelBytes != null) {
      try {
        _runner?.dispose();
        _runner = await createTfliteEdgeRunner(modelBytes);
      } catch (e) {
        debugPrint('تعذر تحميل محرك TFLite المحلي (سيعمل وضع المحاكاة تلقائياً): $e');
      }
    }
    if (!realInferenceReady) debugPrint(AppConstants.todoRunnerMissing);
  }

  /// يصفّر ذاكرة النطق عند بدء جلسة فحص جديدة.
  void resetSession() {
    _gate.reset();
    _mockTick = 0;
  }

  // ---------------------------------------------------------------------------
  // المعالجة
  // ---------------------------------------------------------------------------

  /// يعالج إطار كاميرا. في وضع المحاكاة يتجاهل الصورة ويولّد نتائج تجريبية.
  /// [sensorOrientation] من `controller.description.sensorOrientation`.
  Future<VisionFrameResult> analyzeCameraImage(
    CameraImage image,
    int sensorOrientation,
  ) async {
    if (usingMock) return analyzeMockFrame();

    final sw = Stopwatch()..start();
    final pre = preprocessCameraImage(image, sensorOrientation);
    final raw = await _runner!.run(pre.tensor);
    final detections = decodeOutput(raw, pre);
    sw.stop();
    return _finish(detections, sw.elapsedMilliseconds, isMock: false);
  }

  /// وضع المحاكاة (Demo): يعمل فوراً بدون ملف model.tflite ويمر بنفس منطق النطق الذكي.
  VisionFrameResult analyzeMockFrame() {
    final sw = Stopwatch()..start();
    final detections = _mockDetections(_mockTick++);
    sw.stop();
    return _finish(detections, sw.elapsedMilliseconds, isMock: true);
  }

  VisionFrameResult _finish(
    List<Detection> detections,
    int ms, {
    required bool isMock,
  }) {
    final speech = _gate.evaluate(detections);
    return VisionFrameResult(
      detections: detections,
      speech: speech,
      inferenceMs: ms,
      isMock: isMock,
      hasDanger: detections.any((d) => d.isVeryClose),
    );
  }

  // ---------------------------------------------------------------------------
  // حساب تدوير الإطار الفعلي بمراعاة اتجاه الحساس واتجاه الجهاز (مثل portraitDown)
  // ---------------------------------------------------------------------------
  /// يحسب زاوية التدوير (0 / 90 / 180 / 270) اللازمة لجعل إطار الكاميرا مستقيماً،
  /// مع مراعاة اتجاه الجهاز الفعلي (بما في ذلك `portraitDown`).
  static int computeImageRotation(
    int sensorOrientation,
    DeviceOrientation deviceOrientation, {
    CameraLensDirection lensDirection = CameraLensDirection.back,
  }) {
    final int deviceDegrees;
    switch (deviceOrientation) {
      case DeviceOrientation.portraitUp:
        deviceDegrees = 0;
        break;
      case DeviceOrientation.landscapeLeft:
        deviceDegrees = 90;
        break;
      case DeviceOrientation.portraitDown:
        deviceDegrees = 180;
        break;
      case DeviceOrientation.landscapeRight:
        deviceDegrees = 270;
        break;
    }

    if (lensDirection == CameraLensDirection.front) {
      return (sensorOrientation + deviceDegrees) % 360;
    }
    return (sensorOrientation - deviceDegrees + 360) % 360;
  }

  // ---------------------------------------------------------------------------
  // المعالجة المسبقة: CameraImage → Float32 [1,3,640,640] NCHW RGB 0..1 + Letterbox 114
  // ملاحظة: نموذج model.tflite الحالي يدعم فئات COCO-80 القياسية فقط.
  // ---------------------------------------------------------------------------
  @visibleForTesting
  static PreprocessResult preprocessCameraImage(
    CameraImage image,
    int rotation,
  ) {
    const size = AppConstants.inputSize;
    final rawW = image.width;
    final rawH = image.height;
    final swap = rotation == 90 || rotation == 270;
    final upW = swap ? rawH : rawW; // أبعاد الصورة بعد جعلها مستقيمة
    final upH = swap ? rawW : rawH;

    final scale = math.min(size / upH, size / upW);
    final newW = (upW * scale).round();
    final newH = (upH * scale).round();
    final padX = (size - newW) ~/ 2;
    final padY = (size - newH) ~/ 2;

    const plane = size * size;
    final tensor = Float32List(3 * plane);
    tensor.fillRange(0, tensor.length, AppConstants.letterboxPadValue / 255.0);

    final isBgra = image.format.group == ImageFormatGroup.bgra8888 ||
        image.planes.length < 3;

    for (var oy = padY; oy < padY + newH; oy++) {
      final uy = math.min(upH - 1, ((oy - padY + 0.5) / scale).floor());
      for (var ox = padX; ox < padX + newW; ox++) {
        final ux = math.min(upW - 1, ((ox - padX + 0.5) / scale).floor());

        // تحويل إحداثيات الصورة المستقيمة إلى إحداثيات الإطار الخام حسب التدوير.
        int x;
        int y;
        switch (rotation) {
          case 90:
            x = uy;
            y = rawH - 1 - ux;
            break;
          case 180:
            x = rawW - 1 - ux;
            y = rawH - 1 - uy;
            break;
          case 270:
            x = rawW - 1 - uy;
            y = ux;
            break;
          default:
            x = ux;
            y = uy;
        }

        final rgb = isBgra ? _bgraAt(image, x, y) : _yuvAt(image, x, y);
        final idx = oy * size + ox;
        tensor[idx] = ((rgb >> 16) & 0xFF) / 255.0; // R
        tensor[plane + idx] = ((rgb >> 8) & 0xFF) / 255.0; // G
        tensor[2 * plane + idx] = (rgb & 0xFF) / 255.0; // B
      }
    }

    return PreprocessResult(
      tensor: tensor,
      scale: scale,
      padX: padX,
      padY: padY,
      uprightWidth: upW,
      uprightHeight: upH,
    );
  }

  static int _bgraAt(CameraImage image, int x, int y) {
    final p = image.planes[0];
    final maxStart = math.max(0, p.bytes.length - 3);
    final i = (y * p.bytesPerRow + x * 4).clamp(0, maxStart).toInt();
    final b = p.bytes[i];
    final g = p.bytes[i + 1];
    final r = p.bytes[i + 2];
    return (r << 16) | (g << 8) | b;
  }

  static int _yuvAt(CameraImage image, int x, int y) {
    final yp = image.planes[0];
    final up = image.planes[1];
    final vp = image.planes[2];

    final yStride = yp.bytesPerPixel ?? 1;
    final yIndex = (y * yp.bytesPerRow + x * yStride)
        .clamp(0, yp.bytes.length - 1)
        .toInt();

    final uvRow = y >> 1;
    final uvCol = x >> 1;
    final uIndex = (uvRow * up.bytesPerRow + uvCol * (up.bytesPerPixel ?? 1))
        .clamp(0, up.bytes.length - 1)
        .toInt();
    final vIndex = (uvRow * vp.bytesPerRow + uvCol * (vp.bytesPerPixel ?? 1))
        .clamp(0, vp.bytes.length - 1)
        .toInt();

    final yv = yp.bytes[yIndex];
    final u = up.bytes[uIndex] - 128;
    final v = vp.bytes[vIndex] - 128;
    final r = (yv + 1.402 * v).round().clamp(0, 255).toInt();
    final g = (yv - 0.344136 * u - 0.714136 * v).round().clamp(0, 255).toInt();
    final b = (yv + 1.772 * u).round().clamp(0, 255).toInt();
    return (r << 16) | (g << 8) | b;
  }

  // ---------------------------------------------------------------------------
  // المعالجة اللاحقة: الخرج [1,84,8400] → اكتشافات (عتبة 0.60 + Class-agnostic NMS 0.50)
  // ---------------------------------------------------------------------------

  /// [output] مسطح. الشكل الافتراضي [84 × 8400] قنوات أولاً: out[c*8400 + i].
  /// إذا كان نموذجكم يخرج [8400 × 84] مرّر [transposed] = true.
  @visibleForTesting
  List<Detection> decodeOutput(
    Float32List output,
    PreprocessResult pre, {
    bool transposed = false,
  }) {
    const channels = AppConstants.outputChannels;
    const anchors = AppConstants.outputAnchors;
    const numClasses = channels - 4;
    const size = AppConstants.inputSize;

    double at(int c, int i) =>
        transposed ? output[i * channels + c] : output[c * anchors + i];

    // 1) تصفية المراسي بعتبة الثقة أولاً قبل فحص مقياس الصناديق (maxBox)
    // حتى لا تقلب أي قيمة شاذة في المراسي الصفرية/الضعيفة قيمة boxScale إلى 1.0.
    final hits = <_RawHit>[];
    for (var i = 0; i < anchors; i++) {
      var best = 0.0;
      var bestClass = -1;
      for (var k = 0; k < numClasses; k++) {
        final s = at(4 + k, i);
        if (s > best) {
          best = s;
          bestClass = k;
        }
      }
      if (bestClass < 0 || best < AppConstants.confidenceThreshold) continue;
      hits.add(_RawHit(anchor: i, classId: bestClass, score: best));
    }

    if (hits.isEmpty) return const [];

    // 2) بعض التصديرات تعيد الصناديق مُطبّعة (0..1) وبعضها بالبكسل:
    // نكتشف المقياس تلقائياً من المرشحين الذين تجاوزوا عتبة الثقة فقط.
    var maxBox = 0.0;
    for (final hit in hits) {
      for (var c = 0; c < 4; c++) {
        final v = at(c, hit.anchor);
        if (v > maxBox) maxBox = v;
      }
    }
    final boxScale = maxBox <= 2.0 ? size.toDouble() : 1.0;

    final candidates = <_Candidate>[];
    for (final hit in hits) {
      final i = hit.anchor;
      final cx = at(0, i) * boxScale;
      final cy = at(1, i) * boxScale;
      final w = at(2, i) * boxScale;
      final h = at(3, i) * boxScale;

      // من إحداثيات Letterbox إلى الصورة المستقيمة ثم تطبيع 0..1.
      final x1 = ((cx - w / 2 - pre.padX) / pre.scale)
          .clamp(0.0, pre.uprightWidth.toDouble())
          .toDouble();
      final y1 = ((cy - h / 2 - pre.padY) / pre.scale)
          .clamp(0.0, pre.uprightHeight.toDouble())
          .toDouble();
      final x2 = ((cx + w / 2 - pre.padX) / pre.scale)
          .clamp(0.0, pre.uprightWidth.toDouble())
          .toDouble();
      final y2 = ((cy + h / 2 - pre.padY) / pre.scale)
          .clamp(0.0, pre.uprightHeight.toDouble())
          .toDouble();
      if (x2 <= x1 || y2 <= y1) continue;

      candidates.add(_Candidate(
        classId: hit.classId,
        score: hit.score,
        left: x1 / pre.uprightWidth,
        top: y1 / pre.uprightHeight,
        right: x2 / pre.uprightWidth,
        bottom: y2 / pre.uprightHeight,
      ));
    }

    final kept = _nms(candidates, AppConstants.nmsIouThreshold)
        .take(AppConstants.maxDetections);

    return kept
        .map((c) => Detection(
              label: c.classId < labels.length
                  ? labels[c.classId]
                  : '${c.classId}',
              classId: c.classId,
              confidence: c.score,
              left: c.left,
              top: c.top,
              right: c.right,
              bottom: c.bottom,
            ))
        .toList();
  }

  /// Class-agnostic NMS عبر جميع الفئات (IoU = 0.50) لمنع بقاء فئتين متنافستين لنفس الجسم.
  static List<_Candidate> _nms(List<_Candidate> input, double iouThreshold) {
    final sorted = List<_Candidate>.from(input)
      ..sort((a, b) => b.score.compareTo(a.score));
    final kept = <_Candidate>[];
    for (final c in sorted) {
      var suppressed = false;
      for (final k in kept) {
        if (_iou(k, c) > iouThreshold) {
          suppressed = true;
          break;
        }
      }
      if (!suppressed) kept.add(c);
    }
    return kept;
  }

  static double _iou(_Candidate a, _Candidate b) {
    final ix1 = math.max(a.left, b.left);
    final iy1 = math.max(a.top, b.top);
    final ix2 = math.min(a.right, b.right);
    final iy2 = math.min(a.bottom, b.bottom);
    final inter = math.max(0.0, ix2 - ix1) * math.max(0.0, iy2 - iy1);
    final union = a.area + b.area - inter + 1e-9;
    return inter / union;
  }

  // ---------------------------------------------------------------------------
  // وضع المحاكاة: سيناريوهات ثابتة تتبدل كل 6 إطارات (لتحقق شرط الثبات في إطارين)
  // ---------------------------------------------------------------------------
  List<Detection> _mockDetections(int tick) {
    final scenario = _mockScenarios[(tick ~/ 6) % _mockScenarios.length];
    // اهتزاز بسيط جداً يحاكي حركة اليد.
    final jitter = math.sin(tick * 0.9) * 0.008;
    return scenario
        .map((m) => Detection(
              label: m.label,
              classId: 0,
              confidence: m.confidence,
              left: (m.left + jitter).clamp(0.0, 1.0).toDouble(),
              top: m.top,
              right: (m.right + jitter).clamp(0.0, 1.0).toDouble(),
              bottom: m.bottom,
            ))
        .toList();
  }

  static const List<List<_MockObject>> _mockScenarios = [
    [
      _MockObject('person', 0.88, 0.68, 0.25, 0.96, 0.85),
      _MockObject('chair', 0.74, 0.38, 0.55, 0.60, 0.80),
    ],
    [
      _MockObject('car', 0.91, 0.02, 0.35, 0.40, 0.80),
      _MockObject('person', 0.82, 0.42, 0.30, 0.58, 0.78),
      _MockObject('bench', 0.66, 0.72, 0.60, 0.98, 0.80),
    ],
    [
      _MockObject('stairs', 0.79, 0.20, 0.45, 0.80, 0.95),
    ],
    [
      _MockObject('door', 0.85, 0.30, 0.10, 0.72, 0.95),
      _MockObject('person', 0.77, 0.04, 0.40, 0.22, 0.80),
    ],
  ];

  // ===========================================================================
  // TODO (عضو الذكاء الاصطناعي): الاستدلال الحقيقي عبر tflite_flutter / LiteRT
  // ===========================================================================
  // 1) فك تعليق `tflite_flutter` في pubspec.yaml وفعّل assets (model.tflite + labels.txt).
  // 2) فك تعليق الصنف أدناه (ضع `import 'package:tflite_flutter/tflite_flutter.dart';` أعلى الملف).
  // 3) في init() فك تعليق: `_runner = await TfliteEdgeRunner.load();`
  // 4) تأكد من شكل الدخل/الخرج بتشغيل test_tflite.py على نموذجكم:
  //      - إن كان الدخل NHWC (1,320,320,3) بدّل ترتيب القنوات في preprocessCameraImage.
  //      - إن كان الخرج [1,2100,84] مرّر transposed: true إلى decodeOutput.
  // 5) بعد التجربة الحقيقية اضبط عتبة الثقة في AppConstants.confidenceThreshold.
  //
  // class TfliteEdgeRunner implements EdgeInferenceRunner {
  //   TfliteEdgeRunner._(this._interpreter);
  //   final Interpreter _interpreter;
  //
  //   static Future<TfliteEdgeRunner> load() async {
  //     final options = InterpreterOptions()..threads = 4;
  //     // اختياري للتسريع: options.addDelegate(GpuDelegateV2());
  //     final interpreter = await Interpreter.fromAsset(
  //       AppConstants.modelAssetPath,
  //       options: options,
  //     );
  //     return TfliteEdgeRunner._(interpreter);
  //   }
  //
  //   @override
  //   Future<Float32List> run(Float32List input) async {
  //     const c = AppConstants.outputChannels;
  //     const n = AppConstants.outputAnchors;
  //     final inputTensor = input.reshape([1, 3, 320, 320]);
  //     final output = List.generate(
  //       1,
  //       (_) => List.generate(c, (_) => List<double>.filled(n, 0.0)),
  //     );
  //     _interpreter.run(inputTensor, output);
  //     final flat = Float32List(c * n);
  //     for (var k = 0; k < c; k++) {
  //       for (var i = 0; i < n; i++) {
  //         flat[k * n + i] = output[0][k][i];
  //       }
  //     }
  //     return flat;
  //   }
  //
  //   @override
  //   void dispose() => _interpreter.close();
  // }
}

// =============================================================================
// أصناف داخلية مساعدة
// =============================================================================

class _RawHit {
  const _RawHit({
    required this.anchor,
    required this.classId,
    required this.score,
  });

  final int anchor;
  final int classId;
  final double score;
}

class _Candidate {
  const _Candidate({
    required this.classId,
    required this.score,
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  final int classId;
  final double score;
  final double left;
  final double top;
  final double right;
  final double bottom;

  double get area => (right - left) * (bottom - top);
}

class _MockObject {
  const _MockObject(
    this.label,
    this.confidence,
    this.left,
    this.top,
    this.right,
    this.bottom,
  );

  final String label;
  final double confidence;
  final double left;
  final double top;
  final double right;
  final double bottom;
}
