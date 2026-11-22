import 'dart:io';
import 'dart:typed_data';

/// ============================================================================
/// 1. عقد المسار الأول (Edge AI & Privacy Vision)
/// يُسلّم للمسار الثالث (الرادار الأوفلاين) والرابع (تشويش الوجوه) والثاني (أسماء ملفات الصوت)
/// ============================================================================

/// نتيجة التعرف المحلي على العوائق والعملات من نموذج YOLOv8-nano (model.tflite)
class DetectionResult {
  final String label;       // المعرف الإنجليزي المطابق لـ labels.txt واسم ملف MP3 (مثل: 'stairs', 'car', 'currency_1000')
  final String arabicName;  // النص العربي للنطق (مثل: 'درج أمامك', 'ألف ريال')
  final double confidence;  // نسبة الثقة (لا يُنطق إلا إذا تجاوز 0.75 في إطارين متتاليين)

  DetectionResult({
    required this.label,
    required this.arabicName,
    required this.confidence,
  });
}

/// واجهة محرك الرؤية الحاسوبية الأوفلاين (TFLite + YOLOv8-nano)
abstract class IEdgeDetector {
  /// تحميل assets/models/model.tflite و assets/models/labels.txt في الذاكرة
  Future<void> loadModel();

  /// تحليل إطار الكاميرا (بمعدل 3 إطارات/ثانية لتقليل استهلاك البطارية بنسبة 80%)
  /// تُرجع النتيجة فقط عند تجاوز نسبة الثقة 75% في إطارين متتاليين
  Future<List<DetectionResult>> detectFrame(Uint8List imageBytes);

  void dispose();
}

/// واجهة وحدة تشويش الوجوه التلقائي (Google ML Kit Face Detection)
abstract class IFaceBlurService {
  /// يكتشف الوجوه محلياً خلال < 15ms، يوسّع مربع التشويش بنسبة 20%،
  /// ويرسم طبقة ضبابية (Gaussian Blur) أو مربعاً معتماً قبل الإرسال للمتطوع
  Future<Uint8List> blurFacesInImage(Uint8List rawImageBytes);

  void dispose();
}

/// ============================================================================
/// 2. عقد المسار الثاني (Cloud Multimodal AI & Voice) - مسارك
/// يُسلّم للمسار الثالث (زر اسأل الذكاء الاصطناعي + النطق الصوتي للتطبيق بالكامل)
/// ============================================================================

class CloudAiResponse {
  final String answerText;  // إجابة عربية قصيرة ومباشرة بدون رموز Markdown جاهزة للنطق
  final bool isSuccess;
  final String? errorMessage;

  CloudAiResponse({
    required this.answerText,
    required this.isSuccess,
    this.errorMessage,
  });
}

/// واجهة خدمة الذكاء الاصطناعي السحابي (Gemini Flash / Groq API)
abstract class ICloudAiService {
  /// إرسال الصورة المضغوطة مع سؤال المستخدم الصوتي وإرجاع إجابة خلال < ثانيتين
  Future<CloudAiResponse> analyzeImage({
    required File imageFile,
    required String userQuestion,
  });
}

/// واجهة طبقة الصوت (TTS + STT + منع التداخل Cooldown + خطة طوارئ MP3)
abstract class IVoiceManager {
  /// تهيئة المحرك وفحص توفر حزمة الصوت العربي على الجهاز
  Future<void> init();

  /// نطق تنبيهات الرادار الأوفلاين مع فترة صمت ذكية (Cooldown = 4 ثوانٍ)
  /// وتشغيل ملف assets/audio/{label}.mp3 تلقائياً إذا لم تتوفر حزمة الصوت العربي
  Future<void> speakAlert(String label, String arabicText);

  /// نطق إجابات الذكاء السحابي أو رسائل النظام فوراً بدون Cooldown
  Future<void> speakDirect(String arabicText);

  /// تحويل سؤال الكفيف الصوتي باللهجة العربية إلى نص (STT)
  Future<String?> listenToArabicQuestion();

  /// إيقاف النطق الحالي فوراً
  Future<void> stopSpeaking();
}

/// ============================================================================
/// 3. عقد المسار الرابع (Live Help & Privacy Network)
/// يُسلّم للمسار الثالث (زر طلب العون البشري وربط Firebase Firestore)
/// ============================================================================

enum UserRole { blind, family, volunteer }

enum HelpRequestStatus {
  callingFamily,     // الأولوية لقائمة العائلة والأصدقاء الموثوقين
  callingVolunteers, // الانتقال للمتطوعين المعتمدين في حال عدم الرد
  connected,
  ended,
}

class HelpRequestModel {
  final String requestId;
  final String blindUserId;
  final HelpRequestStatus status;
  final bool isFaceBlurEnabled; // تفعيل التشويش التلقائي للوجوه لحماية خصوصية الأسرة
  final DateTime createdAt;


  HelpRequestModel({
    required this.requestId,
    required this.blindUserId,
    required this.status,
    required this.isFaceBlurEnabled,
    required this.createdAt,
  });
}