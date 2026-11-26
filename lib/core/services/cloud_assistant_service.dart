import 'dart:convert';
// import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../constants/app_constants.dart';

/// نوع الطلب المرسل للمساعد السحابي.
enum CloudTask { describeScene, readText, askQuestion }

/// إجابة المساعد السحابي.
class CloudAnswer {
  const CloudAnswer({
    required this.text,
    required this.ok,
    this.isDemo = false,
  });

  final String text;

  /// false عند حدوث خطأ (انقطاع الإنترنت مثلاً).
  final bool ok;

  /// true إذا كانت الإجابة تجريبية لأن المفتاح/الرابط غير مضبوطين.
  final bool isDemo;
}

/// المساعد السحابي (Gemini Flash / Groq / خادم وسيط): وصف تفصيلي للمشهد أو قراءة نص
/// أو الإجابة عن سؤال صوتي مرتبط بصورة.
///
/// ⚠️ لا مفاتيح داخل الكود. القيم تأتي من [AppConstants] عبر `--dart-define`.
class CloudAssistantService {
  CloudAssistantService._();
  static final CloudAssistantService instance = CloudAssistantService._();

  bool get isConfigured =>
      AppConstants.cloudApiUrl.isNotEmpty &&
      AppConstants.cloudApiKey.isNotEmpty;

  /// يرسل الصورة و/أو السؤال ويعيد الإجابة العربية.
  Future<CloudAnswer> ask({
    required CloudTask task,
    Uint8List? imageBytes,
    String? question,
  }) async {
    // وضع تجريبي واضح عندما لا تتوفر الإعدادات (حتى يعمل العرض قبل ربط الـ API).
    if (!isConfigured) {
      // TODO (عضو الذكاء الاصطناعي السحابي):
      //   مرّر رابط الـ API والمفتاح عند التشغيل:
      //   flutter run --dart-define=CLOUD_API_URL=... --dart-define=CLOUD_API_KEY=...
      return CloudAnswer(
          text: _demoAnswer(task, question), ok: true, isDemo: true);
    }

    try {
      final uri = Uri.parse(AppConstants.cloudApiUrl);

      // TODO: عدّل شكل الطلب ليطابق مزودكم. هذا شكل عام لخادم وسيط:
      //   - Gemini:  POST .../models/<model>:generateContent  مع
      //       {"contents":[{"parts":[{"text":...},{"inline_data":{"mime_type":"image/jpeg","data":<base64>}}]}]}
      //     ويمرَّر المفتاح في ترويسة x-goog-api-key.
      //   - Groq (نماذج الرؤية): POST .../chat/completions بصيغة OpenAI مع
      //       image_url = "data:image/jpeg;base64,<base64>".
      final body = <String, dynamic>{
        if (AppConstants.cloudModelName.isNotEmpty)
          'model': AppConstants.cloudModelName,
        'task': task.name,
        'language': 'ar',
        'system_prompt': _systemPrompt(task),
        if (question != null && question.trim().isNotEmpty)
          'question': question.trim(),
        if (imageBytes != null) 'image_base64': base64Encode(imageBytes),
      };

      final response = await http
          .post(
            uri,
            headers: <String, String>{
              'Content-Type': 'application/json; charset=utf-8',
              // TODO: عدّل اسم الترويسة حسب المزود (Authorization / x-goog-api-key ...).
              'Authorization': 'Bearer ${AppConstants.cloudApiKey}',
            },
            body: jsonEncode(body),
          )
          .timeout(Duration(seconds: AppConstants.cloudTimeoutSeconds));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        return CloudAnswer(
          text:
              'تعذر الحصول على إجابة من المساعد الذكي. رمز الخطأ ${response.statusCode}.',
          ok: false,
        );
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      // TODO: عدّل مسار استخراج النص حسب شكل رد المزود.
      final text = _extractText(decoded);
      if (text == null || text.trim().isEmpty) {
        return const CloudAnswer(
          text: 'وصلني رد فارغ من المساعد الذكي. حاول مرة أخرى.',
          ok: false,
        );
      }
      return CloudAnswer(text: text.trim(), ok: true);
    } catch (e) {
      debugPrint('CloudAssistantService.ask failed: $e');
      return const CloudAnswer(
        text:
            'لا يوجد اتصال بالإنترنت الآن. يمكنك استخدام استكشاف المحيط المحلي فهو يعمل بدون إنترنت.',
        ok: false,
      );
    }
  }

  String? _extractText(dynamic decoded) {
    if (decoded is Map) {
      for (final key in const ['answer', 'text', 'result']) {
        final v = decoded[key];
        if (v is String) return v;
      }
      // صيغة OpenAI/Groq: choices[0].message.content
      final choices = decoded['choices'];
      if (choices is List && choices.isNotEmpty) {
        final msg = (choices.first as Map)['message'];
        if (msg is Map && msg['content'] is String) {
          return msg['content'] as String;
        }
      }
      // صيغة Gemini: candidates[0].content.parts[0].text
      final candidates = decoded['candidates'];
      if (candidates is List && candidates.isNotEmpty) {
        final content = (candidates.first as Map)['content'];
        final parts = content is Map ? content['parts'] : null;
        if (parts is List && parts.isNotEmpty) {
          final t = (parts.first as Map)['text'];
          if (t is String) return t;
        }
      }
    }
    return null;
  }

  String _systemPrompt(CloudTask task) {
    const base =
        'أنت مساعد بصري لشخص كفيف. أجب بالعربية الفصحى المبسطة وبجمل قصيرة وواضحة، '
        'وابدأ بالأهم (العوائق والمخاطر أولاً) واذكر مواقع الأشياء بالنسبة للمستخدم (يمينك/يسارك/أمامك). '
        'لا تخمّن؛ إذا لم تتضح الصورة قل ذلك واطلب إعادة التصوير.';
    switch (task) {
      case CloudTask.describeScene:
        return '$base صِف المشهد بالتفصيل.';
      case CloudTask.readText:
        return '$base اقرأ كل النص الظاهر في الصورة بدقة (مثل اسم دواء أو تاريخ انتهاء أو مبلغ) '
            'ونبّه إذا كان النص غير واضح.';
      case CloudTask.askQuestion:
        return '$base أجب عن سؤال المستخدم اعتماداً على الصورة فقط.';
    }
  }

  String _demoAnswer(CloudTask task, String? question) {
    const prefix = 'وضع تجريبي: المساعد السحابي غير مربوط بعد. ';
    switch (task) {
      case CloudTask.describeScene:
        return '${prefix}هذه إجابة تجريبية: أمامك غرفة فيها طاولة وكرسيان، وعلى يمينك باب مفتوح.';
      case CloudTask.readText:
        return '${prefix}هذه إجابة تجريبية: النص الظاهر هو اسم دواء وتاريخ انتهاء الصلاحية.';
      case CloudTask.askQuestion:
        final q = (question ?? '').trim();
        return '${prefix}سمعت سؤالك: $q. بعد ربط الـ API سيجيبك المساعد اعتماداً على الصورة.';
    }
  }
}
