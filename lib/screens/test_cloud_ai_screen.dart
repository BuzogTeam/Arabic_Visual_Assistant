import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/cloud_assistant_service.dart';
import '../services/local_audio_alert_service.dart';
import '../services/stt_service.dart';
import '../services/tts_service.dart';
import '../theme/app_theme.dart';

class TestCloudAiScreen extends StatefulWidget {
  const TestCloudAiScreen({super.key});

  @override
  State<TestCloudAiScreen> createState() => _TestCloudAiScreenState();
}

class _TestCloudAiScreenState extends State<TestCloudAiScreen> {
  final CloudAssistantService _cloudAssistantService = CloudAssistantService();
  final TtsService _ttsService = TtsService();
  final SttService _sttService = SttService();
  final LocalAudioAlertService _audioAlertService = LocalAudioAlertService();
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _questionController = TextEditingController(
    text: 'ماذا يوجد أمامي؟',
  );

  Uint8List? _selectedImageBytes;
  bool _isLoading = false;
  bool _isListening = false;
  bool _forceGemini = false;
  String _spokenText = '';
  String? _lastResponseText;
  String? _lastActionTitle;

  @override
  void dispose() {
    _ttsService.stop();
    _sttService.stopListening();
    _questionController.dispose();
    _audioAlertService.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? pickedFile = await _imagePicker.pickImage(source: source);
      if (pickedFile != null) {
        final Uint8List bytes = await pickedFile.readAsBytes();
        if (!mounted) return;
        setState(() {
          _selectedImageBytes = bytes;
          _lastResponseText = null;
          _lastActionTitle = null;
          _cloudAssistantService.lastError = null;
          _cloudAssistantService.lastProvider = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      await _audioAlertService.playAlertThenSpeak(
        'assets/audio/error_alert.wav',
        'تعذر اختيار الصورة',
        _ttsService,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر اختيار الصورة: $e')),
      );
    }
  }

  bool _ensureImageSelected() {
    if (_selectedImageBytes == null) {
      const String alertMessage = 'يرجى التقاط أو اختيار صورة أولاً';
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(alertMessage)),
      );
      _audioAlertService.playAlertThenSpeak(
        'assets/audio/error_alert.wav',
        alertMessage,
        _ttsService,
      );
      return false;
    }
    return true;
  }

  Future<void> _handleVoiceQuestion() async {
    if (_isLoading) return;

    if (_isListening) {
      await _sttService.stopListening();
      return;
    }

    await _ttsService.stop();

    final bool micReady = await _sttService.init();
    if (!mounted) return;
    if (!micReady) {
      const String micError = 'تعذر تفعيل الميكروفون، يرجى التحقق من الصلاحية';
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text(micError)),
      );
      await _audioAlertService.playAlertThenSpeak(
        'assets/audio/error_alert.wav',
        micError,
        _ttsService,
      );
      return;
    }

    // تشغيل نغمة بدء الاستماع
    await _audioAlertService.playAlert('assets/audio/listen_start.wav');

    _spokenText = '';
    setState(() {
      _isListening = true;
      _questionController.clear();
    });

    await _sttService.startListening(
      onResult: (String text) {
        if (!mounted) return;
        _spokenText = text;
        setState(() {
          _questionController.text = text;
          _questionController.selection = TextSelection.fromPosition(
            TextPosition(offset: _questionController.text.length),
          );
        });
      },
      onDone: () async {
        if (!mounted) return;
        final String capturedQuestion = _spokenText.trim();

        // تشغيل نغمة انتهاء الاستماع
        await _audioAlertService.playAlert('assets/audio/listen_stop.wav');

        if (!mounted) return;
        setState(() {
          _isListening = false;
        });
        if (capturedQuestion.isNotEmpty) {
          _submitDescribeScene(userQuestion: capturedQuestion);
        }
      },
    );
  }

  Future<void> _cancelActiveListeningIfNeeded() async {
    if (_isListening) {
      _spokenText = '';
      await _sttService.stopListening();
      if (mounted) {
        setState(() {
          _isListening = false;
        });
      }
    }
  }

  /// تنفيذ طلب تحليل صورة عام مع تشغيل نغمات التنبيه ومعالجة الأخطاء صوتياً
  Future<void> _executeAnalysis({
    required String actionTitle,
    required Future<String> Function() analysisCall,
    String? spokenPreMessage,
  }) async {
    await _cancelActiveListeningIfNeeded();
    if (!_ensureImageSelected()) return;

    await _ttsService.stop();
    if (!mounted) return;

    setState(() {
      _isLoading = true;
      _lastResponseText = null;
      _lastActionTitle = actionTitle;
      _cloudAssistantService.lastError = null;
      _cloudAssistantService.lastProvider = null;
    });

    // تشغيل نغمة التحليل ثم نطق رسالة ما قبل التحليل
    final Future<String> requestFuture = analysisCall();
    await _audioAlertService.playAlertThenSpeak(
      'assets/audio/processing.wav',
      spokenPreMessage ?? 'جاري التحليل',
      _ttsService,
    );

    final String result = await requestFuture;

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _lastResponseText = result;
    });

    // التحقق من كونها رسالة خطأ (فشل اتصال أو خدمة مشغولة)
    final bool isError = result == CloudAssistantService.networkErrorMessage ||
        result == CloudAssistantService.serverBusyErrorMessage ||
        result == CloudAssistantService.generalErrorMessage;

    if (isError) {
      await _audioAlertService.playAlertThenSpeak(
        'assets/audio/error_alert.wav',
        result,
        _ttsService,
      );
    } else {
      await _ttsService.speak(result);
    }
  }

  Future<void> _handleReadText() async {
    await _executeAnalysis(
      actionTitle: 'قراءة النص',
      analysisCall: () => _cloudAssistantService.readText(
        _selectedImageBytes!,
        forceGemini: _forceGemini,
      ),
      spokenPreMessage: 'جاري تحليل الصورة',
    );
  }

  Future<void> _handleDescribeScene() async {
    await _cancelActiveListeningIfNeeded();
    await _submitDescribeScene(userQuestion: _questionController.text);
  }

  Future<void> _submitDescribeScene({String? userQuestion}) async {
    final String trimmedQuestion = (userQuestion ?? '').trim();

    await _executeAnalysis(
      actionTitle: 'وصف المشهد',
      analysisCall: () => _cloudAssistantService.describeScene(
        _selectedImageBytes!,
        userQuestion: trimmedQuestion.isNotEmpty ? trimmedQuestion : null,
        forceGemini: _forceGemini,
      ),
      spokenPreMessage: trimmedQuestion.isNotEmpty
          ? 'سؤالك هو: $trimmedQuestion. جاري التحليل'
          : 'جاري تحليل الصورة',
    );
  }

  Future<void> _handleReadMedicine() async {
    await _executeAnalysis(
      actionTitle: 'قراءة دواء',
      analysisCall: () => _cloudAssistantService.readMedicine(
        _selectedImageBytes!,
        forceGemini: _forceGemini,
      ),
      spokenPreMessage: 'جاري قراءة علبة الدواء',
    );
  }

  Future<void> _handleReadInvoice() async {
    await _executeAnalysis(
      actionTitle: 'قراءة فاتورة',
      analysisCall: () => _cloudAssistantService.readInvoice(
        _selectedImageBytes!,
        forceGemini: _forceGemini,
      ),
      spokenPreMessage: 'جاري قراءة الفاتورة',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('اختبار المساعد البصري السحابي (Groq & Gemini)'),
          centerTitle: true,
        ),
        body: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              OutlinedButton.icon(
                onPressed: () => _ttsService.stop(),
                style: OutlinedButton.styleFrom(
                  foregroundColor: scheme.error,
                  side: BorderSide(
                    color: scheme.error,
                    width: extras.interactiveBorderWidth,
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                ),
                icon: const Icon(Icons.stop_circle_outlined),
                label: const Text(
                  'إيقاف الصوت',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: (_isLoading || _isListening)
                          ? null
                          : () => _pickImage(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt),
                      label: const Text('التقاط صورة بالكاميرا'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: (_isLoading || _isListening)
                          ? null
                          : () => _pickImage(ImageSource.gallery),
                      icon: const Icon(Icons.photo_library),
                      label: const Text('اختيار صورة من المعرض'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                height: 240,
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: scheme.outline,
                    width: extras.interactiveBorderWidth,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: _selectedImageBytes != null
                    ? Image.memory(
                        _selectedImageBytes!,
                        fit: BoxFit.contain,
                      )
                    : Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.image_outlined,
                              size: 48,
                              color: extras.subtleText,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'لم يتم اختيار صورة بعد',
                              style: theme.textTheme.bodyMedium,
                            ),
                          ],
                        ),
                      ),
              ),
              const SizedBox(height: 16),
              SwitchListTile(
                title: const Text(
                  'اختبار Gemini مباشرة',
                  style: TextStyle(fontWeight: FontWeight.bold),
                ),
                subtitle: const Text(
                  'تمرير forceGemini: true لتجاوز Groq والاتصال بـ Gemini مباشرة',
                ),
                value: _forceGemini,
                onChanged: (_isLoading || _isListening)
                    ? null
                    : (bool value) {
                        setState(() {
                          _forceGemini = value;
                        });
                      },
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: scheme.outline,
                    width: extras.interactiveBorderWidth,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _isLoading ? null : _handleVoiceQuestion,
                style: FilledButton.styleFrom(
                  backgroundColor:
                      _isListening ? scheme.error : scheme.primary,
                  foregroundColor:
                      _isListening ? scheme.onError : scheme.onPrimary,
                  padding: const EdgeInsets.symmetric(vertical: 18),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                icon: Icon(
                  _isListening ? Icons.graphic_eq_rounded : Icons.mic_rounded,
                  size: 28,
                ),
                label: Text(
                  _isListening ? 'جاري الاستماع...' : 'اسأل بصوتك',
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _questionController,
                enabled: !_isLoading,
                decoration: const InputDecoration(
                  labelText: 'سؤال المستخدم (اختياري لوصف المشهد)',
                  hintText: 'مثال: ماذا يوجد في الصورة؟',
                  border: OutlineInputBorder(),
                ),
                maxLines: 2,
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                children: [
                  ActionChip(
                    label: const Text('ماذا يوجد أمامي؟'),
                    onPressed: (_isLoading || _isListening)
                        ? null
                        : () {
                            _questionController.text = 'ماذا يوجد أمامي؟';
                          },
                  ),
                  ActionChip(
                    label: const Text('هل الطريق أمامي خالٍ من العوائق؟'),
                    onPressed: (_isLoading || _isListening)
                        ? null
                        : () {
                            _questionController.text =
                                'هل الطريق أمامي خالٍ من العوائق؟';
                          },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // الصف الأول: قراءة النص + وصف المشهد
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _isLoading ? null : _handleReadText,
                      icon: const Icon(Icons.text_snippet_outlined),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'قراءة النص',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.tonalIcon(
                      onPressed: _isLoading ? null : _handleDescribeScene,
                      icon: const Icon(Icons.visibility_outlined),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'وصف المشهد',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              // الصف الثاني: قراءة دواء + قراءة فاتورة
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _isLoading ? null : _handleReadMedicine,
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.secondary,
                        foregroundColor: scheme.onSecondary,
                      ),
                      icon: const Icon(Icons.medication_outlined),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'قراءة دواء',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: _isLoading ? null : _handleReadInvoice,
                      style: FilledButton.styleFrom(
                        backgroundColor: scheme.primary,
                        foregroundColor: scheme.onPrimary,
                      ),
                      icon: const Icon(Icons.receipt_long_outlined),
                      label: const Padding(
                        padding: EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          'قراءة فاتورة',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 20),
              if (_isLoading)
                Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      children: [
                        const CircularProgressIndicator(),
                        const SizedBox(height: 12),
                        Text(
                          _forceGemini
                              ? 'جاري تحليل الصورة عبر Gemini...'
                              : 'جاري تحليل الصورة عبر المساعد السحابي...',
                        ),
                      ],
                    ),
                  ),
                ),
              if (_lastResponseText != null)
                _buildResultBox(_lastResponseText!),
              if (_cloudAssistantService.lastError != null) ...[
                const SizedBox(height: 12),
                _buildErrorBox(_cloudAssistantService.lastError!),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBox(String errorText) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: scheme.error,
          width: extras.interactiveBorderWidth,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.error_outline_rounded,
                color: scheme.error,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'تنبيه الخطأ التشخيصي (lastError):',
                  style: theme.textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                    color: scheme.error,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          SelectableText(
            errorText,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontSize: 15,
              height: 1.5,
              color: scheme.onSurface,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultBox(String responseText) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final String? provider = _cloudAssistantService.lastProvider;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: extras.isHighContrast ? scheme.primary : scheme.secondary,
          width: extras.interactiveBorderWidth,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (provider != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: scheme.primary,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.cloud_done_rounded,
                    color: scheme.onPrimary,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'المزوّد: $provider',
                    style: TextStyle(
                      color: scheme.onPrimary,
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Icon(
                Icons.volume_up_rounded,
                color: theme.brightness == Brightness.light
                    ? scheme.secondary
                    : scheme.primary,
              ),
              const SizedBox(width: 8),
              Text(
                _lastActionTitle != null
                    ? 'نتيجة ($_lastActionTitle):'
                    : 'الإجابة الموجهة للنطق:',
                style: theme.textTheme.titleMedium?.copyWith(
                  fontWeight: FontWeight.bold,
                  color: scheme.onSurface,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          SelectableText(
            responseText,
            style: theme.textTheme.bodyLarge?.copyWith(
              fontSize: 16,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
