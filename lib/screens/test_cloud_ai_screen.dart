import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../services/cloud_assistant_service.dart';

class TestCloudAiScreen extends StatefulWidget {
  const TestCloudAiScreen({super.key});

  @override
  State<TestCloudAiScreen> createState() => _TestCloudAiScreenState();
}

class _TestCloudAiScreenState extends State<TestCloudAiScreen> {
  final CloudAssistantService _cloudAssistantService = CloudAssistantService();
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _questionController = TextEditingController(
    text: 'ماذا يوجد أمامي؟',
  );

  Uint8List? _selectedImageBytes;
  bool _isLoading = false;
  bool _forceGemini = false;
  String? _lastResponseText;
  String? _lastActionTitle;

  @override
  void dispose() {
    _questionController.dispose();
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر اختيار الصورة: $e')),
      );
    }
  }

  bool _ensureImageSelected() {
    if (_selectedImageBytes == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى التقاط أو اختيار صورة أولاً')),
      );
      return false;
    }
    return true;
  }

  Future<void> _handleReadText() async {
    if (!_ensureImageSelected()) return;

    setState(() {
      _isLoading = true;
      _lastResponseText = null;
      _lastActionTitle = 'قراءة النص';
      _cloudAssistantService.lastError = null;
      _cloudAssistantService.lastProvider = null;
    });

    final String responseText = await _cloudAssistantService.readText(
      _selectedImageBytes!,
      forceGemini: _forceGemini,
    );

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _lastResponseText = responseText;
    });
  }

  Future<void> _handleDescribeScene() async {
    if (!_ensureImageSelected()) return;

    final String question = _questionController.text.trim();

    setState(() {
      _isLoading = true;
      _lastResponseText = null;
      _lastActionTitle = 'وصف المشهد';
      _cloudAssistantService.lastError = null;
      _cloudAssistantService.lastProvider = null;
    });

    final String responseText = await _cloudAssistantService.describeScene(
      _selectedImageBytes!,
      question: question.isNotEmpty ? question : null,
      forceGemini: _forceGemini,
    );

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _lastResponseText = responseText;
    });
  }

  @override
  Widget build(BuildContext context) {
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
              Row(
                children: [
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: _isLoading
                          ? null
                          : () => _pickImage(ImageSource.camera),
                      icon: const Icon(Icons.camera_alt),
                      label: const Text('التقاط صورة بالكاميرا'),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _isLoading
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
                  color: Colors.grey.shade200,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.grey.shade400),
                ),
                clipBehavior: Clip.antiAlias,
                child: _selectedImageBytes != null
                    ? Image.memory(
                        _selectedImageBytes!,
                        fit: BoxFit.contain,
                      )
                    : const Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.image_outlined,
                              size: 48,
                              color: Colors.grey,
                            ),
                            SizedBox(height: 8),
                            Text('لم يتم اختيار صورة بعد'),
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
                onChanged: _isLoading
                    ? null
                    : (bool value) {
                        setState(() {
                          _forceGemini = value;
                        });
                      },
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(color: Colors.grey.shade400),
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
                    onPressed: _isLoading
                        ? null
                        : () {
                            _questionController.text = 'ماذا يوجد أمامي؟';
                          },
                  ),
                  ActionChip(
                    label: const Text('هل الطريق أمامي خالٍ من العوائق؟'),
                    onPressed: _isLoading
                        ? null
                        : () {
                            _questionController.text =
                                'هل الطريق أمامي خالٍ من العوائق؟';
                          },
                  ),
                ],
              ),
              const SizedBox(height: 16),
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
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.red.shade700, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.error_outline_rounded,
                color: Colors.red.shade800,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'تنبيه الخطأ التشخيصي (lastError):',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.red.shade900,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 20),
          SelectableText(
            errorText,
            style: TextStyle(
              fontSize: 15,
              height: 1.5,
              color: Colors.red.shade900,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildResultBox(String responseText) {
    final String? provider = _cloudAssistantService.lastProvider;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.green.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.green.shade600, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (provider != null) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.green.shade700,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.cloud_done_rounded,
                    color: Colors.white,
                    size: 18,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    'المزوّد: $provider',
                    style: const TextStyle(
                      color: Colors.white,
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
                color: Colors.green.shade700,
              ),
              const SizedBox(width: 8),
              Text(
                _lastActionTitle != null
                    ? 'نتيجة ($_lastActionTitle):'
                    : 'الإجابة الموجهة للنطق:',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.green.shade800,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          SelectableText(
            responseText,
            style: const TextStyle(fontSize: 16, height: 1.5),
          ),
        ],
      ),
    );
  }
}
