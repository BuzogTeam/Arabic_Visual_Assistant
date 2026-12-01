import 'dart:typed_data';

import 'edge_vision_service.dart';

/// بديل آمن لبيئة الويب (حيث لا تتوفر dart:ffi لمكتبة tflite_flutter).
Future<EdgeInferenceRunner?> createTfliteEdgeRunner(
  Uint8List modelBytes,
) async {
  return null;
}
