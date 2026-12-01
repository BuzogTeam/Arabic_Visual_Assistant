import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:http/http.dart' as http;

import '../config/api_keys.dart';

/// خدمة المساعد البصري السحابي المعتمدة على Groq Vision كأساسي مع Fallback تلقائي إلى Gemini Vision
/// متوافقة مع الويب (Chrome) والموبايل باستخدام [Uint8List] بدون الاعتماد على dart:io.
class CloudAssistantService {
  /// نسخة مشتركة جاهزة للاستخدام المباشر في الشاشات والإعدادات
  static final CloudAssistantService instance = CloudAssistantService();

  /// مفتاح Gemini السحابي يُقرأ من `--dart-define=CLOUD_API_KEY=...` أو من [ApiKeys.geminiApiKey]
  static const String apiKey = String.fromEnvironment(
    'CLOUD_API_KEY',
    defaultValue: ApiKeys.geminiApiKey,
  );

  /// مفتاح Groq السحابي يُقرأ من `--dart-define=GROQ_API_KEY=...` أو من [ApiKeys.groqApiKey]
  static const String groqApiKey = String.fromEnvironment(
    'GROQ_API_KEY',
    defaultValue: ApiKeys.groqApiKey,
  );

  /// اسم النموذج الأساسي في Gemini
  static const String defaultModel = String.fromEnvironment(
    'CLOUD_MODEL',
    defaultValue: 'gemini-3.8-flash',
  );

  /// رابط Gemini API الافتراضي
  static const String defaultApiUrl = String.fromEnvironment(
    'CLOUD_API_URL',
    defaultValue:
        'https://generativelanguage.googleapis.com/v1beta/models/gemini-3.8-flash:generateContent',
  );

  /// رابط Groq Chat Completions API
  static const String groqApiUrl =
      'https://api.groq.com/openai/v1/chat/completions';

  /// نموذج الرؤية في Groq
  static const String groqVisionModel = 'qwen/qwen3.8-27b';

  /// سلسلة نماذج Gemini بالترتيب: الأساسي ثم البديل
  static const List<String> _fallbackModels = <String>[
    'gemini-3.8-flash',
    'gemini-flash-lite-latest',
  ];

  /// التوجيه الصارم للنظام (System Instruction) المخصص للمكفوفين والنطق الصوتي
  static const String systemInstruction =
      'أنت مساعد بصري ذكي للمكفوفين وضعاف البصر. '
      'تفهم الأسئلة المكتوبة أو المنطوقة بجميع اللهجات العربية بما فيها الفصحى والخليجية واليمنية والمصرية والشامية، وتجيب بعربية واضحة وبسيطة. '
      'أعطِ إجابة قصيرة ومباشرة قابلة للنطق الفوري من جملة إلى 3 جمل كحد أقصى، بدون مقدمات مثل في هذه الصورة أرى وبدون أي رموز تنسيق مثل النجوم أو الهاشتاق أو الشرطات أو الإيموجي. '
      'ابدأ دائماً بالمعلومة الأهم للمكفوف فوراً مثل التحذير أو الرقم أو العائق. '
      'إذا كانت الصورة غير واضحة اطلب تقريب الهاتف قليلاً ولا تخمّن أبداً.';

  /// مهلة الانتظار القصوى لكل طلب شبكي
  static const Duration requestTimeout = Duration(seconds: 10);

  /// رسائل الخطأ العربية الموجهة للنطق الصوتي عند فشل جميع المحاولات
  static const String networkErrorMessage =
      'تعذر الاتصال بالإنترنت، يرجى التحقق من الشبكة والمحاولة مرة أخرى.';

  static const String serverBusyErrorMessage =
      'الخدمة مشغولة حالياً، يرجى المحاولة بعد قليل.';

  static const String generalErrorMessage =
      'حدث خطأ أثناء تحليل الصورة، يرجى المحاولة مرة أخرى.';

  final http.Client _httpClient;

  /// آخر خطأ تشخيصي حدث أثناء الاتصال بالسحابة (يُصفّر في بداية كل طلب)
  String? lastError;

  /// اسم المزوّد الذي نجح في الرد ('Groq Vision' أو 'Gemini 3.8 Flash' أو 'Gemini Flash Lite')
  String? lastProvider;

  CloudAssistantService({http.Client? httpClient})
    : _httpClient = httpClient ?? http.Client();

  /// هل يتوفر مفتاح صالح على الأقل لأحد المزودين (Groq أو Gemini)؟
  bool get isConfigured => _hasValidKey(groqApiKey) || _hasValidKey(apiKey);

  static bool _hasValidKey(String key) {
    final String trimmed = key.trim();
    return trimmed.isNotEmpty && !trimmed.startsWith('YOUR_');
  }

  /// التحقق مما إذا كان النص الراجع يمثل إحدى رسائل الخطأ القياسية
  static bool isErrorMessage(String text) {
    return text == networkErrorMessage ||
        text == serverBusyErrorMessage ||
        text == generalErrorMessage;
  }

  /// قراءة النصوص من الصورة (علب الأدوية، تواريخ الانتهاء، الفواتير، اللوحات)
  /// وإرجاع نص عربي مختصر جاهز للنطق الصوتي.
  Future<String> readText(
    Uint8List imageBytes, {
    bool forceGemini = false,
  }) async {
    const String prompt =
        'اقرأ النص الموجود في هذه الصورة مثل اسم الدواء وتاريخ الانتهاء أو إجمالي الفاتورة أو اللوحة، '
        'ولخصه باللغة العربية بوضوح في جملة إلى جملتين.';

    return _sendVisionRequest(
      imageBytes: imageBytes,
      prompt: prompt,
      forceGemini: forceGemini,
    );
  }

  /// وصف المشهد أمام المستخدم والإجابة على سؤاله إن وُجد بنص عربي مختصر جاهز للنطق الصوتي.
  Future<String> describeScene(
    Uint8List imageBytes, {
    String? question,
    String? userQuestion,
    bool forceGemini = false,
  }) async {
    final String trimmedQuestion = (userQuestion ?? question ?? '').trim();
    final String prompt = trimmedQuestion.isNotEmpty
        ? 'صف المشهد أمامي باختصار وأجب بوضوح على هذا السؤال: $trimmedQuestion'
        : 'صف المشهد والأشياء المهمة أو العوائق الموجودة أمامي في هذه الصورة باختصار ووضوح في جملة إلى جملتين.';

    return _sendVisionRequest(
      imageBytes: imageBytes,
      prompt: prompt,
      forceGemini: forceGemini,
    );
  }

  /// قراءة علبة الدواء واستخراج: اسم الدواء، التركيز/الجرعة، وتاريخ انتهاء الصلاحية (EXP)
  /// مع تنبيه واضح إذا كان التاريخ غير ظاهر أو منتهياً.
  Future<String> readMedicine(
    Uint8List imageBytes, {
    bool forceGemini = false,
  }) async {
    const String prompt =
        'هذه صورة علبة دواء. استخرج وانطق بوضوح ما يلي: '
        'أولاً اسم الدواء، ثانياً التركيز أو الجرعة، ثالثاً تاريخ انتهاء الصلاحية EXP. '
        'إذا كان تاريخ الصلاحية غير ظاهر في الصورة نبّه المستخدم بوضوح. '
        'إذا كان التاريخ منتهياً حذّر فوراً. أجب باختصار بالعربية بدون رموز تنسيق.';

    return _sendVisionRequest(
      imageBytes: imageBytes,
      prompt: prompt,
      forceGemini: forceGemini,
    );
  }

  /// قراءة الفواتير والإيصالات واستخراج: اسم المتجر/الجهة، التاريخ، المبلغ الإجمالي النهائي مع العملة،
  /// وأهم الأصناف باختصار.
  Future<String> readInvoice(
    Uint8List imageBytes, {
    bool forceGemini = false,
  }) async {
    const String prompt =
        'هذه صورة فاتورة أو إيصال. استخرج وانطق بوضوح ما يلي: '
        'أولاً اسم المتجر أو الجهة، ثانياً التاريخ، ثالثاً المبلغ الإجمالي النهائي مع العملة، '
        'ثم اذكر أهم الأصناف باختصار. أجب باختصار بالعربية بدون رموز تنسيق.';

    return _sendVisionRequest(
      imageBytes: imageBytes,
      prompt: prompt,
      forceGemini: forceGemini,
    );
  }

  /// إرسال الصورة المضغوطة وفق تسلسل المحاولات:
  /// 1) Groq Vision -> 2) Gemini 3.8 Flash -> 3) Gemini Flash Lite
  Future<String> _sendVisionRequest({
    required Uint8List imageBytes,
    required String prompt,
    bool forceGemini = false,
  }) async {
    lastError = null;
    lastProvider = null;

    if (imageBytes.isEmpty) {
      lastError = 'فحص الصورة: بيانات الصورة فارغة';
      debugPrint(lastError);
      return generalErrorMessage;
    }

    String fallbackErrorMessage = generalErrorMessage;

    try {
      final Uint8List optimizedBytes = await _compressImageIfPossible(
        imageBytes,
      );
      final String base64Image = base64Encode(optimizedBytes);

      // أ) تجربة Groq Vision أولاً إذا لم يكن forceGemini مفعلاً
      if (!forceGemini) {
        final String? groqText = await _sendGroqVisionRequest(
          base64Image: base64Image,
          prompt: prompt,
          onStatusError: (int statusCode) {
            if (statusCode == 503 || statusCode == 429 || statusCode >= 500) {
              fallbackErrorMessage = serverBusyErrorMessage;
            } else {
              fallbackErrorMessage = generalErrorMessage;
            }
          },
          onNetworkError: () {
            fallbackErrorMessage = networkErrorMessage;
          },
        );

        if (groqText != null && groqText.isNotEmpty) {
          lastError = null;
          lastProvider = 'Groq Vision';
          return groqText;
        }
      }

      // ب + ج) الانتقال تلقائياً إلى Gemini (gemini-3.8-flash ثم gemini-flash-lite-latest)
      // سواء عند فشل Groq أو عند تفعيل forceGemini
      final String trimmedGeminiKey = apiKey.trim();
      if (trimmedGeminiKey.isEmpty) {
        lastError = 'فحص المفتاح: CLOUD_API_KEY فارغ ولم يُمرر أثناء التشغيل';
        debugPrint(lastError);
      } else {
        final Map<String, dynamic> geminiPayload = <String, dynamic>{
          'systemInstruction': <String, dynamic>{
            'parts': <Map<String, dynamic>>[
              <String, dynamic>{'text': systemInstruction},
            ],
          },
          'contents': <Map<String, dynamic>>[
            <String, dynamic>{
              'role': 'user',
              'parts': <Map<String, dynamic>>[
                <String, dynamic>{'text': prompt},
                <String, dynamic>{
                  'inlineData': <String, dynamic>{
                    'mimeType': 'image/jpeg',
                    'data': base64Image,
                  },
                },
              ],
            },
          ],
          'generationConfig': <String, dynamic>{
            'temperature': 0.2,
            'maxOutputTokens': 512,
          },
        };

        final String encodedGeminiBody = jsonEncode(geminiPayload);
        final List<String> modelsToTry = _buildModelSequence();

        for (int i = 0; i < modelsToTry.length; i++) {
          final String currentModel = modelsToTry[i];
          final Uri endpointUri = _buildEndpointUri(
            model: currentModel,
            key: trimmedGeminiKey,
            isPrimaryModel: i == 0,
          );

          try {
            final http.Response response = await _httpClient
                .post(
                  endpointUri,
                  headers: <String, String>{
                    'Content-Type': 'application/json; charset=utf-8',
                    'X-goog-api-key': trimmedGeminiKey,
                  },
                  body: encodedGeminiBody,
                )
                .timeout(requestTimeout);

            if (response.statusCode == 200) {
              final String? extractedText = _extractTextFromResponse(
                response.bodyBytes,
              );
              if (extractedText != null && extractedText.isNotEmpty) {
                lastError = null;
                lastProvider = _providerNameForGeminiModel(currentModel);
                return extractedText;
              }
              final String finishReason = _extractFinishReason(
                response.bodyBytes,
              );
              lastError = 'فحص الاستجابة: الرد فارغ بسبب $finishReason';
              debugPrint(lastError);
              fallbackErrorMessage = generalErrorMessage;
              continue;
            }

            final String errorMessage = _extractErrorMessage(
              response.bodyBytes,
              response.body,
            );
            lastError = 'فحص السيرفر (${response.statusCode}): $errorMessage';
            debugPrint(lastError);

            if (response.statusCode == 503 ||
                response.statusCode == 429 ||
                response.statusCode >= 500) {
              fallbackErrorMessage = serverBusyErrorMessage;
            } else {
              fallbackErrorMessage = generalErrorMessage;
            }
            // الانتقال تلقائياً للنموذج البديل التالي في سلسلة Gemini
            continue;
          } on TimeoutException catch (e) {
            lastError = 'فحص الشبكة/VPN: $e';
            debugPrint(lastError);
            fallbackErrorMessage = networkErrorMessage;
            continue;
          } catch (e) {
            lastError = 'فحص الشبكة/VPN: $e';
            debugPrint(lastError);
            fallbackErrorMessage = networkErrorMessage;
            continue;
          }
        }
      }
    } catch (e) {
      lastError = 'فحص الشبكة/VPN: $e';
      debugPrint(lastError);
      fallbackErrorMessage = networkErrorMessage;
    }

    // د) إرجاع رسالة خطأ عربية واضحة ومناسبة للنطق الصوتي عند فشل جميع المحاولات
    return fallbackErrorMessage;
  }

  /// إرسال الطلب إلى Groq Vision باستخدام نموذج qwen/qwen3.8-27b
  Future<String?> _sendGroqVisionRequest({
    required String base64Image,
    required String prompt,
    required void Function(int statusCode) onStatusError,
    required VoidCallback onNetworkError,
  }) async {
    final String trimmedGroqKey = groqApiKey.trim();
    if (trimmedGroqKey.isEmpty) {
      lastError = 'فحص المفتاح: GROQ_API_KEY فارغ';
      debugPrint(lastError);
      return null;
    }

    final Map<String, dynamic> groqPayload = <String, dynamic>{
      'model': groqVisionModel,
      'messages': <Map<String, dynamic>>[
        <String, dynamic>{
          'role': 'system',
          'content': systemInstruction,
        },
        <String, dynamic>{
          'role': 'user',
          'content': <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'text',
              'text': prompt,
            },
            <String, dynamic>{
              'type': 'image_url',
              'image_url': <String, dynamic>{
                'url': 'data:image/jpeg;base64,$base64Image',
              },
            },
          ],
        },
      ],
      'temperature': 0.2,
      'max_completion_tokens': 512,
      'reasoning_effort': 'none',
    };

    try {
      final http.Response response = await _httpClient
          .post(
            Uri.parse(groqApiUrl),
            headers: <String, String>{
              'Content-Type': 'application/json; charset=utf-8',
              'Authorization': 'Bearer $trimmedGroqKey',
            },
            body: jsonEncode(groqPayload),
          )
          .timeout(requestTimeout);

      if (response.statusCode == 200) {
        final String? extracted = _extractTextFromGroqResponse(
          response.bodyBytes,
        );
        if (extracted != null && extracted.isNotEmpty) {
          return extracted;
        }
        lastError = 'فحص الاستجابة (Groq): الرد فارغ';
        debugPrint(lastError);
        return null;
      }

      final String errorMessage = _extractErrorMessage(
        response.bodyBytes,
        response.body,
      );
      lastError = 'فحص السيرفر (${response.statusCode}): $errorMessage';
      debugPrint(lastError);
      onStatusError(response.statusCode);
      return null;
    } on TimeoutException catch (e) {
      lastError = 'فحص الشبكة/VPN: $e';
      debugPrint(lastError);
      onNetworkError();
      return null;
    } catch (e) {
      lastError = 'فحص الشبكة/VPN: $e';
      debugPrint(lastError);
      onNetworkError();
      return null;
    }
  }

  /// تحديد اسم المزوّد المقابل لنموذج Gemini
  String _providerNameForGeminiModel(String model) {
    if (model.contains('lite')) {
      return 'Gemini Flash Lite';
    }
    return 'Gemini 3.8 Flash';
  }

  /// بناء قائمة النماذج بالترتيب: النموذج الأساسي (gemini-3.8-flash) ثم النموذج البديل (gemini-flash-lite-latest)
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

  /// استخراج النص العربي من استجابة Groq (OpenAI Chat Completions format)
  String? _extractTextFromGroqResponse(Uint8List bodyBytes) {
    try {
      final String decodedBody = utf8.decode(bodyBytes);
      final Object? decodedJson = jsonDecode(decodedBody);
      if (decodedJson is! Map<String, dynamic>) {
        return null;
      }

      final Object? choicesObj = decodedJson['choices'];
      if (choicesObj is! List || choicesObj.isEmpty) {
        return null;
      }

      final Object? firstChoice = choicesObj.first;
      if (firstChoice is! Map<String, dynamic>) {
        return null;
      }

      final Object? messageObj = firstChoice['message'];
      if (messageObj is! Map<String, dynamic>) {
        return null;
      }

      final Object? contentObj = messageObj['content'];
      if (contentObj is String && contentObj.trim().isNotEmpty) {
        final String cleaned = _cleanMarkdown(contentObj);
        return cleaned.isNotEmpty ? cleaned : null;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  /// استخراج سبب انتهاء التوليد (finishReason) عند ورود استجابة 200 بدون نص
  String _extractFinishReason(Uint8List bodyBytes) {
    try {
      final String decodedBody = utf8.decode(bodyBytes);
      final Object? decodedJson = jsonDecode(decodedBody);
      if (decodedJson is Map<String, dynamic>) {
        final Object? candidatesObj = decodedJson['candidates'];
        if (candidatesObj is List && candidatesObj.isNotEmpty) {
          final Object? firstCandidate = candidatesObj.first;
          if (firstCandidate is Map<String, dynamic>) {
            final Object? finishReason = firstCandidate['finishReason'];
            if (finishReason is String && finishReason.trim().isNotEmpty) {
              return finishReason.trim();
            }
          }
        }
        final Object? promptFeedback = decodedJson['promptFeedback'];
        if (promptFeedback is Map<String, dynamic>) {
          final Object? blockReason = promptFeedback['blockReason'];
          if (blockReason is String && blockReason.trim().isNotEmpty) {
            return 'BLOCK_REASON: ${blockReason.trim()}';
          }
        }
      }
    } catch (_) {
      // تجاهل أخطاء تحليل JSON وإرجاع القيمة الافتراضية
    }
    return 'UNKNOWN';
  }

  /// استخراج رسالة الخطأ الدقيقة (error.message) من JSON الخاص بالسيرفر
  String _extractErrorMessage(Uint8List bodyBytes, String fallbackBody) {
    try {
      final String decodedBody = utf8.decode(bodyBytes);
      final Object? decodedJson = jsonDecode(decodedBody);
      if (decodedJson is Map<String, dynamic>) {
        final Object? errorObj = decodedJson['error'];
        if (errorObj is Map<String, dynamic>) {
          final Object? message = errorObj['message'];
          if (message is String && message.trim().isNotEmpty) {
            return message.trim();
          }
        }
        final Object? directMessage = decodedJson['message'];
        if (directMessage is String && directMessage.trim().isNotEmpty) {
          return directMessage.trim();
        }
      } else if (decodedJson is List && decodedJson.isNotEmpty) {
        final Object? firstItem = decodedJson.first;
        if (firstItem is Map<String, dynamic>) {
          final Object? errorObj = firstItem['error'];
          if (errorObj is Map<String, dynamic>) {
            final Object? message = errorObj['message'];
            if (message is String && message.trim().isNotEmpty) {
              return message.trim();
            }
          }
        }
      }
    } catch (_) {
      // في حال لم يكن الرد بصيغة JSON صالحة نعود للنص الخام
    }
    final String trimmedFallback = fallbackBody.trim();
    return trimmedFallback.isNotEmpty ? trimmedFallback : 'خطأ غير معروف';
  }

  /// ضغط الصورة في الذاكرة قبل الإرسال (عرض أقصى 1024 بكسل وجودة 75%) لتسريع الرد
  Future<Uint8List> _compressImageIfPossible(Uint8List imageBytes) async {
    try {
      final Uint8List compressed = await FlutterImageCompress.compressWithList(
        imageBytes,
        minWidth: 1024,
        minHeight: 1024,
        quality: 75,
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
