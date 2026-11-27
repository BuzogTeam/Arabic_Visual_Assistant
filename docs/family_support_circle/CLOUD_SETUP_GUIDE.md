# دليل تجهيز الخدمات السحابية (Cloud Setup Guide)
## ميزة: دائرة العون العائلي (Family Support Circle)

هذا الدليل يوضح الخطوات العملية لتجهيز السحابات المطلوبة قبل أن يبدأ وكلاء الذكاء الاصطناعي أو المطورون في كتابة الكود وربطه بالتطبيق.

---

## السحابة الأولى: Firebase (إدارة البيانات، التزامن، والإشعارات)

### 1. إنشاء المشروع وربطه بتطبيق Flutter
1. ادخل إلى [Firebase Console](https://console.firebase.google.com/) وأنشئ مشروعاً جديداً (مثلاً: `Arabic-Visual-Assistant`).
2. ثبّت أدوات CLI على جهازك إن لم تكن مثبتة:
   ```bash
   npm install -g firebase-tools
   dart pub global activate flutterfire_cli
   ```
3. سجّل الدخول واربط التطبيق من مجلد المشروع الرئيسي:
   ```bash
   firebase login
   flutterfire configure
   ```
   > ستنتج هذه الخطوة ملف `lib/firebase_options.dart` وتضيف `google-services.json` (Android) و `GoogleService-Info.plist` (iOS).

### 2. تفعيل المصادقة (Firebase Authentication)
1. من القائمة الجانبية: **Build -> Authentication -> Get Started**.
2. فعّل خيار **Anonymous** (الدخول المجهول) كحد أدنى لكي يمتلك كل هاتف `uid` ثابتاً وفريداً دون إجبار الكفيف على إدخال بريد إلكتروني وكلمة مرور.
   *(اختياري لاحقاً: يمكن إضافة تسجيل الدخول برقم الهاتف أو Google).*

### 3. تفعيل قاعدة البيانات (Cloud Firestore)
1. من القائمة الجانبية: **Build -> Firestore Database -> Create Database**.
2. اختر أقرب منطقة جغرافية (مثل `europe-west3` أو `me-central1` للشرق الأوسط).
3. ابدأ في **Test Mode** مؤقتاً أثناء التطوير، ثم حدّث قواعد الأمان (`firestore.rules`) قبل النشر.
4. **الهيكلة المخططة للمجموعات (Collections):**
   - `users/{uid}`: بيانات المستخدم، الدور (`blind` / `family`)، `fcmToken`، وحالة التوفر `isAvailable`.
   - `families/{familyId}`: رمز الدعوة `inviteCode`، معرّف الكفيف `blindUserId`، وقائمة الأعضاء.
   - `help_requests/{requestId}`: الطلبات النشطة وحالاتها (`pending`, `accepted`, `blind_approved`, `connected`, `timeout`, `ended`).

### 4. تفعيل الإشعارات (Firebase Cloud Messaging - FCM)
1. في **Project Settings -> Cloud Messaging**: تأكد من تفعيل **Cloud Messaging API (V1)**.
2. **صوت الإشعار المميز (مهم جداً):**
   - جهّز ملف صوتي واضح ومميز بصيغة `.mp3` أو `.wav` (مثلاً `family_alert.mp3` مدته 3-5 ثوانٍ).
   - لـ **Android**: ضع الملف داخل `android/app/src/main/res/raw/family_alert.mp3`.
   - لـ **iOS**: ضع الملف داخل مجلد `ios/Runner/` وأضفه عبر Xcode كـ Bundle Resource، وفعّل **Push Notifications** و **Background Modes (Remote notifications)** في Xcode.

### 5. تفعيل Cloud Functions (لإرسال الإشعارات وتحديث الحالات تلقائياً)
> *ملاحظة: يتطلب Cloud Functions ترقية الخطة إلى **Blaze (Pay as you go)** في Firebase، وهي مجانية تماماً ضمن الحد الشهري الضخم (2 مليون استدعاء مجاني شهرياً).*
1. شغّل تهيئة Functions في مجلد جانبي أو داخل المشروع:
   ```bash
   firebase init functions
   ```
2. ستتولى الـ Cloud Function المهمتين التاليتين تلقائياً:
   - عند إنشاء مستند في `help_requests`: إرسال إشعار FCM بصوت `family_alert` للأفراد المتاحين فقط (`isAvailable == true`).
   - عند تغيير حالة الطلب إلى `accepted`: إرسال إشعار تحديث صامت (أو تحديث رسالة الإشعار) لبقية الأفراد لإعلامهم أن *"فلاناً استجاب للمساعدة"*.

---

## السحابة الثانية: Agora RTC (لبث كاميرا الكفيف + الصوت ثنائي الاتجاه)

> **لماذا Agora؟** أسهل وأسرع من إعداد خوادم WebRTC TURN/STUN يدوياً، وتعطي **10,000 دقيقة مجانية شهرياً**.

1. أنشئ حساباً في [Agora Console](https://console.agora.io/).
2. أنشئ مشروعاً جديداً (اختر **Testing Mode: APP ID** للبداية السريعة، أو **Secured Mode: APP ID + Token** للإنتاج).
3. انسخ **App ID** واحفظه في ملف مفاتيح المشروع (`lib/config/api_keys.dart` أو ملف البيئة `.env`).
4. لا تحتاج لتجهيز خوادم وسائط إضافية؛ مكتبة `agora_rtc_engine` في Flutter تتصل مباشرة بـ Agora Cloud باستخدام `channelName = requestId`.

---

## السحابة الثالثة: روابط الدعوة العميقة (Deep Links / App Links)

1. لكي يضغط فرد العائلة على الرابط فيفتح التطبيق مباشرة ويرتبط بالكفيف:
   - استخدم مساراً مخصصاً (Custom URL Scheme) مثل: `basira://family/join?code=XXXX` للتجربة الفورية.
   - وللإنتاج (فتح الرابط من الواتساب حتى لو التطبيق مغلق): جهّز **Android App Links** (`assetlinks.json`) و **iOS Universal Links** (`apple-app-site-association`) على أي استضافة مجانية (مثل **Firebase Hosting**).

---

## قائمة التحقق السريعة قبل تشغيل وكلاء الذكاء الاصطناعي:
- [ ] تم تشغيل `flutterfire configure` وتوليد `lib/firebase_options.dart`.
- [ ] تم تفعيل Anonymous Auth و Firestore Database في Firebase.
- [ ] تم توفير ملف الصوت المميز `family_alert.mp3`.
- [ ] تم نسخ **Agora App ID** وإضافته في `lib/config/api_keys.dart`.
