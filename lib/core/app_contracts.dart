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

/// حالات طلب المساعدة في Firestore (help_requests/{requestId}).
enum HelpRequestStatus {
  pending,       // تم إرسال الطلب وينتظر استجابة العائلة
  accepted,      // استجاب أول فرد عائلة وضغط "قبول المساعدة"
  blindApproved, // الكفيف وافق على مشاركة الكاميرا
  connected,     // الجلسة الصوتية والمرئية جارية
  timeout,       // انتهى الوقت (45 ثانية) ولم يستجب أحد (فائتة)
  ended,         // انتهت الجلسة (منتهية)
  cancelled,     // ألغى الكفيف الطلب قبل البدء (ملغية)
  declined,      // رفض/اعتذر فرد العائلة عن الطلب (مرفوضة)
}

/// نموذج طلب المساعدة المتزامن عبر Firestore.
class HelpRequestModel {
  final String requestId;
  final String blindUserId;
  final String familyId;
  final String? callerName;
  final String? targetMemberId;
  final String? targetMemberName;
  final HelpRequestStatus status;
  final String? rawStatus;
  final String? acceptedByUserId;
  final String? acceptedByName;
  final String agoraChannelId;
  final bool isFaceBlurEnabled;
  final double? latitude;
  final double? longitude;
  final String? locationUrl;
  final DateTime createdAt;
  final DateTime expiresAt;

  HelpRequestModel({
    required this.requestId,
    required this.blindUserId,
    required this.familyId,
    this.callerName,
    this.targetMemberId,
    this.targetMemberName,
    required this.status,
    this.rawStatus,
    this.acceptedByUserId,
    this.acceptedByName,
    required this.agoraChannelId,
    required this.isFaceBlurEnabled,
    this.latitude,
    this.longitude,
    this.locationUrl,
    required this.createdAt,
    required this.expiresAt,
  });
}

/// نموذج سجل مشاركة الموقع الجغرافي الحيّ بين أفراد العائلة عبر Firestore.
class SharedLocationModel {
  final String locationId;
  final String familyId;
  final String senderUid;
  final String senderName;
  final double latitude;
  final double longitude;
  final double? accuracy;
  final String? address;
  final String mapsUrl;
  final DateTime sentAt;

  const SharedLocationModel({
    required this.locationId,
    required this.familyId,
    required this.senderUid,
    required this.senderName,
    required this.latitude,
    required this.longitude,
    this.accuracy,
    this.address,
    required this.mapsUrl,
    required this.sentAt,
  });
}