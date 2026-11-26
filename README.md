# شراع — المساعد البصري الذكي للمكفوفين وضعاف البصر

> هاكاثون شراع 2026 (SHIRAA 2026) · مسار المجتمع والأثر الاجتماعي · نسخة MVP
> تطبيق Flutter يعمل بأسلوب **الصوت أولاً**: أزرار ضخمة، اهتزاز لمسي، نطق عربي، وذكاء اصطناعي يعمل على الهاتف بدون إنترنت.

## 1) فكرة المشروع

يساعد التطبيق الكفيف على معرفة ما حوله بثلاث طرق، كل طريقة بزر واحد ضخم في الشاشة الرئيسية:

| الزر | ما يفعله | الاتصال |
|---|---|---|
| **استكشاف المحيط** | يتعرف على العوائق وينطقها فوراً مع اتجاهها (يمينك / أمامك / يسارك) | بدون إنترنت |
| **اسأل المساعد الذكي** | وصف تفصيلي للمشهد، قراءة نص (دواء، فاتورة)، أو إجابة عن سؤال صوتي | يحتاج إنترنت |
| **اطلب مساعدة العائلة** | رسالة جاهزة بموقعك أو اتصال بفرد من العائلة | رسالة / اتصال |

## 2) دور الذكاء الاصطناعي

1. **ذكاء اصطناعي محلي (Edge AI) — `EdgeVisionService`:** نموذج رؤية حاسوبية خفيف (YOLO بصيغة TFLite/LiteRT) يعمل داخل الهاتف على ≈ 3 إطارات/ثانية.
   - الدخل `[1, 3, 320, 320]` (NCHW، RGB، تطبيع 0..1، Letterbox بحشوة رمادية 114).
   - الخرج `[1, 84, 2100]`، عتبة الثقة `0.45`، NMS بـ `IoU = 0.50`.
   - يحسب اتجاه الجسم ومساحته النسبية لتحديد الأقرب.
   - **منطق النطق الذكي:** أكبر 3 أجسام فقط، يجب أن يثبت الجسم في إطارين متتاليين، ولا تكرار لنفس الفئة قبل 3 ثوانٍ.
2. **ذكاء اصطناعي سحابي — `CloudAssistantService`:** نموذج متعدد الوسائط (مثل Gemini Flash / Groq) يستقبل الصورة والسؤال الصوتي ويجيب بالعربية.
3. **النطق والإدخال الصوتي:** `flutter_tts` (نطق عربي بأصوات النظام بدون إنترنت) و`speech_to_text` (سؤال صوتي).

**الظهور في تجربة الاستخدام:** شارة "مدعوم بالذكاء الاصطناعي" في الشاشة الرئيسية وشاشة الاستكشاف، ورسم مربعات الأجسام مع نسبة الثقة والاتجاه أثناء الفحص، وشاشة الإعدادات توضح حالة كل مكوّن.

**شبكة العون العائلي (MVP):** نطاق هذه النسخة أفراد العائلة فقط عبر رمز دعوة عائلي بسيط، دون شبكة متطوعين عامة.

## 3) هيكل المشروع (Feature-First + MVVM)

```
lib/
├── main.dart
├── core/
│   ├── theme/            app_colors.dart · app_theme.dart
│   ├── constants/        app_constants.dart   (العتبات، الأبعاد، رسائل TODO)
│   ├── widgets/          accessible_widgets.dart (الزر الضخم، شارة الذكاء الاصطناعي)
│   └── services/
│       ├── tts_haptic_service.dart      النطق العربي + الاهتزاز
│       ├── edge_vision_service.dart     معالجة YOLO + النطق الذكي + المحاكاة
│       ├── cloud_assistant_service.dart المساعد السحابي
│       ├── family_help_service.dart     العون العائلي
│       ├── app_settings.dart            الإعدادات المحفوظة
│       └── camera_helper.dart           فتح الكاميرا والأذونات
└── features/
    ├── home/presentation/       home_screen.dart
    ├── vision/presentation/     live_vision_screen.dart
    ├── cloud_ai/presentation/   cloud_ask_screen.dart
    ├── family/presentation/     family_circle_screen.dart
    └── settings/presentation/   settings_screen.dart
```

كل شاشة تحتوي ViewModel (`ChangeNotifier`) في نفس ملفها، والخدمات مفردات (Singletons) بدون مكتبات إدارة حالة إضافية.

## 4) طريقة التشغيل

> المستودع يحتوي `lib/` و`pubspec.yaml` فقط، لذلك أنشئ هيكل المنصات أولاً.

```bash
# 1) أنشئ مشروع Flutter (مرة واحدة) ثم استبدل lib/ و pubspec.yaml بملفات هذا المستودع
flutter create --org com.shiraa --project-name shiraa_visual_assistant .

# 2) نزّل المكتبات
flutter pub get

# 3) شغّل على هاتف حقيقي (الكاميرا والاهتزاز لا تعملان جيداً في المحاكي)
flutter run
```

يعمل التطبيق فوراً بـ **وضع المحاكاة** حتى بدون ملف النموذج أو أي مفتاح: اضغط «استكشاف المحيط» ثم «ابدأ الفحص».

### الأذونات المطلوبة

**Android** — `android/app/src/main/AndroidManifest.xml` (داخل `<manifest>`):

```xml
<uses-permission android:name="android.permission.CAMERA"/>
<uses-permission android:name="android.permission.RECORD_AUDIO"/>
<uses-permission android:name="android.permission.INTERNET"/>
<uses-permission android:name="android.permission.VIBRATE"/>
<uses-permission android:name="android.permission.ACCESS_FINE_LOCATION"/>
<uses-permission android:name="android.permission.ACCESS_COARSE_LOCATION"/>
<queries>
  <intent><action android:name="android.intent.action.TTS_SERVICE"/></intent>
  <intent><action android:name="android.speech.RecognitionService"/></intent>
  <intent><action android:name="android.intent.action.VIEW"/><data android:scheme="sms"/></intent>
  <intent><action android:name="android.intent.action.VIEW"/><data android:scheme="tel"/></intent>
</queries>
```

اضبط `minSdkVersion` على 21 على الأقل (24 إذا فعّلت `tflite_flutter`).

**iOS** — `ios/Runner/Info.plist`: أضف `NSCameraUsageDescription` و`NSMicrophoneUsageDescription` و`NSSpeechRecognitionUsageDescription` و`NSLocationWhenInUseUsageDescription` بنصوص عربية توضح السبب، و`LSApplicationQueriesSchemes` بالقيمتين `sms` و`tel`. وفي `ios/Podfile` فعّل `PERMISSION_CAMERA=1` و`PERMISSION_MICROPHONE=1` لمكتبة `permission_handler`.

## 5) ربط الأجزاء الناقصة (لأعضاء الفريق)

كل موضع يحتاج ملفاً أو مفتاحاً فيه تعليق `TODO` بالعربية يشرح ما المطلوب.

### أ) النموذج المحلي (عضو الذكاء الاصطناعي)

1. أنشئ `assets/models/` وضع فيه `model.tflite` و`labels.txt` (اسم فئة في كل سطر وبنفس ترتيب التدريب).
2. في `pubspec.yaml`: فك تعليق قسم `assets:` وسطر `tflite_flutter`، ثم `flutter pub get`.
3. في `lib/core/services/edge_vision_service.dart`:
   - أضف `import 'package:tflite_flutter/tflite_flutter.dart';`
   - فك تعليق الصنف `TfliteEdgeRunner` في آخر الملف.
   - في `init()` فك تعليق `_runner = await TfliteEdgeRunner.load();`
4. تحقق من شكل الدخل/الخرج بسكربت `test_tflite.py` المرفق. إذا كان الدخل NHWC بدّل ترتيب القنوات في `preprocessCameraImage`، وإذا كان الخرج `[1, 2100, 84]` مرّر `transposed: true` إلى `decodeOutput`.
5. أضف الأسماء العربية لفئاتكم المخصصة في `AppConstants.arabicLabels` (درج، حفرة، فئات العملات...).

### ب) المساعد السحابي (عضو الذكاء الاصطناعي السحابي)

لا تكتب المفتاح في الكود. مرّره وقت التشغيل:

```bash
flutter run \
  --dart-define=CLOUD_API_URL=https://<رابط-الخدمة> \
  --dart-define=CLOUD_API_KEY=<المفتاح-محلياً-فقط> \
  --dart-define=CLOUD_MODEL=<اسم-النموذج-اختياري>
```

ثم عدّل شكل الطلب ومسار قراءة الرد في `cloud_assistant_service.dart` ليطابق مزودكم (تعليقات `TODO` توضح صيغتي Gemini وGroq). بدون الإعدادات تعرض الشاشة إجابة **تجريبية** موسومة بوضوح.

### ج) شبكة العائلة (عضو الباك إند)

مرّر `FAMILY_BACKEND_URL` و`FAMILY_BACKEND_KEY` عبر `--dart-define`، ثم نفّذ مواضع `TODO` في `family_help_service.dart`: مزامنة الأفراد، التحقق من رمز الدعوة، وإرسال إشعار Push فوري (FCM / Supabase Edge Function).

## 6) معايير الوصولية (HCI)

- **التباين:** خلفية `#0A0E14` مع أصفر `#FFD60A` (13.7:1) وسماوي `#38BDF8` (9.0:1) ونص أبيض (19.3:1)، وكلها تحقق WCAG AAA (≥ 7:1).
- **الأحجام:** كل زر رئيسي ارتفاعه ≥ 72px بعرض الشاشة وبمسافات ≥ 16px، والعناوين 24–28sp عريضة والنص 18–20sp.
- **تغذية راجعة متعددة الحواس:** كل ضغطة = اهتزاز مميز (نبضة للضغط، نبضتان للتحذير، ثلاث نبضات قوية للخطر) + نطق عربي فوري.
- **قارئ الشاشة:** `Semantics` بالعربية (اسم + تلميح) على كل عنصر تفاعلي، والحالة لا تعتمد على اللون وحده (أيقونة + نص).
- **الاتجاه:** واجهة RTL وطولية فقط.

## 7) المكتبات المستخدمة

| المكتبة | الاستخدام |
|---|---|
| `camera` | بث الكاميرا الحي والتقاط الصور |
| `flutter_tts` | النطق العربي بدون إنترنت |
| `speech_to_text` | السؤال الصوتي العربي |
| `permission_handler` | أذونات الكاميرا |
| `shared_preferences` | حفظ الإعدادات وقائمة العائلة محلياً |
| `http` | الاتصال بالمساعد السحابي |
| `url_launcher` · `share_plus` · `geolocator` | اتصال/رسالة العائلة، مشاركة الرمز، الموقع |
| `flutter_localizations` | واجهة عربية RTL |
| `tflite_flutter` (معطلة حتى جاهزية النموذج) | الاستدلال الحقيقي (LiteRT) |

أدوات التطوير: Flutter / Dart، وClaude (Anthropic) في توليد الهيكل البرمجي الأولي.

## 8) الأمان والخصوصية

- لا توجد مفاتيح API أو بيانات شخصية داخل الكود؛ كل الأسرار عبر `--dart-define`.
- قائمة العائلة وإعدادات المستخدم محفوظة على الهاتف فقط في هذه النسخة.
- الاستكشاف المحلي لا يرسل أي صورة خارج الهاتف. الصور لا تُرسل إلا عند طلب المستخدم للمساعد السحابي.

## 9) حدود النسخة الحالية (للشفافية)

- كُتب الكود دون تشغيل `flutter pub get` أو `flutter analyze` أو الاختبار على جهاز، فشغّل `flutter analyze` أولاً وصحّح أي اختلاف في إصدارات المكتبات.
- الاستدلال الحقيقي معطّل حتى وضع النموذج؛ ما يُعرض الآن هو وضع المحاكاة (موسوم بوضوح في الواجهة).
- رسالة المساعدة العائلية تفتح تطبيق الرسائل ويحتاج إرسالها ضغطة يدوية؛ الإرسال التلقائي يتطلب ربط الخادم (القسم 5-ج).
- تحويل صور الكاميرا يعتمد على `sensorOrientation`؛ إذا ظهرت المربعات مقلوبة على جهاز معين بدّل زاوية التدوير في `preprocessCameraImage`.
- قائمة الفئات الافتراضية COCO حتى يُوضع `labels.txt`.
