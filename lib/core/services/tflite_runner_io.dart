import 'dart:typed_data';

import 'package:tflite_flutter/tflite_flutter.dart';

import '../constants/app_constants.dart';
import 'edge_vision_service.dart';

/// محرك الاستدلال المحلي الحقيقي باستخدام tflite_flutter (يعمل على Android / iOS / Desktop).
class TfliteEdgeRunner implements EdgeInferenceRunner {
  TfliteEdgeRunner._(this._interpreter);
  final Interpreter _interpreter;

  static Future<TfliteEdgeRunner?> load() async {
    final options = InterpreterOptions()..threads = 4;
    final interpreter = await Interpreter.fromAsset(
      AppConstants.modelAssetPath,
      options: options,
    );
    return TfliteEdgeRunner._(interpreter);
  }

  @override
  Future<Float32List> run(Float32List input) async {
    const c = AppConstants.outputChannels;
    const n = AppConstants.outputAnchors;
    final inputTensor = input.reshape([1, 3, AppConstants.inputSize, AppConstants.inputSize]);
    final output = List.generate(
      1,
      (_) => List.generate(c, (_) => List<double>.filled(n, 0.0)),
    );
    _interpreter.run(inputTensor, output);
    final flat = Float32List(c * n);
    for (var k = 0; k < c; k++) {
      for (var i = 0; i < n; i++) {
        flat[k * n + i] = output[0][k][i];
      }
    }
    return flat;
  }

  @override
  void dispose() => _interpreter.close();
}
