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

### 4. تفعيل الإشعارات عبر OneSignal (بدلاً من Cloud Functions — مجاني 100% بدون بطاقة)
> باستخدام **OneSignal**، يبقى مشروع Firebase على الخطة المجانية (**Spark Plan**) دون الحاجة لترقية الحساب أو كتابة Cloud Functions.

1. أنشئ حساباً مجانياً في [OneSignal](https://onesignal.com/) وأنشئ تطبيقاً جديداً (مثلاً `Basira Family`).
2. **ربط Android بـ OneSignal:**
   - من Firebase Console: ادخل إلى **Project Settings -> Service Accounts -> Generate new private key** لتحميل ملف JSON الخاص بحساب الخدمة.
   - في OneSignal: اختر **Google Android (FCM)** وارفع ملف JSON.
3. **ربط iOS بـ OneSignal (عند البناء لـ iOS):**
   - ارفع شهادة **APNs Key (.p8)** من حساب Apple Developer داخل إعدادات Apple iOS في OneSignal.
4. **إعداد الصوت المميز للإشعار:**
   - جهّز ملفاً صوتياً واضحاً ومميزاً (مثل `family_alert.mp3` أو `.wav` مدته 3-5 ثوانٍ).
   - لـ **Android**: ضع الملف داخل `android/app/src/main/res/raw/family_alert.mp3`.
   - لـ **iOS**: ضع الملف داخل مجلد `ios/Runner/` وأضفه عبر Xcode كـ Bundle Resource، وفعّل **Push Notifications** و **Background Modes (Remote notifications)** في Xcode.
   - في لوحة تحكم OneSignal: أنشئ **Notification Category / Channel** باسم `family_help_high_priority` واضبط الصوت المخصص ليكون `family_alert` والأولوية **Urgent / High**.
5. **نسخ المفاتيح:**
   - من **Settings -> Keys & IDs** في OneSignal انسخ:
     - **OneSignal App ID**
     - **REST API Key**
   - أضفهما في `lib/config/api_keys.dart` (ملاحظة: لأغراض الـ MVP/الهاكاثون يمكن استخدامه مباشرة، وللإنتاج يُفضل إخفاء الـ REST Key خلف Proxy بسيط لاحقاً).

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
- [ ] تم تفعيل Anonymous Auth و Firestore Database في Firebase (خطة Spark المجانية).
- [ ] تم إنشاء تطبيق OneSignal وربطه بملف Service Account من Firebase.
- [ ] تم توفير ملف الصوت المميز `family_alert.mp3` وإعداد القناة في OneSignal.
- [ ] تم نسخ **OneSignal App ID** و **REST API Key** و **Agora App ID** وإضافتهم في `lib/config/api_keys.dart`.
