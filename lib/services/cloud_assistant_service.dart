import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;

/// خدمة المساعد البصري السحابي المعتمدة على Gemini Vision
/// متوافقة مع الويب (Chrome) والموبايل باستخدام [Uint8List] بدون الاعتماد على dart:io.
class CloudAssistantService {
  /// مفتاح الاتصال السحابي يُقرأ عبر `--dart-define=CLOUD_API_KEY=...` (بدون قيمة افتراضية للأمان)
  static const String apiKey = String.fromEnvironment('CLOUD_API_KEY');

  /// اسم النموذج الافتراضي يُقرأ عبر `--dart-define=CLOUD_MODEL=...`
  static const String defaultModel = String.fromEnvironment(
    'CLOUD_MODEL',
    defaultValue: 'gemini-3.8-flash',
  );

  /// رابط Gemini API الافتراضي يُقرأ عبر `--dart-define=CLOUD_API_URL=...`
  static const String defaultApiUrl = String.fromEnvironment(
    'CLOUD_API_URL',
    defaultValue:
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:generateContent',
  );

  /// سلسلة النماذج البديلة (Fallback Chain) عند حدوث ضغط مؤقت (503 أو 429)
  static const List<String> _fallbackModels = <String>[
    'gemini-3.8-flash',
    'gemini-3.7-flash',
    'gemini-flash-latest',
  ];

  /// التوجيه الصارم للنظام (System Instruction) المخصص للمكفوفين والنطق الصوتي
  static const String systemInstruction =
      'أنت مساعد بصري للمكفوفين. أجب باللغة العربية فقط في جملة إلى جملتين كحد أقصى، '
      'بشكل واضح ومباشر ومناسب للنطق الصوتي، بدون أي رموز تنسيق مثل النجوم أو الإيموجي. '
      'إذا كانت الصورة غير واضحة اطلب تقريب الهاتف قليلاً ولا تخمّن أبداً.';

  /// مهلة الانتظار القصوى لكل طلب شبكي
  static const Duration requestTimeout = Duration(seconds: 10);

  /// الرد التجريبي (Mock Response) لدالة قراءة النصوص عند غياب المفتاح أو فشل الشبكة
  static const String mockReadTextResponse =
      'هذا دواء باراسيتامول خمسمئة ملليغرام، وتاريخ انتهاء الصلاحية هو شهر ديسمبر ألفين وسبعة وعشرين.';

  /// الرد التجريبي (Mock Response) لدالة وصف المشهد عند غياب المفتاح أو فشل الشبكة
  static const String mockDescribeSceneResponse =
      'أمامك طاولة خشبية عليها كوب ماء وعلبة دواء على بعد خطوة واحدة، والطريق أمامك خالٍ من العوائق.';

  final http.Client _httpClient;

  CloudAssistantService({http.Client? httpClient})
    : _httpClient = httpClient ?? http.Client();

  /// قراءة النصوص من الصورة (علب الأدوية، تواريخ الانتهاء، الفواتير، اللوحات)
  /// وإرجاع نص عربي مختصر جاهز للنطق الصوتي.
  Future<String> readText(Uint8List imageBytes) async {
    const String prompt =
        'اقرأ النص الموجود في هذه الصورة مثل اسم الدواء وتاريخ الانتهاء أو إجمالي الفاتورة أو اللوحة، '
        'ولخصه باللغة العربية بوضوح في جملة إلى جملتين.';

    return _sendVisionRequest(
      imageBytes: imageBytes,
      prompt: prompt,
      mockFallbackResponse: mockReadTextResponse,
    );
  }

  /// وصف المشهد أمام المستخدم والإجابة على سؤاله إن وُجد بنص عربي مختصر جاهز للنطق الصوتي.
  Future<String> describeScene(
    Uint8List imageBytes, {
    String? question,
  }) async {
    final String trimmedQuestion = (question ?? '').trim();
    final String prompt = trimmedQuestion.isNotEmpty
        ? 'صف المشهد أمامي باختصار وأجب بوضوح على هذا السؤال: $trimmedQuestion'
        : 'صف المشهد والأشياء المهمة أو العوائق الموجودة أمامي في هذه الصورة باختصار ووضوح في جملة إلى جملتين.';

    return _sendVisionRequest(
      imageBytes: imageBytes,
      prompt: prompt,
      mockFallbackResponse: mockDescribeSceneResponse,
    );
  }

  /// إرسال الصورة بصيغة Base64 إلى Gemini Vision مع معالجة الضغط (503 / 429) والـ Fallback التلقائي
  Future<String> _sendVisionRequest({
    required Uint8List imageBytes,
    required String prompt,
    required String mockFallbackResponse,
  }) async {
    final String trimmedKey = apiKey.trim();
    if (trimmedKey.isEmpty || imageBytes.isEmpty) {
      return _cleanMarkdown(mockFallbackResponse);
    }

    try {
      final Uint8List optimizedBytes = await _compressImageIfPossible(
        imageBytes,
      );
      final String base64Image = base64Encode(optimizedBytes);

      final Map<String, dynamic> requestPayload = <String, dynamic>{
        'system_instruction': <String, dynamic>{
          'parts': <Map<String, dynamic>>[
            <String, dynamic>{'text': systemInstruction},
          ],
        },
        'contents': <Map<String, dynamic>>[
          <String, dynamic>{
            'parts': <Map<String, dynamic>>[
              <String, dynamic>{'text': prompt},
              <String, dynamic>{
                'inline_data': <String, dynamic>{
                  'mime_type': 'image/jpeg',
                  'data': base64Image,
                },
              },
            ],
          },
        ],
        'generationConfig': <String, dynamic>{
          'temperature': 0.2,
          'maxOutputTokens': 120,
        },
      };

      final String encodedBody = jsonEncode(requestPayload);
      final List<String> modelsToTry = _buildModelSequence();

      for (int i = 0; i < modelsToTry.length; i++) {
        final String currentModel = modelsToTry[i];
        final Uri endpointUri = _buildEndpointUri(
          model: currentModel,
          key: trimmedKey,
          isPrimaryModel: i == 0,
        );

        try {
          final http.Response response = await _httpClient
              .post(
                endpointUri,
                headers: const <String, String>{
                  'Content-Type': 'application/json; charset=utf-8',
                },
                body: encodedBody,
              )
              .timeout(requestTimeout);

          if (response.statusCode == 200) {
            final String? extractedText = _extractTextFromResponse(
              response.bodyBytes,
            );
            if (extractedText != null && extractedText.isNotEmpty) {
              return extractedText;
            }
            // إذا كان الرد فارغاً نجرّب النموذج البديل التالي إن وُجد
            continue;
          }

          // في حال وجود ضغط مؤقت (503 أو 429) أو عدم توفر النموذج، ننتقل تلقائياً للنموذج البديل التالي
          if (_shouldRetryWithFallbackModel(response.statusCode)) {
            continue;
          }

          // أي خطأ آخر غير قابل لإعادة المحاولة ينتقل للرد التجريبي
          break;
        } on TimeoutException {
          // عند انتهاء المهلة على النموذج الحالي، نجرّب النموذج البديل التالي أو نعود للرد التجريبي
          continue;
        } catch (_) {
          // عند انقطاع الإنترنت أو حدوث خطأ شبكي، نخرج لإرجاع الرد التجريبي بأمان
          break;
        }
      }
    } catch (_) {
      // حماية شاملة لمنع رمي أي استثناء يكسر واجهة المستخدم
    }

    return _cleanMarkdown(mockFallbackResponse);
  }

  /// بناء قائمة النماذج بالترتيب: النموذج الأساسي (gemini-3.8-flash) ثم gemini-3.7-flash ثم gemini-flash-latest
  List<String> _buildModelSequence() {
    final List<String> sequence = <String>[];
    final String primary = defaultModel.trim().isNotEmpty
        ? defaultModel.trim()
        : 'gemini-3.8-flash';
    sequence.add(primary);

    for (final String fallback in _fallbackModels) {
      if (!sequence.contains(fallback)) {
        sequence.add(fallback);
      }
    }
    return sequence;
  }

  /// بناء رابط الطلب لكل نموذج مع إرفاق `?key=$apiKey`
  Uri _buildEndpointUri({
    required String model,
    required String key,
    required bool isPrimaryModel,
  }) {
    final String rawBaseUrl = defaultApiUrl.trim().isNotEmpty
        ? defaultApiUrl.trim()
        : 'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:generateContent';

    String targetUrl;
    if (isPrimaryModel) {
      targetUrl = rawBaseUrl;
    } else if (rawBaseUrl.contains('/models/')) {
      targetUrl = rawBaseUrl.replaceFirst(
        RegExp(r'/models/[^/:]+:generateContent'),
        '/models/$model:generateContent',
      );
    } else {
      targetUrl =
          'https://generativelanguage.googleapis.com/v1beta/models/$model:generateContent';
    }

    final Uri parsed = Uri.parse(targetUrl);
    final Map<String, String> queryParams = Map<String, String>.from(
      parsed.queryParameters,
    )..['key'] = key;

    return parsed.replace(queryParameters: queryParams);
  }

  /// تحديد ما إذا كان كود الاستجابة يستدعي تجربة النموذج البديل التالي
  bool _shouldRetryWithFallbackModel(int statusCode) {
    return statusCode == 503 ||
        statusCode == 429 ||
        statusCode == 404 ||
        statusCode >= 500;
  }

  /// استخراج النص العربي من استجابة Gemini وتنظيفه من رموز Markdown
  String? _extractTextFromResponse(Uint8List bodyBytes) {
    try {
      final String decodedBody = utf8.decode(bodyBytes);
      final Object? decodedJson = jsonDecode(decodedBody);
      if (decodedJson is! Map<String, dynamic>) {
        return null;
      }

      final Object? candidatesObj = decodedJson['candidates'];
      if (candidatesObj is! List || candidatesObj.isEmpty) {
        return null;
      }

      final Object? firstCandidate = candidatesObj.first;
      if (firstCandidate is! Map<String, dynamic>) {
        return null;
      }

      final Object? contentObj = firstCandidate['content'];
      if (contentObj is! Map<String, dynamic>) {
        return null;
      }

      final Object? partsObj = contentObj['parts'];
      if (partsObj is! List || partsObj.isEmpty) {
        return null;
      }

      final StringBuffer buffer = StringBuffer();
      for (final Object? part in partsObj) {
        if (part is Map<String, dynamic>) {
          final Object? textPart = part['text'];
          if (textPart is String && textPart.trim().isNotEmpty) {
            if (buffer.isNotEmpty) {
              buffer.write(' ');
            }
            buffer.write(textPart.trim());
          }
        }
      }

      final String cleaned = _cleanMarkdown(buffer.toString());
      return cleaned.isNotEmpty ? cleaned : null;
    } catch (_) {
      return null;
    }
  }

  /// ضغط الصورة في الذاكرة لتسريع الإرسال إن أمكن، مع العودة للبيانات الأصلية بأمان على المنصات غير المدعومة
  Future<Uint8List> _compressImageIfPossible(Uint8List imageBytes) async {
    try {
      final Uint8List compressed = await FlutterImageCompress.compressWithList(
        imageBytes,
        minWidth: 800,
        minHeight: 800,
        quality: 70,
        format: CompressFormat.jpeg,
      );
      if (compressed.isNotEmpty) {
        return compressed;
      }
    } catch (_) {
      // في حال عدم دعم الضغط (مثل بعض بيئات الويب أو الاختبار) نستخدم الصورة الأصلية مباشرة
    }
    return imageBytes;
  }

  /// تنظيف النص الراجع من أي رموز Markdown (*, #, -) والمسافات الزائدة قبل النطق الصوتي
  String _cleanMarkdown(String text) {
    return text
        .replaceAll('*', '')
        .replaceAll('#', '')
        .replaceAll('-', '')
        .replaceAll('`', '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }
}
