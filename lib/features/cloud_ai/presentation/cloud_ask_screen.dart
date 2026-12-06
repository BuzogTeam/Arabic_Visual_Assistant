import 'dart:async';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/camera_helper.dart';
import '../../../core/services/offline_voice_command_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../core/widgets/voice_command_scope.dart';
import '../../../core/widgets/voice_guide_sheet.dart';
import '../../../services/cloud_assistant_service.dart';
import '../../../services/local_audio_alert_service.dart';
import '../../../services/stt_service.dart';
import '../../../services/voice_command_router.dart';
import '../../../theme/app_theme.dart';

// =============================================================================
// ViewModel (MVVM) — مربوط بالخدمة السحابية الفعلية (Groq Vision + Gemini Fallback)
// =============================================================================
class CloudAskViewModel extends ChangeNotifier {
  CloudAskViewModel({
    Future<bool> Function()? permissionRequester,
    Future<CameraPermissionOutcome> Function()? detailedPermissionRequester,
    Future<CameraPermissionOutcome> Function()? permissionStatusChecker,
    Future<CameraController?> Function()? cameraOpener,
    Future<CameraOpenResult> Function()? detailedCameraOpener,
    Future<bool> Function(CameraController? controller, FlashMode mode)?
        flashModeSetter,
    Future<bool> Function()? settingsOpener,
    SttService? sttService,
    TtsHapticService? tts,
  })  : _permissionRequester = permissionRequester,
        _detailedPermissionRequester = detailedPermissionRequester,
        _permissionStatusChecker = permissionStatusChecker,
        _cameraOpener = cameraOpener,
        _detailedCameraOpener = detailedCameraOpener,
        _flashModeSetter = flashModeSetter,
        _settingsOpener = settingsOpener,
        _stt = sttService ?? SttService(),
        _tts = tts ?? TtsHapticService.instance;

  static const String cameraPermissionRequiredBadge = 'إذن الكاميرا مطلوب';
  static const String cameraPermissionDeniedTitle = 'إذن الكاميرا غير مفعّل';
  static const String cameraPermissionDeniedSubtitle =
      'يرجى تفعيل إذن الكاميرا لاستخدام المساعد الذكي.';
  static const String micPermissionDeniedMessage =
      'يرجى تفعيل إذن الميكروفون لاستخدام الأوامر الصوتية.';

  final CloudAssistantService _cloud = CloudAssistantService.instance;
  final TtsHapticService _tts;
  final SttService _stt;
  final LocalAudioAlertService _audioAlert = LocalAudioAlertService();
  final ImagePicker _imagePicker = ImagePicker();
  final Future<bool> Function()? _permissionRequester;
  final Future<CameraPermissionOutcome> Function()?
      _detailedPermissionRequester;
  final Future<CameraPermissionOutcome> Function()? _permissionStatusChecker;
  final Future<CameraController?> Function()? _cameraOpener;
  final Future<CameraOpenResult> Function()? _detailedCameraOpener;
  final Future<bool> Function(CameraController? controller, FlashMode mode)?
      _flashModeSetter;
  final Future<bool> Function()? _settingsOpener;

  CameraController? camera;
  Uint8List? _selectedImageBytes;
  bool busy = false;
  bool listening = false;
  bool cameraPermissionDenied = false;
  bool cameraPermissionPermanentlyDenied = false;
  bool microphonePermissionDenied = false;
  bool microphonePermissionPermanentlyDenied = false;
  FlashMode flashMode = FlashMode.auto;
  bool _hasManualFlashOverride = false;
  bool _disposed = false;
  bool _announcedCameraDenied = false;
  bool _requestingCameraPermission = false;
  bool _requestingMicPermission = false;
  bool _isInBackground = false;
  String _spokenWords = '';

  @visibleForTesting
  bool get isInBackground => _isInBackground;

  String status =
      'اختر ما تريد: وصف المشهد، قراءة نص، قراءة دواء أو فاتورة، أو اسأل بصوتك';
  String answer = '';
  String? lastProvider;
  String? lastError;

  bool get cameraReady =>
      !cameraPermissionDenied && camera != null && camera!.value.isInitialized;
  bool get torchEnabled => flashMode == FlashMode.torch;
  bool get isAutoFlash => flashMode == FlashMode.auto;
  Uint8List? get selectedImageBytes => _selectedImageBytes;
  bool get hasSelectedImage => _selectedImageBytes != null;

  @visibleForTesting
  void setSelectedImageForTesting(Uint8List? bytes) {
    _selectedImageBytes = bytes;
    _notify();
  }

  Future<bool> _applyFlashMode(CameraController? controller, FlashMode mode) {
    if (_flashModeSetter != null) {
      return _flashModeSetter(controller, mode);
    }
    return CameraHelper.setFlashModeSafe(controller, mode);
  }

  Future<CameraPermissionOutcome> _requestCameraPermission() async {
    if (_detailedPermissionRequester != null) {
      return _detailedPermissionRequester();
    }
    if (_permissionRequester != null) {
      final granted = await _permissionRequester();
      return granted
          ? CameraPermissionOutcome.granted
          : CameraPermissionOutcome.denied;
    }
    return CameraHelper.requestCameraPermissionStatus();
  }

  Future<CameraPermissionOutcome> _checkCameraPermission() async {
    if (_permissionStatusChecker != null) {
      return _permissionStatusChecker();
    }
    if (_detailedPermissionRequester != null) {
      return _detailedPermissionRequester();
    }
    if (_permissionRequester != null) {
      final granted = await _permissionRequester();
      return granted
          ? CameraPermissionOutcome.granted
          : CameraPermissionOutcome.denied;
    }
    return CameraHelper.checkCameraPermissionStatus();
  }

  Future<CameraOpenResult> _openCamera() async {
    if (_detailedCameraOpener != null) {
      return _detailedCameraOpener();
    }
    if (_cameraOpener != null) {
      try {
        final opened = await _cameraOpener();
        return CameraOpenResult(controller: opened);
      } catch (e) {
        return CameraOpenResult(
          controller: null,
          permissionDenied: CameraHelper.isPermissionCameraException(e),
          error: e,
        );
      }
    }
    return CameraHelper.openBackCameraDetailed(preset: ResolutionPreset.high);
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
    final existingCam = camera;
    camera = null;
    cameraPermissionDenied = true;
    cameraPermissionPermanentlyDenied = permanentlyDenied;
    if (existingCam != null) {
      await _safeDisposeCamera(existingCam);
    }
    if (_disposed) return;

    if (!hasSelectedImage) {
      status =
          '$cameraPermissionDeniedSubtitle يمكنك أيضاً اختيار صورة من المعرض.';
    }
    _notify();

    if (announce && (forceAnnounce || !_announcedCameraDenied)) {
      _announcedCameraDenied = true;
      await _tts.feedback(
        '$cameraPermissionDeniedTitle. $cameraPermissionDeniedSubtitle يمكنك أيضاً اختيار صورة من المعرض.',
        kind: HapticKind.warning,
      );
    }
  }

  Future<void> _openAndConfigureCamera() async {
    final openResult = await _openCamera();
    if (_disposed) {
      await _safeDisposeCamera(openResult.controller);
      return;
    }

    if (openResult.permissionDenied) {
      await _enterCameraPermissionDenied(
        permanentlyDenied: false,
        announce: true,
      );
      return;
    }

    final opened = openResult.controller;
    final previousCam = camera;
    camera = opened;
    if (previousCam != null && !identical(previousCam, opened)) {
      unawaited(_safeDisposeCamera(previousCam));
    }

    cameraPermissionDenied = false;
    cameraPermissionPermanentlyDenied = false;
    _announcedCameraDenied = false;

    if (camera == null) {
      if (!hasSelectedImage) {
        status = 'الكاميرا غير متاحة حالياً. يمكنك اختيار صورة من المعرض.';
      }
    } else {
      // تفعيل وضع الفلاش التلقائي (FlashMode.auto) افتراضياً عند تهيئة الكاميرا.
      flashMode = FlashMode.auto;
      _hasManualFlashOverride = false;
      await _applyFlashMode(camera, FlashMode.auto);
      if (hasSelectedImage) {
        await CameraHelper.pausePreviewSafe(camera);
      } else {
        status =
            'اختر ما تريد: وصف المشهد، قراءة نص، قراءة دواء أو فاتورة، أو اسأل بصوتك';
      }
    }
    _notify();
  }

  Future<void> init() async {
    final outcome = await _requestCameraPermission();
    if (_disposed) return;
    if (outcome != CameraPermissionOutcome.granted) {
      await _enterCameraPermissionDenied(
        permanentlyDenied: outcome == CameraPermissionOutcome.permanentlyDenied,
        announce: !hasSelectedImage,
      );
      return;
    }
    await _openAndConfigureCamera();
  }

  /// يعيد طلب إذن الكاميرا أو يفتح إعدادات التطبيق عند الرفض الدائم.
  Future<void> requestCameraPermissionOrOpenSettings() async {
    if (_disposed || _requestingCameraPermission) return;
    _requestingCameraPermission = true;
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
        await _openAndConfigureCamera();
        return;
      }

      if (outcome == CameraPermissionOutcome.permanentlyDenied) {
        await _enterCameraPermissionDenied(
          permanentlyDenied: true,
          announce: false,
        );
        if (_disposed) return;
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
      _requestingCameraPermission = false;
    }
  }

  /// يعيد طلب إذن الميكروفون أو يفتح إعدادات التطبيق عند الرفض الدائم.
  Future<void> requestMicrophonePermissionOrOpenSettings() async {
    if (_disposed || _requestingMicPermission) return;
    _requestingMicPermission = true;
    try {
      if (microphonePermissionPermanentlyDenied) {
        _tts.haptic(HapticKind.tap);
        unawaited(
          _tts.speak('جارٍ فتح إعدادات التطبيق لتفعيل إذن الميكروفون.'),
        );
        await _openAppSettings();
        return;
      }

      final ready = await _stt.init();
      if (_disposed) return;

      if (ready) {
        microphonePermissionDenied = false;
        microphonePermissionPermanentlyDenied = false;
        status = 'تم تفعيل إذن الميكروفون. يمكنك الضغط على اسأل بصوتك الآن.';
        _notify();
        await _tts.feedback(status, kind: HapticKind.success);
        return;
      }

      if (_stt.microphonePermanentlyDenied) {
        microphonePermissionDenied = true;
        microphonePermissionPermanentlyDenied = true;
        status = micPermissionDeniedMessage;
        _notify();
        unawaited(
          _tts.feedback(
            'إذن الميكروفون مرفوض بشكل دائم. جارٍ فتح إعدادات التطبيق لتفعيله.',
            kind: HapticKind.warning,
          ),
        );
        await _openAppSettings();
        return;
      }

      microphonePermissionDenied = true;
      microphonePermissionPermanentlyDenied = false;
      status = micPermissionDeniedMessage;
      _notify();
      await _tts.feedback(micPermissionDeniedMessage, kind: HapticKind.warning);
    } finally {
      _requestingMicPermission = false;
    }
  }

  /// يتعافى تلقائياً عند عودة التطبيق من الخلفية أو إعدادات النظام بعد تفعيل الكاميرا أو الميكروفون.
  Future<void> onAppResumed() async {
    if (_disposed) return;
    _isInBackground = false;

    final camOutcome = await _checkCameraPermission();
    if (_disposed) return;
    if (camOutcome == CameraPermissionOutcome.granted) {
      if (cameraPermissionDenied || !cameraReady) {
        await _openAndConfigureCamera();
      } else if (!hasSelectedImage) {
        await CameraHelper.resumePreviewSafe(camera);
      }
    } else if (!cameraPermissionDenied ||
        cameraPermissionPermanentlyDenied !=
            (camOutcome == CameraPermissionOutcome.permanentlyDenied) ||
        camera != null) {
      await _enterCameraPermissionDenied(
        permanentlyDenied:
            camOutcome == CameraPermissionOutcome.permanentlyDenied,
        announce: !cameraPermissionDenied && !hasSelectedImage,
      );
    }

    if (microphonePermissionDenied && !kIsWeb) {
      try {
        final micStatus = await Permission.microphone.status;
        if (!_disposed && micStatus.isGranted) {
          microphonePermissionDenied = false;
          microphonePermissionPermanentlyDenied = false;
          _notify();
        }
      } catch (_) {}
    }
  }

  /// اختيار صورة من المعرض وعرضها مكان معاينة الكاميرا المباشرة.
  Future<void> pickFromGallery() async {
    if (busy || listening || _disposed) return;
    try {
      final XFile? picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
      );
      if (picked == null || _disposed) return;
      final Uint8List bytes = await picked.readAsBytes();
      if (_disposed || bytes.isEmpty) return;

      await _pauseHardwareTorch();
      await CameraHelper.pausePreviewSafe(camera);
      if (_disposed) return;

      _selectedImageBytes = bytes;
      answer = '';
      lastError = null;
      status = 'تم عرض الصورة المختارة. اختر نوع التحليل أو اسأل بصوتك.';
      _tts.feedback('تم اختيار الصورة بنجاح', kind: HapticKind.success);
      _notify();
    } catch (e) {
      debugPrint('pickFromGallery failed: $e');
      await _audioAlert.playAlert('assets/audio/error_alert.wav');
      _tts.feedback('تعذر اختيار الصورة من المعرض', kind: HapticKind.warning);
    }
  }

  /// إزالة الصورة المختارة والعودة إلى معاينة الكاميرا المباشرة.
  Future<void> returnToCamera() async {
    if (_disposed) return;
    _selectedImageBytes = null;
    if (cameraPermissionDenied) {
      status =
          '$cameraPermissionDeniedSubtitle يمكنك أيضاً اختيار صورة من المعرض.';
      _notify();
      await _tts.feedback(
        '$cameraPermissionDeniedTitle. $cameraPermissionDeniedSubtitle',
        kind: HapticKind.warning,
      );
      return;
    }
    status = 'تمت العودة إلى الكاميرا المباشرة.';
    await CameraHelper.resumePreviewSafe(camera);
    if (!_hasManualFlashOverride) {
      flashMode = FlashMode.auto;
      await _applyFlashMode(camera, FlashMode.auto);
    } else {
      await _applyFlashMode(camera, flashMode);
    }
    if (_disposed) return;
    _notify();
    _tts.haptic(HapticKind.tap);
    unawaited(_tts.speak('تمت العودة إلى الكاميرا المباشرة', interrupt: true));
  }

  /// ضبط وضع فلاش الكاميرا (`FlashMode.auto` أو `FlashMode.torch` أو `FlashMode.off`).
  Future<void> setFlashMode(FlashMode mode) async {
    if (_disposed || hasSelectedImage) return;
    if (kIsWeb || !cameraReady) {
      _tts.feedback('الفلاش غير متاح على هذا الجهاز.', kind: HapticKind.warning);
      return;
    }

    final bool isManualOverride = mode != FlashMode.auto;
    if (flashMode == mode && _hasManualFlashOverride == isManualOverride) {
      _tts.haptic(HapticKind.tap);
      final alreadyMsg = switch (mode) {
        FlashMode.torch => 'الفلاش يعمل بالفعل',
        FlashMode.off => 'الفلاش متوقف بالفعل',
        FlashMode.auto => 'الفلاش التلقائي مفعّل بالفعل',
        FlashMode.always => 'الفلاش يعمل بالفعل',
      };
      unawaited(_tts.speak(alreadyMsg, interrupt: true));
      return;
    }

    final bool ok = await _applyFlashMode(camera, mode);
    if (_disposed) return;
    if (!ok) {
      _tts.feedback(
        'تعذر التحكم في الفلاش على هذا الجهاز.',
        kind: HapticKind.warning,
      );
      return;
    }

    flashMode = mode;
    _hasManualFlashOverride = isManualOverride;
    _tts.haptic(HapticKind.tap);
    final spokenMsg = switch (mode) {
      FlashMode.torch => 'تم تشغيل الفلاش يدوياً',
      FlashMode.off => 'تم إيقاف الفلاش يدوياً',
      FlashMode.auto => 'تم تفعيل الفلاش التلقائي',
      FlashMode.always => 'تم تشغيل الفلاش يدوياً',
    };
    unawaited(_tts.speak(spokenMsg, interrupt: true));
    _notify();
  }

  /// تشغيل أو إطفاء فلاش الكاميرا يدوياً لحالة محددة (`torch` أو `off`).
  Future<void> setFlashEnabled(bool enabled) =>
      setFlashMode(enabled ? FlashMode.torch : FlashMode.off);

  /// يبدّل وضع الفلاش يدوياً بالترتيب: تلقائي ← تشغيل ← إيقاف ← تلقائي.
  Future<void> toggleFlash() {
    switch (flashMode) {
      case FlashMode.auto:
        return setFlashMode(FlashMode.torch);
      case FlashMode.torch:
      case FlashMode.always:
        return setFlashMode(FlashMode.off);
      case FlashMode.off:
        return setFlashMode(FlashMode.auto);
    }
  }

  /// تكرار آخر إجابة للمساعد الذكي أو آخر جملة نُطقت.
  Future<void> repeatAnswer() async {
    if (_disposed) return;
    _tts.haptic(HapticKind.tap);
    if (answer.trim().isNotEmpty) {
      await _tts.speak(answer);
    } else {
      await _tts.repeatLast();
    }
  }

  /// إيقاف الاستماع الصوتي النشط بأمان عند المقاطعة أو مغادرة الشاشة.
  Future<void> stopListeningIfActive() async {
    if (listening) {
      _spokenWords = '';
      await _stt.stopListening();
      listening = false;
      _notify();
    }
  }

  /// عند تصغير التطبيق أو إخفائه: إيقاف قراءة الإجابة (TTS)، إلغاء الاستماع الصوتي (STT)،
  /// إيقاف التنبيهات الصوتية، وإطفاء الفلاش ومعاينة الكاميرا فوراً وبالتوازي.
  Future<void> onAppPaused() async {
    if (_disposed) return;
    _isInBackground = true;
    final tasks = <Future<void>>[];
    if (listening || _stt.isListening) {
      _spokenWords = '';
      listening = false;
      tasks.add(_stt.cancelListeningSilently());
    }
    tasks.add(_audioAlert.stop());
    tasks.add(_tts.stop());
    tasks.add(_pauseHardwareTorch());
    tasks.add(CameraHelper.pausePreviewSafe(camera));
    _notify();
    await Future.wait<void>(tasks);
  }

  Future<void> _pauseHardwareTorch() async {
    await _applyFlashMode(camera, FlashMode.off);
    if (flashMode == FlashMode.torch) {
      flashMode = FlashMode.auto;
      _hasManualFlashOverride = false;
    }
  }

  Future<void> describeScene() => _executeAnalysis(
        preSpeech: 'جاري وصف المشهد، لحظة من فضلك',
        call: (bytes) => _cloud.describeScene(bytes),
      );

  Future<void> readText() => _executeAnalysis(
        preSpeech: 'جاري قراءة النص، لحظة من فضلك',
        call: (bytes) => _cloud.readText(bytes),
      );

  Future<void> readMedicine() => _executeAnalysis(
        preSpeech: 'جاري قراءة علبة الدواء، لحظة من فضلك',
        call: (bytes) => _cloud.readMedicine(bytes),
      );

  Future<void> readInvoice() => _executeAnalysis(
        preSpeech: 'جاري قراءة الفاتورة، لحظة من فضلك',
        call: (bytes) => _cloud.readInvoice(bytes),
      );

  Future<void> askByVoice() async {
    if (busy || _isInBackground || _tts.isAppInBackground) return;

    if (listening) {
      await _stt.stopListening();
      return;
    }

    await OfflineVoiceCommandService.instance.stopAndReleaseMicrophone();
    await _tts.stop();
    final bool micReady = await _stt.init();
    if (_disposed) return;

    if (!micReady) {
      final bool isMicPermissionDenied =
          _stt.microphoneDenied || _stt.microphonePermanentlyDenied;
      microphonePermissionDenied = isMicPermissionDenied;
      microphonePermissionPermanentlyDenied = _stt.microphonePermanentlyDenied;
      listening = false;
      final String msg = isMicPermissionDenied
          ? micPermissionDeniedMessage
          : 'تعذر تفعيل التعرف على الصوت. تأكد من توفر خدمة الصوت على الجهاز.';
      status = msg;
      _notify();
      unawaited(_audioAlert.playAlert('assets/audio/error_alert.wav'));
      await _tts.feedback(msg, kind: HapticKind.warning);
      return;
    }

    microphonePermissionDenied = false;
    microphonePermissionPermanentlyDenied = false;

    _tts.haptic(HapticKind.tap);
    await _audioAlert.playAlert('assets/audio/listen_start.wav');
    if (_disposed) return;

    _spokenWords = '';
    listening = true;
    answer = '';
    status = 'تحدث الآن، أنا أستمع…';
    _notify();

    await _stt.startListening(
      onResult: (String text) {
        if (_disposed) return;
        _spokenWords = text;
        if (text.trim().isNotEmpty) {
          status = 'سمعتك: $text';
          _notify();
        }
      },
      onDone: () async {
        if (_disposed || _isInBackground || _tts.isAppInBackground) {
          listening = false;
          _notify();
          return;
        }
        final String question = _spokenWords.trim();
        await _audioAlert.playAlert('assets/audio/listen_stop.wav');
        if (_disposed) return;

        listening = false;
        if (_stt.microphoneDenied || _stt.microphonePermanentlyDenied) {
          microphonePermissionDenied = true;
          microphonePermissionPermanentlyDenied =
              _stt.microphonePermanentlyDenied;
          status = micPermissionDeniedMessage;
          _notify();
          await _tts.feedback(
            micPermissionDeniedMessage,
            kind: HapticKind.warning,
          );
          return;
        }
        _notify();

        if (question.isEmpty) {
          final String msg = _stt.isSilenceTimeout
              ? 'انتهت مهلة الاستماع ولم أسمع صوتاً. اضغط "اسأل بصوتك" وحاول مجدداً.'
              : _stt.isNoMatch
                  ? 'لم أتمكن من تمييز سؤالك بوضوح. حاول التحدث بوضوح أكثر.'
                  : 'لم أسمع سؤالاً واضحاً. حاول مرة أخرى.';
          status = msg;
          _tts.feedback(msg, kind: HapticKind.warning);
          _notify();
          return;
        }

        await _executeAnalysis(
          preSpeech: 'سؤالك هو: $question. جاري التحليل',
          call: (bytes) => _cloud.describeScene(bytes, userQuestion: question),
        );
      },
    );
  }

  Future<void> _executeAnalysis({
    required String preSpeech,
    required Future<String> Function(Uint8List imageBytes) call,
  }) async {
    if (busy) return;
    if (listening) {
      _spokenWords = '';
      await _stt.stopListening();
      listening = false;
    }

    // إيقاف فوري للنموذج السحابي عند رفض إذن الكاميرا وعدم اختيار صورة من المعرض.
    if (!hasSelectedImage && !cameraReady && cameraPermissionDenied) {
      status =
          '$cameraPermissionDeniedSubtitle يمكنك أيضاً اختيار صورة من المعرض.';
      _notify();
      unawaited(_audioAlert.playAlert('assets/audio/error_alert.wav'));
      await _tts.feedback(
        '$cameraPermissionDeniedTitle. $cameraPermissionDeniedSubtitle',
        kind: HapticKind.warning,
      );
      return;
    }

    busy = true;
    answer = '';
    lastError = null;
    lastProvider = null;
    status = 'جارٍ الالتقاط والتحليل…';
    _notify();

    _tts.haptic(HapticKind.tap);

    final Uint8List? bytes = await _captureOrFallback();
    if (_disposed) return;

    if (bytes == null || bytes.isEmpty) {
      busy = false;
      status = cameraPermissionDenied
          ? '$cameraPermissionDeniedSubtitle يمكنك أيضاً اختيار صورة من المعرض.'
          : 'تعذر الحصول على صورة. وجّه الكاميرا أو اختر صورة من المعرض.';
      _notify();
      await _audioAlert.playAlert('assets/audio/error_alert.wav');
      await _tts.feedback(
        cameraPermissionDenied
            ? '$cameraPermissionDeniedTitle. $cameraPermissionDeniedSubtitle'
            : 'لم يتم التقاط صورة. وجّه الكاميرا أو اختر صورة من المعرض.',
        kind: HapticKind.warning,
      );
      return;
    }

    // إرسال الطلب السحابي بالتوازي مع نغمة المعالجة والنطق لتقليل زمن الانتظار
    final Future<String> responseFuture = call(bytes);
    unawaited(
      _audioAlert.playAlert('assets/audio/processing.wav').then((_) {
        if (busy && !_disposed && !_isInBackground && !_tts.isAppInBackground) {
          _tts.speak(preSpeech);
        }
      }),
    );

    final String result = await responseFuture;
    if (_disposed) return;

    final bool ok = !CloudAssistantService.isErrorMessage(result);
    busy = false;
    answer = result;
    lastProvider = _cloud.lastProvider;
    lastError = _cloud.lastError;
    status = ok ? 'وصلت الإجابة' : 'تعذر إكمال الطلب';
    _notify();

    if (_isInBackground || _tts.isAppInBackground) {
      return;
    }
    if (!ok) {
      await _audioAlert.playAlert('assets/audio/error_alert.wav');
    }
    _tts.haptic(ok ? HapticKind.success : HapticKind.warning);
    await _tts.speak(result);
  }

  /// يلتقط صورة من الكاميرا مع ضمان استخدام `FlashMode.auto` افتراضياً ما لم يفرض المستخدم `torch` أو `off`.
  @visibleForTesting
  Future<Uint8List?> captureCurrentImage() => _captureOrFallback();

  Future<Uint8List?> _captureOrFallback() async {
    // الأولوية للصورة المرفوعة/المختارة من المعرض حتى لا تُستبدل بصورة جديدة من الكاميرا.
    if (_selectedImageBytes != null && _selectedImageBytes!.isNotEmpty) {
      return _selectedImageBytes;
    }
    if (cameraReady) {
      try {
        // ضمان تفعيل الفلاش التلقائي أثناء الالتقاط ما لم يفرض المستخدم تشغيله أو إطفاءه يدوياً/صوتياً.
        if (!_hasManualFlashOverride) {
          await _applyFlashMode(camera, FlashMode.auto);
        }
        final XFile file = await camera!.takePicture();
        final Uint8List bytes = await file.readAsBytes();
        return bytes;
      } catch (e) {
        debugPrint('takePicture failed: $e');
        if (CameraHelper.isPermissionCameraException(e)) {
          await _enterCameraPermissionDenied(
            permanentlyDenied: false,
            announce: false,
          );
          return null;
        }
      }
    }
    if (cameraPermissionDenied) {
      return null;
    }
    try {
      final XFile? picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
      );
      if (picked != null) {
        final Uint8List bytes = await picked.readAsBytes();
        _selectedImageBytes = bytes;
        return bytes;
      }
    } catch (e) {
      debugPrint('fallback gallery pick failed: $e');
    }
    return null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> _safeDisposeCamera(CameraController? controller) async {
    if (controller == null) return;
    await _applyFlashMode(controller, FlashMode.off);
    try {
      await controller.dispose();
    } catch (_) {}
  }

  @override
  void dispose() {
    _disposed = true;
    flashMode = FlashMode.off;
    _hasManualFlashOverride = false;
    unawaited(_stt.cancelListeningSilently());
    unawaited(_audioAlert.dispose());
    final cam = camera;
    camera = null;
    unawaited(_safeDisposeCamera(cam));
    _tts.stop();
    super.dispose();
  }
}

// =============================================================================
// الشاشة
// =============================================================================
/// إجراء يبدأ تلقائياً عند فتح الشاشة (يُستخدم مع الأوامر الصوتية).
enum CloudInitialAction { none, describeScene, readText }

class CloudAskScreen extends StatefulWidget {
  const CloudAskScreen({
    super.key,
    this.initialAction = CloudInitialAction.none,
    this.viewModel,
  });

  static const Key previewContainerKey = Key('cloud_ask_preview_container');

  final CloudInitialAction initialAction;

  /// يتيح حقن ViewModel مخصص في اختبارات الواجهة فقط.
  final CloudAskViewModel? viewModel;

  @override
  State<CloudAskScreen> createState() => _CloudAskScreenState();
}

class _CloudAskScreenState extends State<CloudAskScreen>
    with WidgetsBindingObserver {
  late final CloudAskViewModel _vm;
  late final bool _ownsViewModel;

  @override
  void initState() {
    super.initState();
    _ownsViewModel = widget.viewModel == null;
    _vm = widget.viewModel ?? CloudAskViewModel();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_initViewModel());
  }

  Future<void> _initViewModel() async {
    await _vm.init();
    if (!mounted) return;
    if (widget.initialAction != CloudInitialAction.none) {
      await _runInitialAction();
      return;
    }
    if (_vm.cameraPermissionDenied && !_vm.hasSelectedImage) {
      return;
    }
    TtsHapticService.instance.speak(
      'اسأل المساعد الذكي. وجّه الكاميرا نحو ما تريد، ثم اختر: اسأل بصوتك، '
      'وصف المشهد، قراءة النص، قراءة دواء، أو قراءة فاتورة.',
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.hidden:
      case AppLifecycleState.paused:
      case AppLifecycleState.detached:
        unawaited(_vm.onAppPaused());
        break;
      case AppLifecycleState.resumed:
        unawaited(_vm.onAppResumed());
        break;
      case AppLifecycleState.inactive:
        // لا نوقف الجلسة على inactive حتى لا تتأثر نوافذ الأذونات أو منتقي المعرض.
        break;
    }
  }

  /// تنفيذ الأمر الصوتي (قراءة النص / وصف المشهد) بعد جاهزية الكاميرا.
  Future<void> _runInitialAction() async {
    if (widget.initialAction == CloudInitialAction.none) return;
    // مهلة قصيرة ليستقر تعريض الكاميرا قبل الالتقاط.
    await Future<void>.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    switch (widget.initialAction) {
      case CloudInitialAction.describeScene:
        await _vm.describeScene();
        break;
      case CloudInitialAction.readText:
        await _vm.readText();
        break;
      case CloudInitialAction.none:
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

  String _badgeLabel() {
    if (_vm.hasSelectedImage) {
      return 'صورة مختارة جاهزة للتحليل';
    }
    if (_vm.cameraPermissionDenied) {
      return CloudAskViewModel.cameraPermissionRequiredBadge;
    }
    if ((_vm.lastProvider != null && _vm.lastProvider!.isNotEmpty) ||
        CloudAssistantService.instance.isConfigured) {
      return 'المساعد الذكي متصل وجاهز';
    }
    return 'المساعد الذكي غير متاح حالياً';
  }

  static const List<VoiceGuideItem> _contextualGuideItems = <VoiceGuideItem>[
    VoiceGuideItem(
      phrase: 'صف المشهد',
      aliases: <String>['اوصف المشهد'],
      description: 'التقاط صورة ووصف تفصيلي لما أمامك',
      intent: VoiceCommandIntent.aiDescribeScene,
    ),
    VoiceGuideItem(
      phrase: 'اقرأ النص',
      aliases: <String>['قراءة النص'],
      description: 'قراءة النصوص المكتوبة الظاهرة في الكاميرا',
      intent: VoiceCommandIntent.aiReadText,
    ),
    VoiceGuideItem(
      phrase: 'أعد / كرر',
      aliases: <String>['أعد الإجابة', 'كرر الإجابة'],
      description: 'إعادة قراءة آخر إجابة للمساعد الذكي',
      intent: VoiceCommandIntent.aiRepeat,
    ),
    VoiceGuideItem(
      phrase: 'شغل الفلاش',
      description: 'تشغيل فلاش الكاميرا يدوياً قبل التصوير',
      intent: VoiceCommandIntent.exploreFlashOn,
    ),
    VoiceGuideItem(
      phrase: 'طف الفلاش',
      description: 'إطفاء فلاش الكاميرا يدوياً',
      intent: VoiceCommandIntent.exploreFlashOff,
    ),
    VoiceGuideItem(
      phrase: 'فلاش تلقائي',
      description: 'إعادة الفلاش إلى الوضع التلقائي',
      intent: VoiceCommandIntent.exploreFlashAuto,
    ),
  ];

  String _flashSemanticLabel() {
    switch (_vm.flashMode) {
      case FlashMode.auto:
        return 'الفلاش تلقائي، اضغط لتشغيل الفلاش';
      case FlashMode.torch:
      case FlashMode.always:
        return 'الفلاش يعمل، اضغط لإيقاف الفلاش';
      case FlashMode.off:
        return 'الفلاش متوقف، اضغط لتفعيل الفلاش التلقائي';
    }
  }

  IconData _flashIcon() {
    switch (_vm.flashMode) {
      case FlashMode.auto:
        return Icons.flash_auto_rounded;
      case FlashMode.torch:
      case FlashMode.always:
        return Icons.flash_on_rounded;
      case FlashMode.off:
        return Icons.flash_off_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final secondaryBorder =
        extras.isHighContrast ? scheme.primary : scheme.secondary;

    return VoiceCommandScope(
      screenId: VoiceScreenId.aiAssistant,
      screenTitle: 'المساعد الذكي',
      showMicBar: false,
      handlers: <VoiceCommandIntent, VoiceCommandCallback>{
        VoiceCommandIntent.aiDescribeScene: () => _vm.describeScene(),
        VoiceCommandIntent.aiReadText: () => _vm.readText(),
        VoiceCommandIntent.aiRepeat: () => _vm.repeatAnswer(),
        VoiceCommandIntent.exploreFlashAuto: () =>
            _vm.setFlashMode(FlashMode.auto),
        VoiceCommandIntent.exploreFlashOn: () => _vm.setFlashEnabled(true),
        VoiceCommandIntent.exploreFlashOff: () => _vm.setFlashEnabled(false),
      },
      guideItems: _contextualGuideItems,
      onBeforeLeave: () => _vm.stopListeningIfActive(),
      onInterrupt: () => _vm.stopListeningIfActive(),
      helpText:
          'أنت في المساعد الذكي. يمكنك الضغط مطولاً وقول: صف المشهد، اقرأ النص، '
          'أعد أو كرر، شغل الفلاش، طف الفلاش، فلاش تلقائي، أو أوامر التنقل مثل استكشاف المحيط، العائلة، الإعدادات، رجوع، وتوقف لإيقاف الصوت فوراً.',
      child: ListenableBuilder(
      listenable: _vm,
      builder: (context, _) {
        final bool showCameraPermissionPrompt =
            _vm.selectedImageBytes == null &&
                !_vm.cameraReady &&
                _vm.cameraPermissionDenied;
        final Widget viewportContent;
        if (_vm.selectedImageBytes != null) {
          // الصورة المرفوعة تملأ كامل صندوق المعاينة بدون هوامش أو حواف سوداء.
          viewportContent = Semantics(
            label: 'معاينة الصورة المختارة',
            excludeSemantics: true,
            child: SizedBox.expand(
              child: Image.memory(
                _vm.selectedImageBytes!,
                fit: BoxFit.cover,
                width: double.infinity,
                height: double.infinity,
                gaplessPlayback: true,
              ),
            ),
          );
        } else if (_vm.cameraReady) {
          viewportContent = Semantics(
            label: 'معاينة الكاميرا المباشرة',
            excludeSemantics: true,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final double ar = CameraHelper.portraitAspectRatio(_vm.camera!);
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
                      child: CameraPreview(_vm.camera!),
                    ),
                  ),
                );
              },
            ),
          );
        } else if (showCameraPermissionPrompt) {
          viewportContent = PermissionGuardPanel(
            icon: Icons.no_photography_rounded,
            title: CloudAskViewModel.cameraPermissionDeniedTitle,
            subtitle: CloudAskViewModel.cameraPermissionDeniedSubtitle,
            secondaryHint: _vm.cameraPermissionPermanentlyDenied
                ? 'سيتم فتح إعدادات التطبيق لتفعيل الإذن، أو يمكنك اختيار صورة من المعرض.'
                : 'يمكنك أيضاً اختيار صورة من المعرض في الشريط العلوي.',
            actionLabel: 'تفعيل إذن الكاميرا',
            actionIcon: _vm.cameraPermissionPermanentlyDenied
                ? Icons.settings_rounded
                : Icons.videocam_rounded,
            actionHint: _vm.cameraPermissionPermanentlyDenied
                ? 'يفتح إعدادات التطبيق لتفعيل إذن الكاميرا'
                : 'يطلب منح إذن الكاميرا لاستخدام المساعد الذكي',
            onAction: _vm.requestCameraPermissionOrOpenSettings,
          );
        } else {
          viewportContent = Semantics(
            label: 'معاينة الكاميرا غير متاحة',
            excludeSemantics: true,
            child: Container(
              color: scheme.surface,
              alignment: Alignment.center,
              child: Icon(
                Icons.videocam_off_rounded,
                size: 56,
                color: extras.subtleText,
              ),
            ),
          );
        }

        final flashLabel = _flashSemanticLabel();
        final flashActiveHighlight =
            _vm.flashMode == FlashMode.torch || _vm.flashMode == FlashMode.auto;

        return Scaffold(
          appBar: AppBar(
            title: const Text('اسأل المساعد الذكي'),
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
                hint: 'يبدّل وضع فلاش الكاميرا بين تلقائي وتشغيل وإيقاف',
                excludeSemantics: true,
                child: IconButton(
                  tooltip: flashLabel,
                  icon: Icon(
                    _flashIcon(),
                    color: flashActiveHighlight
                        ? scheme.primary
                        : scheme.onSurface,
                  ),
                  iconSize: 26,
                  onPressed: (_vm.busy || _vm.listening || _vm.hasSelectedImage)
                      ? null
                      : _vm.toggleFlash,
                ),
              ),
              Semantics(
                button: true,
                label: 'اختيار صورة من المعرض',
                hint: 'يفتح معرض الصور لاختيار صورة محفوظة لتحليلها',
                excludeSemantics: true,
                child: IconButton(
                  tooltip: 'اختيار صورة من المعرض',
                  icon: const Icon(Icons.photo_library_rounded),
                  iconSize: 26,
                  onPressed: (_vm.busy || _vm.listening)
                      ? null
                      : _vm.pickFromGallery,
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // شريط الحالة ودليل الأوامر خارج نافذة المعاينة لإبقاء الكاميرا/الصورة نظيفة 100%
                  Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: AiBadge(
                            text: _badgeLabel(),
                            icon: _vm.hasSelectedImage
                                ? Icons.image_rounded
                                : (_vm.cameraPermissionDenied
                                    ? Icons.no_photography_rounded
                                    : Icons.cloud_done),
                            isWarning: !_vm.hasSelectedImage &&
                                _vm.cameraPermissionDenied,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Semantics(
                        button: true,
                        label: 'دليل الأوامر الصوتية في المساعد الذكي',
                        hint:
                            'اضغط لعرض أوامر هذه الشاشة، أو اضغط مطولاً للتحدث بأمر صوتي',
                        excludeSemantics: true,
                        onTap: () => VoiceGuideSheet.show(context),
                        child: Material(
                          color: scheme.surface,
                          shape: StadiumBorder(
                            side: BorderSide(
                              color: extras.isHighContrast
                                  ? scheme.primary
                                  : scheme.outline,
                              width: extras.interactiveBorderWidth,
                            ),
                          ),
                          child: InkWell(
                            customBorder: const StadiumBorder(),
                            onTap: () => VoiceGuideSheet.show(context),
                            onLongPress: () =>
                                OfflineVoiceCommandService.instance.activate(),
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minWidth: 48,
                                minHeight: 48,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      Icons.help_outline_rounded,
                                      size: 20,
                                      color: scheme.primary,
                                    ),
                                    const SizedBox(width: 6),
                                    Text(
                                      'الأوامر',
                                      style: theme.textTheme.bodyMedium
                                          ?.copyWith(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // نافذة الكاميرا / الصورة المرفوعة — نظيفة تماماً دون أي عناصر عائمة فوقها
                  Expanded(
                    child: ClipRRect(
                      key: CloudAskScreen.previewContainerKey,
                      borderRadius: BorderRadius.circular(AppConstants.radius),
                      child: SizedBox.expand(child: viewportContent),
                    ),
                  ),

                  if (_vm.hasSelectedImage) ...[
                    const SizedBox(height: 8),
                    Semantics(
                      button: true,
                      label: 'العودة للكاميرا',
                      hint: 'يزيل الصورة المختارة ويعيد معاينة الكاميرا المباشرة',
                      excludeSemantics: true,
                      onTap: _vm.returnToCamera,
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: const Size(double.infinity, 50),
                            backgroundColor: scheme.secondary,
                            foregroundColor: scheme.onSecondary,
                            side: extras.isHighContrast
                                ? BorderSide(color: scheme.primary, width: 2)
                                : null,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: _vm.busy ? null : _vm.returnToCamera,
                          icon: const Icon(Icons.videocam_rounded, size: 22),
                          label: const Text(
                            'العودة للكاميرا',
                            style: TextStyle(
                              fontSize: 16.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 8),
                  // بطاقة الحالة/الإجابة قابلة للتمرير بارتفاع متوازن لا يضغط المعاينة
                  ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: 54,
                      maxHeight: _vm.answer.isEmpty ? 82 : 140,
                    ),
                    child: Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surface,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: secondaryBorder,
                          width: extras.interactiveBorderWidth,
                        ),
                      ),
                      child: Semantics(
                        liveRegion: true,
                        label: _vm.answer.isEmpty
                            ? _vm.status
                            : 'الإجابة: ${_vm.answer}',
                        excludeSemantics: true,
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_vm.busy || _vm.listening)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: LinearProgressIndicator(
                                    color: scheme.primary,
                                  ),
                                ),
                              Text(
                                _vm.answer.isEmpty ? _vm.status : _vm.answer,
                                style: theme.textTheme.bodyLarge?.copyWith(
                                  fontSize: 16.5,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),

                  if (_vm.microphonePermissionDenied) ...[
                    const SizedBox(height: 8),
                    PermissionWarningBanner(
                      icon: Icons.mic_off_rounded,
                      title: 'إذن الميكروفون غير مفعّل',
                      subtitle: CloudAskViewModel.micPermissionDeniedMessage,
                      actionLabel: 'تفعيل إذن الميكروفون',
                      actionHint: _vm.microphonePermissionPermanentlyDenied
                          ? 'يفتح إعدادات التطبيق لتفعيل إذن الميكروفون'
                          : 'يطلب منح إذن الميكروفون للتحدث بسؤالك',
                      onAction: _vm.requestMicrophonePermissionOrOpenSettings,
                    ),
                  ],

                  const SizedBox(height: 8),
                  // الزر الصوتي الرئيسي (≥ 64dp)
                  _CompactCloudActionButton(
                    minHeight: 64,
                    icon: _vm.listening ? Icons.stop_circle : Icons.mic,
                    label: _vm.listening ? 'إيقاف الاستماع' : 'اسأل بصوتك',
                    hint: 'تتحدث بسؤالك ويجيبك المساعد عن الصورة',
                    background: _vm.listening ? scheme.error : scheme.primary,
                    foreground:
                        _vm.listening ? scheme.onError : scheme.onPrimary,
                    borderColor:
                        extras.isHighContrast ? scheme.onSurface : null,
                    onPressed: _vm.busy ? null : _vm.askByVoice,
                  ),

                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _CompactCloudActionButton(
                          minHeight: 50,
                          icon: Icons.image_search,
                          label: 'صِف المشهد',
                          hint: 'يلتقط صورة ويصف لك ما أمامك',
                          background: scheme.surface,
                          foreground: scheme.onSurface,
                          iconColor: theme.brightness == Brightness.light
                              ? scheme.secondary
                              : scheme.primary,
                          borderColor: secondaryBorder,
                          onPressed: (_vm.busy || _vm.listening)
                              ? null
                              : _vm.describeScene,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _CompactCloudActionButton(
                          minHeight: 50,
                          icon: Icons.text_fields,
                          label: 'اقرأ النص',
                          hint: 'يقرأ لك النص الظاهر في الصورة',
                          background: scheme.surface,
                          foreground: scheme.onSurface,
                          iconColor: theme.brightness == Brightness.light
                              ? scheme.secondary
                              : scheme.primary,
                          borderColor: secondaryBorder,
                          onPressed: (_vm.busy || _vm.listening)
                              ? null
                              : _vm.readText,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _CompactCloudActionButton(
                          minHeight: 50,
                          icon: Icons.medication,
                          label: 'قراءة دواء',
                          hint: 'يقرأ اسم الدواء والجرعة وتاريخ الصلاحية',
                          background: scheme.surface,
                          foreground: scheme.onSurface,
                          iconColor: scheme.primary,
                          borderColor: extras.isHighContrast
                              ? scheme.primary
                              : scheme.outline,
                          onPressed: (_vm.busy || _vm.listening)
                              ? null
                              : _vm.readMedicine,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _CompactCloudActionButton(
                          minHeight: 50,
                          icon: Icons.receipt_long,
                          label: 'قراءة فاتورة',
                          hint: 'يقرأ اسم المتجر والمبلغ الإجمالي والأصناف',
                          background: scheme.surface,
                          foreground: scheme.onSurface,
                          iconColor: theme.brightness == Brightness.light
                              ? scheme.secondary
                              : scheme.primary,
                          borderColor: extras.isHighContrast
                              ? scheme.primary
                              : scheme.outline,
                          onPressed: (_vm.busy || _vm.listening)
                              ? null
                              : _vm.readInvoice,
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

class _CompactCloudActionButton extends StatelessWidget {
  const _CompactCloudActionButton({
    required this.icon,
    required this.label,
    required this.hint,
    required this.background,
    required this.foreground,
    required this.onPressed,
    this.iconColor,
    this.borderColor,
    this.minHeight = 50,
  });

  final IconData icon;
  final String label;
  final String hint;
  final Color background;
  final Color foreground;
  final Color? iconColor;
  final Color? borderColor;
  final VoidCallback? onPressed;
  final double minHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final extras = BasiraThemeExtras.of(context);
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(14);
    final effectiveBorder = borderColor ?? background;
    final borderWidth =
        extras.isHighContrast ? 2.0 : (borderColor != null ? 1.5 : 1.0);

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      hint: hint,
      excludeSemantics: true,
      onTap: enabled ? onPressed : null,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.5,
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: BorderSide(color: effectiveBorder, width: borderWidth),
          ),
          child: InkWell(
            borderRadius: radius,
            onTap: enabled ? onPressed : null,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: minHeight,
                minWidth: double.infinity,
              ),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(icon, size: 22, color: iconColor ?? foreground),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: minHeight >= 60 ? 18 : 15.5,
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
      ),
    );
  }
}
