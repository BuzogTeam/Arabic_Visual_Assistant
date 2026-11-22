import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;

import '../core/app_contracts.dart';

/// خدمة الذكاء الاصطناعي السحابي (المسار الثاني) المتصلة بالخادم الوسيط (Backend API Wrapper)
class CloudAiService implements ICloudAiService {
  static const String _defaultBackendUrl =
      'http://10.0.2.2:3000/api/v1/visual-assist';

  /// اسم نموذج الرؤية المعتمد في الخادم الوسيط
  static const String modelName = 'qwen/qwen3.8-27b';

  static const String _fallbackErrorAnswer =
      'عذراً، تعذر الاتصال بالمساعد الذكي حالياً، يرجى المحاولة لاحقاً';

  final http.Client _httpClient;

  CloudAiService({http.Client? httpClient})
    : _httpClient = httpClient ?? http.Client();

  @override
  Future<CloudAiResponse> analyzeImage({
    required File imageFile,
    required String userQuestion,
  }) async {
    try {
      final String backendUrl =
          (dotenv.env['BACKEND_URL'] ?? _defaultBackendUrl).trim();
      if (backendUrl.isEmpty) {
        return CloudAiResponse(
          isSuccess: false,
          answerText: _fallbackErrorAnswer,
          errorMessage: 'BACKEND_URL is missing or empty in .env',
        );
      }

      final Uint8List compressedBytes = await _compressImage(imageFile);
      final String base64Image = base64Encode(compressedBytes);

      final Map<String, dynamic> requestBody = {
        'image_base64': base64Image,
        'question': userQuestion,
      };

      final http.Response response = await _httpClient
          .post(
            Uri.parse(backendUrl),
            headers: {
              'Content-Type': 'application/json',
            },
            body: jsonEncode(requestBody),
          )
          .timeout(const Duration(seconds: 15));

      final String decodedBody = utf8.decode(response.bodyBytes);
      Map<String, dynamic>? data;
      try {
        data = jsonDecode(decodedBody) as Map<String, dynamic>;
      } catch (_) {
        data = null;
      }

      if (response.statusCode == 200 && data != null) {
        final bool isSuccess = (data['success'] as bool?) ?? false;
        final String rawSpeechText = (data['speech_text'] as String?) ?? '';
        final String cleanedText = _cleanMarkdown(rawSpeechText);
        final String? backendError = data['error'] as String?;

        if (isSuccess && cleanedText.isNotEmpty) {
          return CloudAiResponse(
            isSuccess: true,
            answerText: cleanedText,
          );
        }

        return CloudAiResponse(
          isSuccess: false,
          answerText:
              cleanedText.isNotEmpty ? cleanedText : _fallbackErrorAnswer,
          errorMessage:
              backendError ?? 'Empty or unsuccessful response from backend',
        );
      } else {
        final String backendSpeech =
            _cleanMarkdown((data?['speech_text'] as String?) ?? '');
        final String backendError =
            (data?['error'] as String?) ??
            'Backend error (HTTP ${response.statusCode}): $decodedBody';

        return CloudAiResponse(
          isSuccess: false,
          answerText:
              backendSpeech.isNotEmpty ? backendSpeech : _fallbackErrorAnswer,
          errorMessage: backendError,
        );
      }
    } on TimeoutException catch (e) {
      return CloudAiResponse(
        isSuccess: false,
        answerText: _fallbackErrorAnswer,
        errorMessage: 'Request to backend timed out: $e',
      );
    } on SocketException catch (e) {
      return CloudAiResponse(
        isSuccess: false,
        answerText: _fallbackErrorAnswer,
        errorMessage: 'Network connection error: $e',
      );
    } catch (e) {
      return CloudAiResponse(
        isSuccess: false,
        answerText: _fallbackErrorAnswer,
        errorMessage: 'Unexpected error: $e',
      );
    }
  }

  /// ضغط الصورة وتصغير أبعادها (عرض أقصى 800px وجودة 70%) قبل تحويلها إلى Base64
  Future<Uint8List> _compressImage(File imageFile) async {
    try {
      final Uint8List? result = await FlutterImageCompress.compressWithFile(
        imageFile.absolute.path,
        minWidth: 800,
        minHeight: 800,
        quality: 70,
        format: CompressFormat.jpeg,
      );
      if (result != null && result.isNotEmpty) {
        return result;
      }
    } catch (_) {
      // في حال تعذر الضغط على منصة غير مدعومة (مثل بيئة الاختبار)، نستخدم بيانات الملف الأصلية
    }
    return imageFile.readAsBytes();
  }

  /// تنظيف النص الراجع من أي رموز Markdown متبقية (*, #, -) احتياطياً قبل النطق
  String _cleanMarkdown(String text) {
    return text
        .replaceAll('*', '')
        .replaceAll('#', '')
        .replaceAll('-', '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
