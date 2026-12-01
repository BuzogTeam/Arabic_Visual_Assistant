import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

/// مساعد مشترك لفتح الكاميرا الخلفية وطلب الأذونات (متوافق مع الموبايل والويب).
class CameraHelper {
  CameraHelper._();

  static Future<bool> ensureCameraPermission() async {
    if (kIsWeb) return true;
    try {
      final status = await Permission.camera.request();
      return status.isGranted;
    } catch (e) {
      debugPrint('Camera permission request failed: $e');
      return false;
    }
  }

  /// يفتح الكاميرا الخلفية. يعيد null عند عدم توفر كاميرا (مثل بعض المحاكيات).
  static Future<CameraController?> openBackCamera({
    ResolutionPreset preset = ResolutionPreset.medium,
  }) async {
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) return null;
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final bool isAndroid =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      final controller = CameraController(
        back,
        preset,
        enableAudio: false,
        // yuv420 على أندرويد، bgra8888 على iOS والبقية (يتوافق مع EdgeVisionService).
        imageFormatGroup: isAndroid
            ? ImageFormatGroup.yuv420
            : ImageFormatGroup.bgra8888,
      );
      await controller.initialize();
      return controller;
    } catch (e) {
      debugPrint('openBackCamera failed: $e');
      return null;
    }
  }
}
