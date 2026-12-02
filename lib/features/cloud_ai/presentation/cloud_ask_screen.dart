import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/camera_helper.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../services/cloud_assistant_service.dart';
import '../../../services/local_audio_alert_service.dart';
import '../../../services/stt_service.dart';

// =============================================================================
// ViewModel (MVVM) — مربوط بالخدمة السحابية الفعلية (Groq Vision + Gemini Fallback)
// =============================================================================
class CloudAskViewModel extends ChangeNotifier {
  final CloudAssistantService _cloud = CloudAssistantService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;
  final SttService _stt = SttService();
  final LocalAudioAlertService _audioAlert = LocalAudioAlertService();
  final ImagePicker _imagePicker = ImagePicker();

  CameraController? camera;
  Uint8List? selectedImageBytes;
  bool busy = false;
  bool listening = false;
  bool _disposed = false;
  String _spokenWords = '';

  String status =
      'اختر ما تريد: وصف المشهد، قراءة نص، قراءة دواء أو فاتورة، أو اسأل بصوتك';
  String answer = '';
  String? lastProvider;
  String? lastError;

  bool get cameraReady => camera != null && camera!.value.isInitialized;

  Future<void> init() async {
    final granted = await CameraHelper.ensureCameraPermission();
    if (!granted) {
      status =
          'إذن الكاميرا غير ممنوح. يمكنك منح الإذن أو اختيار صورة من المعرض.';
      _tts.speak('إذن الكاميرا غير ممنوح. يمكنك اختيار صورة من المعرض.');
      _notify();
      return;
    }
    camera = await CameraHelper.openBackCamera(preset: ResolutionPreset.high);
    if (camera == null) {
      status = 'الكاميرا غير متاحة حالياً. يمكنك اختيار صورة من المعرض.';
    }
    _notify();
  }

  /// اختيار صورة من المعرض (مفيد لقراءة فاتورة محفوظة أو عند غياب الكاميرا).
  Future<void> pickFromGallery() async {
    if (busy || listening) return;
    try {
      final XFile? picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
      );
      if (picked == null) return;
      final Uint8List bytes = await picked.readAsBytes();
      selectedImageBytes = bytes;
      answer = '';
      lastError = null;
      status = 'تم اختيار الصورة. اختر نوع التحليل أو اسأل بصوتك.';
      _tts.feedback('تم اختيار الصورة بنجاح', kind: HapticKind.success);
      _notify();
    } catch (e) {
      debugPrint('pickFromGallery failed: $e');
      await _audioAlert.playAlert('assets/audio/error_alert.wav');
      _tts.feedback('تعذر اختيار الصورة من المعرض', kind: HapticKind.warning);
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
    if (busy) return;

    if (listening) {
      await _stt.stopListening();
      return;
    }

    await _tts.stop();
    final bool micReady = await _stt.init();
    if (_disposed) return;

    if (!micReady) {
      status = 'تعذر تفعيل الميكروفون، يرجى التحقق من الصلاحية.';
      _notify();
      await _audioAlert.playAlert('assets/audio/error_alert.wav');
      await _tts.feedback(
        'تعذر تفعيل الميكروفون، يرجى التحقق من الصلاحية.',
        kind: HapticKind.warning,
      );
      return;
    }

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
        if (_disposed) return;
        final String question = _spokenWords.trim();
        await _audioAlert.playAlert('assets/audio/listen_stop.wav');
        if (_disposed) return;

        listening = false;
        _notify();

        if (question.isEmpty) {
          status = 'لم أسمع سؤالاً واضحاً. حاول مرة أخرى.';
          _tts.feedback(
            'لم أسمع سؤالاً. حاول مرة أخرى.',
            kind: HapticKind.warning,
          );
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
      status = 'تعذر الحصول على صورة. وجّه الكاميرا أو اختر صورة من المعرض.';
      _notify();
      await _audioAlert.playAlert('assets/audio/error_alert.wav');
      await _tts.feedback(
        'لم يتم التقاط صورة. وجّه الكاميرا أو اختر صورة من المعرض.',
        kind: HapticKind.warning,
      );
      return;
    }

    // إرسال الطلب السحابي بالتوازي مع نغمة المعالجة والنطق لتقليل زمن الانتظار
    final Future<String> responseFuture = call(bytes);
    unawaited(
      _audioAlert.playAlert('assets/audio/processing.wav').then((_) {
        if (busy && !_disposed) {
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

    if (!ok) {
      await _audioAlert.playAlert('assets/audio/error_alert.wav');
    }
    _tts.haptic(ok ? HapticKind.success : HapticKind.warning);
    await _tts.speak(result);
  }

  Future<Uint8List?> _captureOrFallback() async {
    if (cameraReady) {
      try {
        final XFile file = await camera!.takePicture();
        final Uint8List bytes = await file.readAsBytes();
        selectedImageBytes = bytes;
        return bytes;
      } catch (e) {
        debugPrint('takePicture failed: $e');
      }
    }
    if (selectedImageBytes != null && selectedImageBytes!.isNotEmpty) {
      return selectedImageBytes;
    }
    try {
      final XFile? picked = await _imagePicker.pickImage(
        source: ImageSource.gallery,
      );
      if (picked != null) {
        final Uint8List bytes = await picked.readAsBytes();
        selectedImageBytes = bytes;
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

  @override
  void dispose() {
    _disposed = true;
    unawaited(_stt.stopListening());
    unawaited(_audioAlert.dispose());
    camera?.dispose();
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
  });

  final CloudInitialAction initialAction;

  @override
  State<CloudAskScreen> createState() => _CloudAskScreenState();
}

class _CloudAskScreenState extends State<CloudAskScreen> {
  final CloudAskViewModel _vm = CloudAskViewModel();

  @override
  void initState() {
    super.initState();
    _vm.init().then((_) => _runInitialAction());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (widget.initialAction != CloudInitialAction.none) return;
      TtsHapticService.instance.speak(
        'اسأل المساعد الذكي. وجّه الكاميرا نحو ما تريد، ثم اختر: اسأل بصوتك، '
        'وصف المشهد، قراءة النص، قراءة دواء، أو قراءة فاتورة.',
      );
    });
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
    _vm.dispose();
    super.dispose();
  }

  String _badgeLabel() {
    if (_vm.lastProvider != null && _vm.lastProvider!.isNotEmpty) {
      return 'ذكاء اصطناعي سحابي متصل · ${_vm.lastProvider}';
    }
    if (CloudAssistantService.instance.isConfigured) {
      return 'ذكاء اصطناعي سحابي متصل (Groq & Gemini)';
    }
    return 'ذكاء اصطناعي سحابي (بانتظار ضبط المفاتيح)';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _vm,
      builder: (context, _) {
        return Scaffold(
          appBar: AppBar(
            title: const Text('اسأل المساعد الذكي'),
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
            actions: [
              Semantics(
                button: true,
                label: 'اختيار صورة من المعرض',
                hint: 'يفتح معرض الصور لاختيار صورة محفوظة لتحليلها',
                excludeSemantics: true,
                child: IconButton(
                  icon: const Icon(Icons.photo_library),
                  iconSize: 30,
                  onPressed: (_vm.busy || _vm.listening)
                      ? null
                      : _vm.pickFromGallery,
                ),
              ),
            ],
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppConstants.screenPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AiBadge(text: _badgeLabel(), icon: Icons.cloud_done),
                  const SizedBox(height: AppConstants.spacing),
                  Expanded(
                    flex: 3,
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(AppConstants.radius),
                      child: Container(
                        color: AppColors.surface,
                        child: _vm.cameraReady
                            ? ExcludeSemantics(
                                child: FittedBox(
                                  fit: BoxFit.cover,
                                  clipBehavior: Clip.hardEdge,
                                  child: SizedBox(
                                    width:
                                        _vm.camera!.value.previewSize!.height,
                                    height:
                                        _vm.camera!.value.previewSize!.width,
                                    child: CameraPreview(_vm.camera!),
                                  ),
                                ),
                              )
                            : _vm.selectedImageBytes != null
                                ? ExcludeSemantics(
                                    child: Image.memory(
                                      _vm.selectedImageBytes!,
                                      fit: BoxFit.contain,
                                    ),
                                  )
                                : const Center(
                                    child: Icon(
                                      Icons.videocam_off,
                                      size: 56,
                                      color: AppColors.textSecondary,
                                    ),
                                  ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppConstants.spacing),
                  Expanded(
                    flex: 3,
                    child: InfoCard(
                      borderColor: AppColors.sky,
                      child: Semantics(
                        liveRegion: true,
                        label: _vm.answer.isEmpty
                            ? _vm.status
                            : 'الإجابة: ${_vm.answer}',
                        excludeSemantics: true,
                        child: SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_vm.busy || _vm.listening)
                                const Padding(
                                  padding: EdgeInsets.only(bottom: 8),
                                  child: LinearProgressIndicator(
                                    color: AppColors.yellow,
                                  ),
                                ),
                              Text(
                                _vm.answer.isEmpty ? _vm.status : _vm.answer,
                                style: theme.textTheme.bodyLarge,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: AppConstants.spacing),
                  BigActionButton(
                    icon: _vm.listening ? Icons.stop_circle : Icons.mic,
                    label: _vm.listening ? 'إيقاف الاستماع' : 'اسأل بصوتك',
                    hint: 'تتحدث بسؤالك ويجيبك المساعد عن الصورة',
                    background: _vm.listening
                        ? AppColors.danger
                        : AppColors.yellow,
                    speakOnPress: '',
                    onPressed: _vm.busy ? null : _vm.askByVoice,
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: BigActionButton(
                          icon: Icons.image_search,
                          label: 'صِف المشهد',
                          hint: 'يلتقط صورة ويصف لك ما أمامك',
                          background: AppColors.sky,
                          speakOnPress: '',
                          onPressed: (_vm.busy || _vm.listening)
                              ? null
                              : _vm.describeScene,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: BigActionButton(
                          icon: Icons.text_fields,
                          label: 'اقرأ النص',
                          hint: 'يقرأ لك النص الظاهر في الصورة',
                          background: AppColors.surfaceHigh,
                          foreground: AppColors.sky,
                          borderColor: AppColors.sky,
                          speakOnPress: '',
                          onPressed: (_vm.busy || _vm.listening)
                              ? null
                              : _vm.readText,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: BigActionButton(
                          icon: Icons.medication,
                          label: 'قراءة دواء',
                          hint: 'يقرأ اسم الدواء والجرعة وتاريخ الصلاحية',
                          background: AppColors.surfaceHigh,
                          foreground: AppColors.yellow,
                          borderColor: AppColors.yellow,
                          speakOnPress: '',
                          onPressed: (_vm.busy || _vm.listening)
                              ? null
                              : _vm.readMedicine,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: BigActionButton(
                          icon: Icons.receipt_long,
                          label: 'قراءة فاتورة',
                          hint: 'يقرأ اسم المتجر والمبلغ الإجمالي والأصناف',
                          background: AppColors.surfaceHigh,
                          foreground: AppColors.sky,
                          borderColor: AppColors.sky,
                          speakOnPress: '',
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
    );
  }
}
