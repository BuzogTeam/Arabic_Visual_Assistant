import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

/// نتيجة فحص أو طلب إذن الكاميرا (يميز بين المنح والرفض والرفض الدائم).
enum CameraPermissionOutcome { granted, denied, permanentlyDenied }

/// نتيجة مفصّلة لفتح الكاميرا الخلفية تميّز بين رفض الإذن وتعذّر العتاد.
class CameraOpenResult {
  const CameraOpenResult({
    this.controller,
    this.permissionDenied = false,
    this.error,
  });

  final CameraController? controller;
  final bool permissionDenied;
  final Object? error;
}

/// مساعد مشترك لفتح الكاميرا الخلفية، التحكم الآمن بالفلاش، وحساب سطوع المشهد.
class CameraHelper {
  CameraHelper._();

  static CameraPermissionOutcome _outcomeFromStatus(PermissionStatus status) {
    if (status.isGranted) {
      return CameraPermissionOutcome.granted;
    }
    if (status.isPermanentlyDenied || status.isRestricted) {
      return CameraPermissionOutcome.permanentlyDenied;
    }
    return CameraPermissionOutcome.denied;
  }

  /// يفحص حالة إذن الكاميرا الحالية بدون إظهار نافذة طلب جديدة.
  static Future<CameraPermissionOutcome> checkCameraPermissionStatus() async {
    if (kIsWeb) return CameraPermissionOutcome.granted;
    try {
      final status = await Permission.camera.status;
      return _outcomeFromStatus(status);
    } catch (e) {
      debugPrint('Camera permission status check failed: $e');
      return CameraPermissionOutcome.denied;
    }
  }

  /// يطلب إذن الكاميرا ويعيد النتيجة الدقيقة (ممنوح / مرفوض / مرفوض دائماً).
  static Future<CameraPermissionOutcome> requestCameraPermissionStatus() async {
    if (kIsWeb) return CameraPermissionOutcome.granted;
    try {
      var status = await Permission.camera.status;
      if (status.isGranted) {
        return CameraPermissionOutcome.granted;
      }
      status = await Permission.camera.request();
      return _outcomeFromStatus(status);
    } catch (e) {
      debugPrint('Camera permission request failed: $e');
      return CameraPermissionOutcome.denied;
    }
  }

  static Future<bool> ensureCameraPermission() async {
    final outcome = await requestCameraPermissionStatus();
    return outcome == CameraPermissionOutcome.granted;
  }

  /// يفتح صفحة إعدادات التطبيق على الجهاز لتمكين الأذونات المرفوضة دائماً.
  static Future<bool> openAppPermissionSettings() async {
    if (kIsWeb) return false;
    try {
      return await openAppSettings();
    } catch (e) {
      debugPrint('openAppSettings failed: $e');
      return false;
    }
  }

  /// يكتشف ما إذا كان الخطأ ناتجاً عن رفض أو تقييد إذن الكاميرا.
  static bool isPermissionCameraException(Object error) {
    if (error is CameraException) {
      final code = error.code.toLowerCase();
      final desc = (error.description ?? '').toLowerCase();
      if (code.contains('accessdenied') ||
          code.contains('access_denied') ||
          code.contains('accessrestricted') ||
          code.contains('permission') ||
          code.contains('notauthorized') ||
          code.contains('not_authorized') ||
          desc.contains('permission') ||
          desc.contains('access denied') ||
          desc.contains('securityexception')) {
        return true;
      }
    }
    final text = error.toString().toLowerCase();
    return text.contains('cameraaccessdenied') ||
        text.contains('cameraaccessrestricted') ||
        text.contains('permission denied') ||
        text.contains('securityexception');
  }

  /// يفتح الكاميرا الخلفية ويعيد تفاصيل الخطأ لتمييز رفض الإذن عن عدم توفر العتاد.
  static Future<CameraOpenResult> openBackCameraDetailed({
    ResolutionPreset preset = ResolutionPreset.medium,
  }) async {
    CameraController? controller;
    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        return const CameraOpenResult();
      }
      final back = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
        orElse: () => cameras.first,
      );
      final bool isAndroid =
          !kIsWeb && defaultTargetPlatform == TargetPlatform.android;
      controller = CameraController(
        back,
        preset,
        enableAudio: false,
        // yuv420 على أندرويد، bgra8888 على iOS والبقية (يتوافق مع EdgeVisionService).
        imageFormatGroup: isAndroid
            ? ImageFormatGroup.yuv420
            : ImageFormatGroup.bgra8888,
      );
      await controller.initialize();
      return CameraOpenResult(controller: controller);
    } catch (e) {
      debugPrint('openBackCameraDetailed failed: $e');
      try {
        await controller?.dispose();
      } catch (_) {}
      return CameraOpenResult(
        controller: null,
        permissionDenied: isPermissionCameraException(e),
        error: e,
      );
    }
  }

  /// يفتح الكاميرا الخلفية. يعيد null عند عدم توفر كاميرا (مثل بعض المحاكيات).
  static Future<CameraController?> openBackCamera({
    ResolutionPreset preset = ResolutionPreset.medium,
  }) async {
    final result = await openBackCameraDetailed(preset: preset);
    return result.controller;
  }

  /// يحسب متوسط سطوع المشهد (0..255) بأقل استهلاك للمعالج عبر أخذ عينات متباعدة.
  /// - أندرويد YUV420: يأخذ عينات من قناة السطوع Y (`planes[0].bytes`) كل [step] بكسل.
  /// - احتياطي BGRA8888: يحسب السطوع التقريبي BT.601 من قنوات B,G,R.
  static double? estimateLuminance(CameraImage image, {int step = 24}) {
    if (image.planes.isEmpty || image.width <= 0 || image.height <= 0) {
      return null;
    }
    final int safeStep = step < 1 ? 1 : step;
    final int width = image.width;
    final int height = image.height;
    final plane0 = image.planes[0];
    final Uint8List bytes = plane0.bytes;
    if (bytes.isEmpty) return null;

    final int rowStride = plane0.bytesPerRow > 0 ? plane0.bytesPerRow : width;
    final bool isBgra = image.format.group == ImageFormatGroup.bgra8888 ||
        (image.planes.length == 1 && (plane0.bytesPerPixel ?? 1) >= 4);

    int sum = 0;
    int count = 0;

    if (!isBgra) {
      // قناة Y في YUV420 / NV21 تمثل السطوع مباشرة (0..255).
      final int pixelStride = plane0.bytesPerPixel ?? 1;
      for (int y = 0; y < height; y += safeStep) {
        final int rowOffset = y * rowStride;
        for (int x = 0; x < width; x += safeStep) {
          final int idx = rowOffset + x * pixelStride;
          if (idx >= 0 && idx < bytes.length) {
            sum += bytes[idx];
            count++;
          }
        }
      }
    } else {
      // احتياطي BGRA8888 (iOS وغيرها): Y ≈ (77*R + 150*G + 29*B) >> 8
      final int bpp = plane0.bytesPerPixel ?? 4;
      for (int y = 0; y < height; y += safeStep) {
        final int rowOffset = y * rowStride;
        for (int x = 0; x < width; x += safeStep) {
          final int idx = rowOffset + x * bpp;
          if (idx >= 0 && idx + 2 < bytes.length) {
            final int b = bytes[idx];
            final int g = bytes[idx + 1];
            final int r = bytes[idx + 2];
            sum += (77 * r + 150 * g + 29 * b) >> 8;
            count++;
          }
        }
      }
    }

    if (count == 0) return null;
    return sum / count;
  }

  /// يعيد نسبة العرض إلى الارتفاع المناسبة للعرض الطولي (`1 / aspectRatio`) بأمان.
  static double portraitAspectRatio(CameraController controller) {
    final double raw = controller.value.aspectRatio;
    if (raw <= 0 || raw.isNaN || raw.isInfinite) {
      return 3 / 4;
    }
    return raw > 1.0 ? (1.0 / raw) : raw;
  }

  /// يضبط وضع الفلاش بأمان داخل `try/catch` ويعيد `true` عند النجاح.
  static Future<bool> setFlashModeSafe(
    CameraController? controller,
    FlashMode mode,
  ) async {
    if (kIsWeb || controller == null || !controller.value.isInitialized) {
      return false;
    }
    try {
      await controller.setFlashMode(mode);
      return true;
    } catch (e) {
      debugPrint('setFlashMode($mode) failed: $e');
      return false;
    }
  }

  /// يوقف معاينة الكاميرا مؤقتاً بأمان (مثلاً عند عرض صورة مرفوعة).
  static Future<void> pausePreviewSafe(CameraController? controller) async {
    if (kIsWeb || controller == null || !controller.value.isInitialized) {
      return;
    }
    try {
      await controller.pausePreview();
    } catch (e) {
      debugPrint('pausePreview failed: $e');
    }
  }

  /// يستأنف معاينة الكاميرا بأمان بعد إغلاق الصورة المرفوعة.
  static Future<void> resumePreviewSafe(CameraController? controller) async {
    if (kIsWeb || controller == null || !controller.value.isInitialized) {
      return;
    }
    try {
      await controller.resumePreview();
    } catch (e) {
      debugPrint('resumePreview failed: $e');
    }
  }
}

/// آلة حالة الفلاش التلقائي مع التباطؤ (Hysteresis + Debounce) لمنع الوميض المتكرر.
class AutoTorchController {
  AutoTorchController({
    this.darkThreshold = 42.0,
    this.brightThreshold = 170.0,
    this.darkFramesRequired = 3,
    this.brightFramesRequired = 5,
  });

  final double darkThreshold;
  final double brightThreshold;
  final int darkFramesRequired;
  final int brightFramesRequired;

  int _darkStreak = 0;
  int _brightStreak = 0;
  bool _torchOn = false;
  bool _manualOverride = false;

  bool get torchOn => _torchOn;
  bool get manualOverride => _manualOverride;

  /// يقيّم سطوع الإطار الحالي ويعيد [FlashMode.torch] أو [FlashMode.off] فقط عند الحاجة للتغيير.
  FlashMode? evaluateLuminance(double luminance) {
    if (_manualOverride) return null;

    if (!_torchOn) {
      _brightStreak = 0;
      if (luminance < darkThreshold) {
        _darkStreak++;
        if (_darkStreak >= darkFramesRequired) {
          _darkStreak = 0;
          return FlashMode.torch;
        }
      } else {
        _darkStreak = 0;
      }
      return null;
    }

    _darkStreak = 0;
    if (luminance > brightThreshold) {
      _brightStreak++;
      if (_brightStreak >= brightFramesRequired) {
        _brightStreak = 0;
        return FlashMode.off;
      }
    } else {
      _brightStreak = 0;
    }
    return null;
  }

  /// يحدّث الحالة الفعلية بعد نجاح `setFlashMode`.
  void markTorchState(bool isOn, {bool? manualOverride}) {
    _torchOn = isOn;
    if (manualOverride != null) {
      _manualOverride = manualOverride;
    }
    _darkStreak = 0;
    _brightStreak = 0;
  }

  /// يصفّر العدادات وحالة الفلاش عند الإيقاف المؤقت أو الإغلاق.
  void resetTorchOff({bool clearManualOverride = false}) {
    _torchOn = false;
    _darkStreak = 0;
    _brightStreak = 0;
    if (clearManualOverride) {
      _manualOverride = false;
    }
  }
}
