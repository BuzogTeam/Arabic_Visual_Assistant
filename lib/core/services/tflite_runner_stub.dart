import 'dart:typed_data';

import 'edge_vision_service.dart';

/// نسخة بديلة للويب (Chrome) لأن مكتبة tflite_flutter تعمل على الأندرويد وiOS فقط.
class TfliteEdgeRunner implements EdgeInferenceRunner {
  static Future<TfliteEdgeRunner?> load() async => null;

  @override
  Future<Float32List> run(Float32List input) async => Float32List(0);

  @override
  void dispose() {}
}
