import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../core/app_contracts.dart';
import '../services/cloud_ai_service.dart';

class TestCloudAiScreen extends StatefulWidget {
  const TestCloudAiScreen({super.key});

  @override
  State<TestCloudAiScreen> createState() => _TestCloudAiScreenState();
}

class _TestCloudAiScreenState extends State<TestCloudAiScreen> {
  final CloudAiService _cloudAiService = CloudAiService();
  final ImagePicker _imagePicker = ImagePicker();
  final TextEditingController _questionController = TextEditingController(
    text: 'ما هذا الدواء ومتى ينتهي؟',
  );

  File? _selectedImage;
  bool _isLoading = false;
  CloudAiResponse? _lastResponse;

  @override
  void dispose() {
    _questionController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    try {
      final XFile? pickedFile = await _imagePicker.pickImage(source: source);
      if (pickedFile != null) {
        setState(() {
          _selectedImage = File(pickedFile.path);
          _lastResponse = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('تعذر اختيار الصورة: $e')),
      );
    }
  }

  Future<void> _analyzeImage() async {
    final File? imageFile = _selectedImage;
    final String question = _questionController.text.trim();

    if (imageFile == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى التقاط أو اختيار صورة أولاً')),
      );
      return;
    }

    if (question.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('يرجى كتابة سؤال أولاً')),
      );
      return;
    }

    setState(() {
      _isLoading = true;
      _lastResponse = null;
    });

    final CloudAiResponse response = await _cloudAiService.analyzeImage(
      imageFile: imageFile,
      userQuestion: question,
    );

    if (!mounted) return;
    setState(() {
      _isLoading = false;
      _lastResponse = response;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Directionality(
      textDirection: TextDirection.rtl,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('اختبار الذكاء السحابي (Groq Vision)'),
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
                child: _selectedImage != null
                    ? Image.file(
                        _selectedImage!,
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
              TextField(
                controller: _questionController,
                enabled: !_isLoading,
                decoration: const InputDecoration(
                  labelText: 'سؤال المستخدم',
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
                    label: const Text('ما هذا الدواء ومتى ينتهي؟'),
                    onPressed: _isLoading
                        ? null
                        : () {
                            _questionController.text =
                                'ما هذا الدواء ومتى ينتهي؟';
                          },
                  ),
                  ActionChip(
                    label: const Text('ماذا يوجد في الصورة؟'),
                    onPressed: _isLoading
                        ? null
                        : () {
                            _questionController.text = 'ماذا يوجد في الصورة؟';
                          },
                  ),
                ],
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _isLoading ? null : _analyzeImage,
                icon: const Icon(Icons.auto_awesome),
                label: const Padding(
                  padding: EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    'تحليل الصورة',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              if (_isLoading)
                const Center(
                  child: Padding(
                    padding: EdgeInsets.all(16),
                    child: Column(
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 12),
                        Text('جاري ضغط الصورة وتحليلها عبر Groq API...'),
                      ],
                    ),
                  ),
                ),
              if (_lastResponse != null) _buildResultBox(_lastResponse!),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildResultBox(CloudAiResponse response) {
    final bool isSuccess = response.isSuccess;
    final Color borderColor =
        isSuccess ? Colors.green.shade600 : Colors.red.shade600;
    final Color bgColor =
        isSuccess ? Colors.green.shade50 : Colors.red.shade50;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isSuccess ? Icons.check_circle : Icons.error,
                color: borderColor,
              ),
              const SizedBox(width: 8),
              Text(
                isSuccess ? 'نجح الطلب (isSuccess: true)' : 'فشل الطلب (isSuccess: false)',
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  color: borderColor,
                  fontSize: 16,
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          const Text(
            'الإجابة الموجهة للنطق (answerText):',
            style: TextStyle(fontWeight: FontWeight.bold),
          ),
          const SizedBox(height: 6),
          SelectableText(
            response.answerText,
            style: const TextStyle(fontSize: 16, height: 1.5),
          ),
          if (response.errorMessage != null &&
              response.errorMessage!.isNotEmpty) ...[
            const SizedBox(height: 16),
            Text(
              'تفاصيل الخطأ التقني (errorMessage):',
              style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Colors.red.shade800,
              ),
            ),
            const SizedBox(height: 6),
            SelectableText(
              response.errorMessage!,
              style: TextStyle(
                fontSize: 13,
                color: Colors.red.shade900,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ],
      ),
    );
  }
}
