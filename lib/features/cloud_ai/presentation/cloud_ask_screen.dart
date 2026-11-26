import 'dart:async';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:speech_to_text/speech_to_text.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/camera_helper.dart';
import '../../../core/services/cloud_assistant_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';

// =============================================================================
// ViewModel (MVVM)
// =============================================================================
class CloudAskViewModel extends ChangeNotifier {
  final CloudAssistantService _cloud = CloudAssistantService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;
  final SpeechToText _stt = SpeechToText();

  CameraController? camera;
  bool busy = false;
  bool listening = false;
  bool _disposed = false;

  String status = 'اختر ما تريد: وصف المشهد، قراءة نص، أو اسأل بصوتك';
  String answer = '';
  bool answerIsDemo = false;

  bool get cameraReady => camera != null && camera!.value.isInitialized;

  Future<void> init() async {
    final granted = await CameraHelper.ensureCameraPermission();
    if (!granted) {
      status = 'إذن الكاميرا غير ممنوح. لن أستطيع التقاط صورة.';
      _tts.speak('إذن الكاميرا غير ممنوح.');
      _notify();
      return;
    }
    camera = await CameraHelper.openBackCamera(preset: ResolutionPreset.high);
    if (camera == null) {
      status = 'لا توجد كاميرا متاحة. سأعمل بدون صورة.';
    }
    _notify();
  }

  Future<void> describeScene() => _run(CloudTask.describeScene);
  Future<void> readText() => _run(CloudTask.readText);

  Future<void> askByVoice() async {
    if (busy) return;
    busy = true;
    status = 'تحدث الآن، أنا أستمع…';
    _notify();
    final question = await _listen();
    busy = false;
    if (question == null || question.trim().isEmpty) {
      status = 'لم أسمع سؤالاً. حاول مرة أخرى.';
      _tts.haptic(HapticKind.warning);
      _tts.speak('لم أسمع سؤالاً. حاول مرة أخرى.');
      _notify();
      return;
    }
    await _run(CloudTask.askQuestion, question: question);
  }

  Future<void> _run(CloudTask task, {String? question}) async {
    if (busy && task != CloudTask.askQuestion) return;
    busy = true;
    answer = '';
    status = 'جارٍ الالتقاط والتحليل…';
    _notify();
    _tts.haptic(HapticKind.tap);
    _tts.speak('جارٍ التحليل، لحظة من فضلك');

    final bytes = await _capture();
    final result = await _cloud.ask(
      task: task,
      imageBytes: bytes,
      question: question,
    );

    busy = false;
    answer = result.text;
    answerIsDemo = result.isDemo;
    status = result.ok ? 'وصلت الإجابة' : 'تعذر إكمال الطلب';
    _tts.haptic(result.ok ? HapticKind.success : HapticKind.warning);
    _tts.speak(result.text);
    _notify();
  }

  Future<Uint8List?> _capture() async {
    if (!cameraReady) return null;
    try {
      final file = await camera!.takePicture();
      return await file.readAsBytes();
    } catch (e) {
      debugPrint('takePicture failed: $e');
      return null;
    }
  }

  /// إدخال صوتي عربي (speech_to_text). يعيد النص النهائي أو null.
  Future<String?> _listen() async {
    try {
      final available = await _stt.initialize(
        onError: (e) => debugPrint('STT error: ${e.errorMsg}'),
        onStatus: (s) => debugPrint('STT status: $s'),
      );
      if (!available) {
        _tts.speak('الإدخال الصوتي غير متاح على هذا الجهاز.');
        return null;
      }
      await _tts.speak('تحدث الآن');
      // نترك النطق ينتهي حتى لا يلتقط الميكروفون صوت التطبيق نفسه.
      await Future<void>.delayed(const Duration(milliseconds: 1200));

      final completer = Completer<String>();
      listening = true;
      _notify();
      await _stt.listen(
        onResult: (r) {
          if (r.finalResult && !completer.isCompleted) {
            completer.complete(r.recognizedWords);
          }
        },
        listenOptions: SpeechListenOptions(
          localeId: 'ar_SA',
          listenFor: const Duration(seconds: 12),
          pauseFor: const Duration(seconds: 3),
        ),
      );
      final text = await completer.future.timeout(
        const Duration(seconds: 16),
        onTimeout: () => _stt.lastRecognizedWords,
      );
      await _stt.stop();
      return text;
    } catch (e) {
      debugPrint('listen failed: $e');
      return null;
    } finally {
      listening = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    try {
      _stt.cancel();
    } catch (_) {}
    camera?.dispose();
    _tts.stop();
    super.dispose();
  }
}

// =============================================================================
// الشاشة
// =============================================================================
class CloudAskScreen extends StatefulWidget {
  const CloudAskScreen({super.key});

  @override
  State<CloudAskScreen> createState() => _CloudAskScreenState();
}

class _CloudAskScreenState extends State<CloudAskScreen> {
  final CloudAskViewModel _vm = CloudAskViewModel();

  @override
  void initState() {
    super.initState();
    _vm.init();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      TtsHapticService.instance.speak(
        'اسأل المساعد الذكي. وجّه الكاميرا نحو ما تريد، ثم اختر: وصف المشهد، '
        'أو قراءة النص، أو اسأل بصوتك.',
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
          ),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(AppConstants.screenPadding),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AiBadge(
                    text: CloudAssistantService.instance.isConfigured
                        ? 'ذكاء اصطناعي سحابي متصل'
                        : 'ذكاء اصطناعي سحابي (تجريبي: لم يُربط بعد)',
                    icon: Icons.cloud,
                  ),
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
                            : const Center(
                                child: Icon(Icons.videocam_off,
                                    size: 56, color: AppColors.textSecondary),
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
                        liveRegion: false,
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
                    icon: Icons.mic,
                    label: 'اسأل بصوتك',
                    hint: 'تتحدث بسؤالك ويجيبك المساعد عن الصورة',
                    background: AppColors.yellow,
                    onPressed: _vm.busy ? null : _vm.askByVoice,
                  ),
                  const SizedBox(height: AppConstants.spacing),
                  BigActionButton(
                    icon: Icons.image_search,
                    label: 'صِف المشهد بالتفصيل',
                    hint: 'يلتقط صورة ويصف لك ما أمامك',
                    background: AppColors.sky,
                    onPressed: _vm.busy ? null : _vm.describeScene,
                  ),
                  const SizedBox(height: AppConstants.spacing),
                  BigActionButton(
                    icon: Icons.text_fields,
                    label: 'اقرأ النص',
                    hint: 'يقرأ لك النص الظاهر مثل اسم دواء أو فاتورة',
                    background: AppColors.surfaceHigh,
                    foreground: AppColors.sky,
                    borderColor: AppColors.sky,
                    onPressed: _vm.busy ? null : _vm.readText,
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
