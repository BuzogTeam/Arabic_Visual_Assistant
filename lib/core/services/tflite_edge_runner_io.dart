import 'package:flutter/foundation.dart';
import 'package:tflite_flutter/tflite_flutter.dart';

import '../constants/app_constants.dart';
import 'edge_vision_service.dart';

/// ينشئ محرك الاستدلال الحقيقي لنموذج YOLO11n (TFLite / LiteRT) من بايتات النموذج.
Future<EdgeInferenceRunner?> createTfliteEdgeRunner(
  Uint8List modelBytes,
) async {
  return TfliteEdgeRunner.fromBytes(modelBytes);
}

/// محرك الاستدلال الحقيقي عبر `tflite_flutter`.
/// متوافق مع نموذج `yolo11n.tflite`:
///   - الدخل: `[1, 3, 640, 640]` Float32 (NCHW)
///   - الخرج: `[1, 84, 8400]` Float32 (قنوات أولاً، مع دعم تلقائي في حال كان منقولاً `[1, 8400, 84]`)
class TfliteEdgeRunner implements EdgeInferenceRunner {
  TfliteEdgeRunner._(
    this._interpreter, {
    required this.isOutputTransposed,
  });

  final Interpreter _interpreter;
  final bool isOutputTransposed;

  static Future<TfliteEdgeRunner> fromBytes(Uint8List modelBytes) async {
    final options = InterpreterOptions()..threads = 4;
    final interpreter = Interpreter.fromBuffer(modelBytes, options: options);
    interpreter.allocateTensors();

    final inShape = interpreter.getInputTensor(0).shape;
    final outShape = interpreter.getOutputTensor(0).shape;
    debugPrint(
      'TfliteEdgeRunner loaded: input=$inShape, output=$outShape',
    );

    // اكتشاف تلقائي إذا كان الخرج [1, 8400, 84] بدلاً من [1, 84, 8400]
    final bool transposed = outShape.length == 3 &&
        outShape[1] == AppConstants.outputAnchors &&
        outShape[2] == AppConstants.outputChannels;

    return TfliteEdgeRunner._(
      interpreter,
      isOutputTransposed: transposed,
    );
  }

  @override
  Future<Float32List> run(Float32List input) async {
    const int c = AppConstants.outputChannels;
    const int n = AppConstants.outputAnchors;

    // تمرير ByteBuffer مباشرة لتفادي نسخ وتغليف ملايين الأرقام في قوائم Dart
    final Float32List rawOutput = Float32List(c * n);
    _interpreter.run(input.buffer, rawOutput.buffer);

    if (!isOutputTransposed) {
      return rawOutput;
    }

    // في حال كان النموذج يخرج [1, 8400, 84] نحوله إلى [84 × 8400]
    final Float32List channelsFirst = Float32List(c * n);
    for (var i = 0; i < n; i++) {
      final int rowOffset = i * c;
      for (var k = 0; k < c; k++) {
        channelsFirst[k * n + i] = rawOutput[rowOffset + k];
      }
    }
    return channelsFirst;
  }

  @override
  void dispose() => _interpreter.close();
}
