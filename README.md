# بصيرة — Bassera | المساعد البصري الذكي للمكفوفين وضعاف البصر

> **هاكاثون شِراع 2026 (Sheraa Hackathon 2026) · مسار المجتمع والأثر الاجتماعي**
>
> تطبيق Android متكامل مبني بـ **Flutter** بمنهجية **الصوت أولاً (Voice-First)** والوصولية الشاملة (TalkBack / WCAG AAA) لتمكين المكفوفين وضعاف البصر من التنقل والاستقلالية والتواصل الآمن مع العائلة — بمعمارية **ذكاء اصطناعي هجينة (Hybrid AI)** وموثوقية عالية على الشبكات المحلية **بدون الحاجة إلى VPN**.

---

## 📸 واجهات التطبيق (App Screenshots)

<p align="center">
  <table>
    <tr>
      <td align="center" width="25%">
        <img src="docs/01_home.png" alt="الشاشة الرئيسية - بصيرة" width="210" />
        <br />
        <strong>الشاشة الرئيسية</strong><br />
        <sub>Home & Voice-First Hub</sub>
      </td>
      <td align="center" width="25%">
        <img src="docs/02_live_vision.png" alt="استكشاف المحيط بدون إنترنت" width="210" />
        <br />
        <strong>استكشاف المحيط (أوفلاين)</strong><br />
        <sub>Offline Edge AI (YOLO11n)</sub>
      </td>
      <td align="center" width="25%">
        <img src="docs/03_cloud_ai.png" alt="اسأل المساعد الذكي" width="210" />
        <br />
        <strong>المساعد الذكي السحابي</strong><br />
        <sub>Cloud AI & Auto-Flash</sub>
      </td>
      <td align="center" width="25%">
        <img src="docs/04_family_circle.png" alt="دائرة العون العائلي" width="210" />
        <br />
        <strong>دائرة العون العائلي</strong><br />
        <sub>Live SOS, GPS & History</sub>
      </td>
    </tr>
  </table>
</p>

---

## 1) نظرة عامة والمعمارية الهجينة (Overview & Hybrid AI Architecture)

يجمع تطبيق **بصيرة (Bassera)** بين ثلاث ركائز مترابطة تعمل بتكامل سلس باللمس والأوامر الصوتية العربية:

| الركيزة | الوظيفة الأساسية | نمط التشغيل |
| --- | --- | --- |
| **1. استكشاف المحيط (Offline Edge AI)** | كشف فوري للعوائق والأجسام محلياً مع تحديد الاتجاه والقرب ونطق عربي ذكي مانع للإرهاق الصوتي | **محلي 100% بدون إنترنت** (`TFLite / YOLO11n`) |
| **2. المساعد الذكي السحابي (Cloud AI)** | وصف المشهد، قراءة النصوص والأدوية والفواتير، الأسئلة الصوتية الحرة، وتحليل صور المعرض | **ذكاء اصطناعي سحابي** (`Groq Vision` + `Gemini Flash` Fallback) |
| **3. العون العائلي المباشر (Live Family Help)** | مكالمات فيديو وصوت فورية بموافقة الخصوصية، تنبيهات FCM بالخلفية/الإغلاق التام، مشاركة الموقع الحي، وسجل مكالمات كامل | **سحابي موثوق بدون VPN** (`Firebase` + `Agora RTC` + `Render`) |

### موثوقية بدون VPN على الشبكات المحلية (No-VPN Reliability)
- يبدأ اتصال الفيديو عبر **Agora RTC** بوضع **الاتصال المباشر أولاً (Direct-First)** عبر `CloudProxyType.noneProxy`، وعند أي تعثّر أو قيود شبكة (CGNAT / حجب منافذ UDP) ينتقل تلقائياً وبسلاسة إلى **Agora Cloud Proxy (`udpProxy` ← `tcpProxy`)** بدون الحاجة لأي VPN.
- يجلب التطبيق رموز المكالمات ديناميكياً من خادم **Render** مع مهلة ممتدة وإعادة محاولة تلقائية لتجاوز الإيقاظ البارد (Cold Start).

---

## 2) الميزات الأساسية (Core Features)

### أ) الذكاء الاصطناعي المحلي بدون إنترنت — Edge AI (`LiveVisionScreen`)
- استدلال محلي فوري على الجهاز باستخدام نموذج **YOLO11n** عبر `tflite_flutter` / LiteRT (`assets/models/model.tflite` و`assets/models/labels.txt`).
- **بوابة النطق الذكي (`SmartSpeechGate`):** تنطق أقرب 3 أجسام فقط بعد ثباتها في إطارين متتاليين مع فترة تهدئة (`3.5s`) وتحديد الاتجاه (`أمامك` / `على يمينك` / `على يسارك`) وتنبيه اهتزازي قوي عند القرب الشديد.
- **معاينة كاميرا نظيفة 100%:** إزالة جميع العناصر العائمة فوق الكاميرا ووضع شارة الحالة خارج إطار المعاينة.
- **حماية صارمة لإذن الكاميرا ودورة الحياة:** عند رفض إذن الكاميرا يتوقف النموذج المحلي تماماً بلا أي اكتشافات وهمية مع شارة واضحة (`إذن الكاميرا مطلوب`) وزر **«تفعيل إذن الكاميرا»**، كما يتوقف الفحص والنطق تلقائياً فور انتقال التطبيق للخلفية.
- تحكم ذكي تلقائي ويدوي بالفلاش (`AutoTorchController`) حسب سطوع المشهد.

### ب) المساعد الذكي السحابي — Cloud AI Assistant (`CloudAskScreen`)
- **تحليل متعدد الأنماط:** وصف المشهد، قراءة النصوص العربية والإنجليزية، قراءة علب الأدوية وتواريخ الصلاحية، قراءة الفواتير، والأسئلة الصوتية الحرة بالعربية عبر `Groq Vision` مع تحوّل تلقائي إلى `Gemini Flash`.
- **فلاش تلقائي افتراضياً (`FlashMode.auto`):** يضبط الفلاش تلقائياً عند تهيئة الكاميرا والعودة من المعرض وقبل الالتقاط، مع دعم كامل للتجاوز اليدوي والصوتي (`شغل الفلاش` ← `FlashMode.torch`، `طف الفلاش` ← `FlashMode.off`، `فلاش تلقائي` ← `FlashMode.auto`).
- **معاينة نظيفة، حارس أذونات، واستيراد صور بملء الصندوق:** لا توجد أي أزرار أو شارات فوق الكاميرا/الصورة، وتُعرض الصورة المستوردة من المعرض بملء صندوق المعاينة بالكامل (`BoxFit.cover`)، مع حارس صارم لأذونات الكاميرا والميكروفون وإيقاف تلقائي للنطق/الاستماع في الخلفية.

### ج) مكالمات العون العائلي المرئية — Emergency Video Calls (`Agora RTC` + `Render`)
- **اتصال موثوق (Direct-First + Auto-Fallback):** محاولة مباشرة (`11s`) تليها محاولات تلقائية عبر `CloudProxyType.udpProxy` ثم `CloudProxyType.tcpProxy` (`15s`) بدون قطع الاتصال أثناء حالتي `connecting` و`reconnecting`.
- **جودة بث عالية 720p HD وصوت محسّن للحديث:** ترميز `1280×720 @ 20fps` مع تفضيل الحفاظ على الجودة (`DegradationPreference.maintainQuality`) والتوجيه التكيّفي، وتقليل ضوضاء الفيديو السريع (`VideoDenoiserLevel.videoDenoiserLevelFast`)، وملف صوت الحديث (`audioProfileSpeechStandard` / `audioScenarioMeeting`) مع مكبّر الصوت، وعرض فيديو غير ممطوط (`RenderModeType.renderModeFit`) في شاشة فرد العائلة.
- **معاينة كاميرا محلية حية على خلفية داكنة وتبديل الكاميرا:** تعرض شاشة الكفيف (`BlindActiveCallScreen`) بث الكاميرا المحلي مباشرةً فوق خلفية داكنة مريحة (`#06111D`) مع زر **«تبديل الكاميرا»** (`engine.switchCamera()`، الافتراضي الكاميرا الخلفية) وحماية ضد الضغط المتكرر وإعلان صوتي فوري.
- **تصغير المكالمة النشطة + زر عائم للعودة + إنهاء صوتي عالمي:** مغادرة شاشة المكالمة بالرجوع تُبقي جلسة Agora نشطة وتُظهر زراً عائماً نابضاً أعلى الشاشة (**«مكالمة عون جارية • اضغط للعودة»**) يعيد المستخدم مباشرة للمكالمة، مع إمكانية إنهاء المكالمة صوتياً من أي شاشة (`«انهي المكالمة»` / `«أغلق المكالمة»` / `«ألغِ المكالمة»`).
- **إنهاء فوري غير حاجب للواجهة وجلب توكن مرن:** مهلة جلب توكن Render (`18s`) مع حتى محاولتي إعادة، وإغلاق فوري للواجهة عند الضغط على «إنهاء» بينما يتم تحرير Agora وتحديث Firestore بالخلفية بأمان.
- **موافقة الخصوصية ورسالة خطأ عربية هادئة:** شاشة موافقة صريحة قبل فتح كاميرا الكفيف (`BlindCameraConsentScreen`)، ورسالة خطأ عربية واضحة خالية من المصطلحات التقنية مع زر **«إعادة المحاولة»** عالي الوصولية.

### د) الاستماع العالمي للمكالمات الواردة وإشعارات شاشة القفل (`FCM` + Kotlin Native)
- **استماع لحظي عالمي عبر جميع الشاشات (`main.dart` + `FamilyHelpService`):** يعمل المستمع اللحظي لطلبات `help_requests` على مستوى التطبيق بالكامل ما دام فرد العائلة متاحاً، وينفصل تلقائياً عند إيقاف «متاح للمساعدة» أو تسجيل الخروج، مع إزالة التكرار الصارمة بـ `requestId` وإيقاف الرنين وإغلاق النافذة تلقائياً عند الإلغاء أو استجابة فرد آخر.
- **تنبيه مكالمة أصلي فوق شاشة القفل حتى عند الإغلاق التام (`BasiraFirebaseMessagingService.kt`):** معالج Kotlin عالي الأولوية يعترض رسائل **Data-Only FCM** من `POST /send-push` على Render ويوقظ الشاشة فوراً عبر `IncomingCallActivity.kt` و`IncomingCallNotificationHelper.kt` و`IncomingCallActionReceiver.kt` مع زرّين واضحين (**«قبول / رد»** و**«رفض»**).
- مزامنة وحفظ `fcmToken` تلقائياً في `users/{uid}` عبر `SetOptions(merge: true)` عند التشغيل وتسجيل الدخول وتفعيل التوفر و`onTokenRefresh`.
- **عرض حالات المكالمة بوضوح في شريط إشعارات Android:** مكالمة واردة (بأزرار قبول/رفض)، مكالمة جارية، ملغاة، منتهية، وفائتة.

### هـ) مشاركة الموقع الجغرافي الحيّة مع إثبات مباشر (Real-Time Family Location Sharing)
- التقاط حقيقي لإحداثيات GPS (`latitude`, `longitude`, `accuracy`) وانتظار تأكيد الكتابة الفعلية في **Firestore** (`shared_locations` و`families/{familyId}.latestSharedLocation`) قبل إعلان أي نجاح.
- **منع النجاح الوهمي (No Fake Success):** عند رفض الإذن أو إغلاق GPS أو غياب الدائرة العائلية أو فشل الشبكة يُعلن التطبيق خطأً عربياً واضحاً عبر `TtsHapticService` مع `HapticKind.warning`.
- **إثبات حيّ على شاشة فرد العائلة (`FamilyHelperDashboardScreen`):** بطاقة حية (`StreamBuilder`) تعرض اسم المُرسل، اليوم والتاريخ والوقت بالعربية، الإحداثيات والدقة، وزر وصول واضح **«فتح في خرائط جوجل»** (`https://www.google.com/maps/search/?api=1&query=$lat,$lng`)، مع إشعار فوري في شريط الإشعارات عند وصول موقع جديد.

### و) سجل مكالمات العون الكامل والحذف الآمن (`سجل مكالمات العون`)
- عرض جميع السجلات التاريخية (الأحدث أولاً، باستعلامات خالية من الحاجة لفهارس مركبة) دون استبعاد أي حالة:
  - **اسم الشخص** (مع بديل عربي واضح عند غيابه).
  - **اليوم والتاريخ والوقت بالعربية** (مثال: `السبت، 5 ديسمبر 2026 - 04:30 م`).
  - **شارات حالة عربية مميّزة بلون وأيقونة و`Semantics`:** `منتهية` · `ملغية` · `فائتة` · `مرفوضة` · `جارية` / `قيد الانتظار`.
- **حذف آمن وسهل الوصول:** زر حذف فردي (`حذف السجل`) على كل سجل منتهٍ/ملغى/فائت/مرفوض وزر **«مسح السجل بالكامل»** مع حوارات تأكيد عربية، حفظ دائم للحذف في Firestore، وحماية صارمة تمنع حذف أي مكالمة جارية أو قيد الانتظار.

### ز) الوصولية أولاً وحراس الأذونات ودورة الحياة (Accessibility, Permissions & Lifecycle)
- **الموجه الصوتي المركزي (`VoiceCommandRouter`):** تطبيع عربي ذكي (`normalizeArabic`) يدعم الفصحى واللهجات، مع دليل صوتي سياقي (`VoiceGuideSheet`)، أمر إيقاف فوري (`توقف` / `اسكت`)، وأمر إنهاء المكالمة الجارية (`انهي المكالمة` / `أغلق المكالمة` / `ألغِ المكالمة`) من أي شاشة.
- **حارس أذونات شامل على مستوى التطبيق:** إيقاف فوري لأي نموذج أو خدمة (Edge AI، Cloud AI، الميكروفون، مكالمات Agora، الموقع، الإشعارات) عند رفض الإذن بلا أي محاكاة أو بيانات وهمية، مع واجهة عربية واضحة وإجراء مباشر لتفعيل الإذن أو فتح إعدادات التطبيق.
- **حارس دورة الحياة في الخلفية (`ShiraaApp.handleAppLifecycleChange`):** إيقاف فوري للنطق (TTS) والميكروفون (STT) وفحص Edge AI عند انتقال التطبيق للخلفية (`paused`/`hidden`/`detached`) مع استثناء صارم يحمي مكالمات الطوارئ النشطة ورنين المكالمات الواردة دون انقطاع.
- **تغذية راجعة صوتية واهتزازية (`TtsHapticService`):** نطق عربي أوفلاين بسرعة قابلة للتخصيص وبصمات اهتزاز مميّزة (`tap` / `success` / `warning` / `danger`).
- **دعم كامل لـ TalkBack و`Semantics`:** أزرار كبيرة متوافقة مع قانون فيتس، ومناطق حية (`liveRegion`)، وتسميات عربية واضحة.
- **شاشة بداية سريعة وسلسة (`SplashScreen`):** مدة عرض مختصرة (`550ms` + تلاشي `200ms`) متطابقة لونياً مع خلفية الإقلاع الأصلية في Android (`LaunchTheme` و`NormalTheme` عبر `values/` و`values-v31/` بلون `#091929`) لمنع أي وميض عند التشغيل.
- **ثلاث سمات عالية التباين (WCAG AAA):** الوضع الداكن (الافتراضي)، الوضع الفاتح، ووضع التباين العالي لضعاف البصر (`#121212` + `#FFD600` + `#FFFFFF` وحدود `2px`).

---

## 3) المعمارية والمكدس التقني (Architecture & Tech Stack)

| الطبقة | التقنية / الحزمة | الدور |
| --- | --- | --- |
| **الإطار واللغة** | Flutter (`>= 3.22.0`) · Dart (`>= 3.3.0`) | واجهة Android عربية RTL بالكامل، معمارية Feature-First + MVVM |
| **الذكاء المحلي (Edge AI)** | `tflite_flutter` (LiteRT) · YOLO11n | كشف العوائق والأجسام أوفلاين على الجهاز مع حارس إذن الكاميرا والخلفية |
| **الذكاء السحابي (Cloud AI)** | Groq Vision API · Gemini Flash API · `http` · `flutter_image_compress` | وصف المشهد وقراءة النصوص والأدوية والفواتير والإجابة عن الأسئلة |
| **الصوت والوصولية** | `flutter_tts` · `speech_to_text` · `audioplayers` | الأوامر الصوتية العربية، النطق الفوري، والاهتزاز اللمسي |
| **البيانات والمصادقة** | `firebase_core` · `firebase_auth` · `cloud_firestore` | مصادقة مجهولة ومزامنة لحظية لمجموعات `users` و`families` و`help_requests` و`shared_locations` |
| **الإشعارات الفورية وشاشة القفل** | `firebase_messaging` (FCM) · `flutter_local_notifications` · Kotlin Native (`BasiraFirebaseMessagingService.kt`) | إشعارات مكالمات عالية الأولوية فوق شاشة القفل حتى عند الإغلاق التام بأزرار قبول/رفض |
| **البث المرئي والصوتي** | `agora_rtc_engine` (`^6.3.2`) · `wakelock_plus` | بث 720p HD مع Direct-First + Cloud Proxy Fallback، مقلل الضوضاء، معاينة محلية حية، تصغير المكالمة، وتبديل الكاميرا |
| **الموقع والوسائط** | `geolocator` · `camera` · `image_picker` · `url_launcher` · `share_plus` | تحديد الموقع الحقيقي، فتح خرائط Google، الكاميرا والفلاش التلقائي، وروابط الدعوة |
| **الخادم الوسيط (Backend)** | Node.js على **Render** (`/api/token` · `/send-push`) | توليد رموز Agora الديناميكية وإرسال إشعارات Data-Only FCM عبر Firebase Admin SDK |
| **التكامل والبناء (CI/CD)** | GitHub Actions (`.github/workflows/build_apk.yml`) | بناء تلقائي لحزمة Release APK خفيفة (`arm64-v8a`) |

### هيكل المشروع المختصر (`lib/`, `android/` & `test/`)

```text
lib/
├── main.dart                                      # المستمع العالمي للمكالمات، الزر العائم، حارس الخلفية، والتنقل الصوتي
├── config/
│   └── api_keys.example.dart                      # قالب المفاتيح وروابط Render (يُنسخ محلياً إلى api_keys.dart)
├── theme/app_theme.dart                           # السمات الثلاث (داكن / فاتح / تباين عالٍ)
├── services/
│   ├── voice_command_router.dart                  # الموجه الصوتي المركزي، normalizeArabic، وإنهاء المكالمة صوتياً
│   ├── cloud_assistant_service.dart               # Groq Vision + Gemini Fallback
│   ├── stt_service.dart                           # الإدخال الصوتي العربي وإيقافه الآمن بالخلفية
│   └── local_audio_alert_service.dart             # التنبيهات الصوتية المحلية
├── core/
│   ├── app_contracts.dart                         # النماذج المشتركة (HelpRequestModel, SharedLocationModel...)
│   ├── widgets/                                   # عناصر الوصولية، حراس الأذونات، VoiceCommandScope، VoiceGuideSheet
│   └── services/                                  # EdgeVisionService, TtsHapticService, FamilyHelpService, CameraHelper...
└── features/
    ├── splash/presentation/splash_screen.dart     # شاشة بداية سريعة متطابقة مع Android launch background
    ├── home/presentation/home_screen.dart         # الشاشة الرئيسية
    ├── vision/presentation/live_vision_screen.dart # استكشاف المحيط (Offline Edge AI + حارس الأذونات والخلفية)
    ├── cloud_ai/presentation/cloud_ask_screen.dart # المساعد الذكي (FlashMode.auto + Full-Box Gallery + حراس الأذونات)
    ├── settings/presentation/settings_screen.dart # المظهر، سرعة النطق، رسالة العون
    └── family/
        ├── data/
        │   ├── family_formatters.dart             # تنسيق التاريخ العربي، الحالات، حماية المكالمات النشطة
        │   ├── family_remote_repository.dart      # استعلامات Firestore، الحذف، الموقع الحي، وRender /send-push
        │   └── services/
        │       ├── live_help_call_service.dart    # Agora 720p HD، Direct-First + Proxy، Denoiser، switchCamera، والتصغير
        │       ├── fcm_call_notification_service.dart # FCM background handler، fcmToken، وقنوات Android
        │       └── incoming_call_bridge.dart      # جسر شاشة المكالمة الواردة الأصلية (Kotlin)
        └── presentation/
            ├── family_circle_screen.dart          # شاشة الكفيف (نداء عاجل، إرسال الموقع، سجل المكالمات)
            ├── family_helper_dashboard_screen.dart # لوحة فرد العائلة (الموقع الحي + سجل المكالمات + الحذف)
            ├── help_call_history_screen.dart      # شاشة سجل مكالمات العون الكامل والحذف الآمن
            ├── incoming_help_request_sheet.dart   # نافذة الاستلام العالمية مع الإغلاق التلقائي عند الإلغاء/الاستجابة
            ├── blind_active_call_screen.dart      # مكالمة الكفيف (معاينة كاميرا حية على خلفية داكنة + تصغير + تبديل الكاميرا)
            ├── helper_live_video_screen.dart      # شاشة الفيديو المباشر لفرد العائلة (renderModeFit + تصغير)
            └── widgets/                           # HelpCallHistoryCard, SharedLocationCard, FamilyUiComponents

android/app/src/main/kotlin/com/example/arabic_visual_assistant/
├── BasiraFirebaseMessagingService.kt              # استقبال Data-Only FCM أصلي فوق شاشة القفل عند الإغلاق التام
├── IncomingCallNotificationHelper.kt              # إشعار مكالمة عالي الأولوية مع أزرار قبول/رفض وإيقاظ الشاشة
├── IncomingCallActivity.kt                        # شاشة مكالمة واردة أصلية فوق شاشة القفل
└── IncomingCallActionReceiver.kt                  # معالجة فورية لأزرار قبول/رفض المكالمة من الإشعار

test/                                              # 104 اختبارات آلية (وحدات + واجهات + وصولية)
├── global_call_floating_and_hd_test.dart          # المستمع العالمي، تصغير المكالمة والزر العائم، الإنهاء الصوتي، وبث 720p HD
├── background_lifecycle_guard_test.dart           # حارس دورة الحياة في الخلفية واستثناء مكالمات الطوارئ
├── permission_guards_test.dart                    # حراس الأذونات الشاملة (الكاميرا، الميكروفون، Agora، الموقع، الإشعارات)
├── family_polish_and_global_calls_test.dart       # الاستماع العالمي، إزالة التكرار، وتحسينات واجهة العائلة
├── live_help_call_service_test.dart               # Agora fallback، توكن Render، المعاينة المحلية، وتبديل الكاميرا
├── fcm_call_notification_service_test.dart        # fcmToken، إشعارات الخلفية، /send-push، ومنع التكرار
├── camera_ui_splash_test.dart                     # FlashMode.auto، نظافة المعاينة، امتلاء الصورة، وSplash
├── family_history_and_location_test.dart          # سجل المكالمات الكامل، التاريخ العربي، والموقع الحقيقي
├── help_call_history_deletion_test.dart           # الحذف الفردي والجماعي وحماية المكالمات النشطة
├── voice_command_router_test.dart                 # الموجه الصوتي العربي والسمات والدليل السياقي
└── widget_test.dart                               # اختبارات SmartSpeechGate وAutoTorchController والواجهات الأساسية
```

### أبرز الأوامر الصوتية العربية (`VoiceCommandRouter`)
- **عالمية من أي شاشة:** `توقف` / `اسكت` (إيقاف النطق فوراً) · `انهي المكالمة` / `أنهِ المكالمة` / `اغلق المكالمة` / `الغي المكالمة` / `اقفل المكالمة` (إنهاء المكالمة الجارية مفتوحةً أو مصغّرة) · `دليل الأوامر` · `استكشاف المحيط` · `المساعد الذكي` · `العائلة` / `نجدة` · `الإعدادات` · `رجوع` / `الرئيسية` · `وضع ليلي` / `وضع نهاري` / `تباين عالي`.
- **استكشاف المحيط والمساعد الذكي:** `ابدأ` / `أوقف` · `صف المشهد` · `اقرأ النص` · `أعد` / `كرر` · `شغل الفلاش` · `طف الفلاش` · `فلاش تلقائي` · `كتم` / `شغل الصوت`.
- **دائرة العائلة:** `مساعدة عامة` / `استغاثة` · `أرسل موقعي` / `شارك موقعي` · `اتصل بالعائلة`.

---

## 4) الإعداد والتهيئة والبناء (Setup, Configuration & Build)

### المتطلبات الأساسية (Prerequisites)
- **Flutter SDK** `>= 3.22.0` و **Dart SDK** `>= 3.3.0`.
- **Java 17** و **Android SDK** (`minSdk = 24` / Android 7.0+، `compileSdk / targetSdk = 36`).
- مشروع **Firebase** مفعّل فيه:
  - **Authentication** (Anonymous Sign-In).
  - **Cloud Firestore** (المجموعات: `users`، `families`، `help_requests`، `shared_locations`).
  - **Firebase Cloud Messaging (FCM)**.
- حساب **Agora** مع تفعيل **Cloud Proxy** من لوحة تحكم Agora.

### 1. إعداد التطبيق محلياً (Local App Configuration)
1. ضع ملف إعدادات Firebase الخاص بك في:
   `android/app/google-services.json` *(لا ترفعه في المستودعات العامة)*.
2. انسخ قالب المفاتيح [lib/config/api_keys.example.dart](lib/config/api_keys.example.dart) إلى `lib/config/api_keys.dart` وأضف مفاتيحك محلياً (مُستبعَد عبر `.gitignore` ولا يحتوي المستودع أو التوثيق على أي مفاتيح سرية):
   - `geminiApiKey` و `groqApiKey` (للمساعد السحابي).
   - `agoraAppId` و `agoraTokenServerUrl` (رابط `/api/token` على Render).
   - `pushDispatchUrl` (رابط `/send-push` على Render — يمكن أيضاً تجاوزه أثناء البناء عبر `--dart-define=PUSH_DISPATCH_URL=...`).

### 2. متغيرات خادم Render (Node.js Token & Push Server)
اضبط المتغيرات البيئية التالية في لوحة **Render Environment Variables** (دون حفظها داخل الكود):

| المتغير | الوصف |
| --- | --- |
| `AGORA_APP_ID` | معرّف تطبيق Agora لتوليد رموز RTC |
| `AGORA_APP_CERTIFICATE` | شهادة Agora السرية لتوقيع التوكن المؤقت |
| `FIREBASE_SERVICE_ACCOUNT_JSON` | ملف حساب خدمة Firebase Admin SDK بصيغة JSON لتفعيل نقطة `POST /send-push` |

### 3. أوامر التشغيل والفحص والاختبار والبناء

```bash
# 1) استنساخ المستودع وتنزيل الحزم
git clone https://github.com/BuzogTeam/Arabic_Visual_Assistant.git
cd Arabic_Visual_Assistant
flutter pub get

# 2) التحليل الساكن (0 أخطاء / 0 تحذيرات)
flutter analyze

# 3) تشغيل جميع الاختبارات الآلية (104 اختبارات)
flutter test

# 4) التشغيل على هاتف Android متصل
flutter run

# 5) بناء نسخة Release APK (شاملة أو خفيفة لمعمارية arm64-v8a)
flutter build apk --release
flutter build apk --release --split-per-abi --target-platform android-arm64
```

### البناء التلقائي عبر GitHub Actions (CI/CD)
يتولى ملف [`.github/workflows/build_apk.yml`](.github/workflows/build_apk.yml) بناء حزمة `Release APK` خفيفة (`arm64-v8a`) تلقائياً عند الدفع إلى `final-release` أو عبر `workflow_dispatch` (مع استعادة `GOOGLE_SERVICES_JSON` من GitHub Secrets)، ونشرها كـ Artifact باسم `basira-lightweight-apk-arm64`.

---

## 5) الخصوصية والأمان (Privacy & Security)

- **معالجة محلية بالدرجة الأولى:** يعمل كشف العوائق (YOLO11n) والنطق العربي (`flutter_tts`) محلياً دون رفع أي فيديو إلى الإنترنت.
- **موافقة صريحة قبل البث المرئي:** لا تُفتح كاميرا المستخدم الكفيف أبداً في مكالمات العائلة إلا بعد موافقته في شاشة الخصوصية، ويمكنه التبديل بين الكاميرا الخلفية/الأمامية أو إنهاء المكالمة فوراً بضغطة واحدة.
- **أمان المفاتيح والرموز:** لا يحتوي `README.md` على أي مفاتيح API أو شهادات سرية؛ تُدار الأسرار عبر متغيرات البيئة في Render وGitHub Secrets والملف المحلي `api_keys.dart`، بينما تُولّد رموز Agora ديناميكياً ومؤقتاً لكل جلسة.
