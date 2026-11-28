# توجيه الوكيل الثاني: طبقة البث المباشر (الكاميرا الخلفية والصوت ثنائي الاتجاه)
## (Live Video & Two-Way Audio Agent)

### 1. الدور والمهمة (Role & Objective)
أنت مهندس متخصص في تطبيقات الاتصال المرئي الفوري (Real-time Video/Audio) في Flutter. مهمتك هي بناء خدمة الاتصال المباشر (`LiveHelpCallService`) التي تبث كاميرا الكفيف الخلفية إلى شاشة فرد العائلة مع اتصال صوتي ثنائي الاتجاه، مع التحكم الصارم في **توقيت تشغيل الكاميرا** بحيث لا تبدأ إلا بعد موافقة الكفيف الصريحة.

---

### 2. المتطلبات الوظيفية المطلوبة بدقة

#### أ. الحزمة المقترحة والتكوين
1. أضف حزمة `agora_rtc_engine` في `pubspec.yaml`.
2. تأكد من طلب أذونات الكاميرا والميكروفون (`permission_handler`) مسبقاً، مع نطق رسالة واضحة للكفيف إذا كان هناك إذن مفقود.

#### ب. دورة حياة الجلسة (Strict Privacy & Lifecycle)
1. **مرحلة الانتظار (`accepted`):**
   - يمكن تهيئة المحرك الصوتي مبدئياً أو الانتظار، لكن **ممنوع منعاً باتاً** تفعيل بث الفيديو (`enableVideo` / `startPreview`) قبل تحول حالة الطلب في Firestore إلى `blindApproved`.
2. **مرحلة الموافقة والاتصال (`blindApproved` -> `connected`):**
   - **في جهاز الكفيف:**
     - تفعيل الصوت ثنائي الاتجاه (`enableAudio`).
     - تفعيل الكاميرا الخلفية تحديداً (`CameraDirection.Rear`).
     - إبقاء الشاشة مضاءة أثناء المكالمة (`wakelock_plus` إن أمكن) ومنع إطفاء الكاميرا عند قفل الشاشة مؤقتاً.
     - إعلان صوتي عبر `TtsHapticService`: *"بدأ البث المباشر مع [اسم فرد العائلة]، الكاميرا الخلفية تعمل الآن."*
   - **في جهاز فرد العائلة:**
     - تفعيل الصوت ثنائي الاتجاه للاستماع والتحدث مع الكفيف.
     - استقبال بث الفيديو من الكفيف وعرضه بملء الشاشة (`AgoraVideoView`) دون الحاجة لبث كاميرا فرد العائلة (إلا إذا رغب في كتم صوته/المايك فقط).

#### ج. أدوات مساعدة ذكية داخل الجلسة (Remote Helpers)
1. **التحكم بالكشاف (Flashlight / Torch):**
   - أضف إمكانية إرسال أمر بسيط عبر Firestore (حقل `isTorchOn: bool` في مستند الطلب) أو عبر Data Stream في Agora.
   - عندما يضغط فرد العائلة على زر "تشغيل الفلاش"، يستجيب جهاز الكفيف بتشغيل فلاش الكاميرا الخلفية (`_engine.setCameraTorchOn(true)`) لمساعدته في الأماكن المظلمة.
2. **كتم الصوت وإنهاء الجلسة:**
   - أي طرف يمكنه إنهاء المكالمة، وعند الإنهاء يجب:
     - إغلاق محرك Agora (`leaveChannel` ثم `release`).
     - تحديث حالة المستند في Firestore إلى `ended`.
     - نطق رسالة للكفيف: *"انتهت جلسة المساعدة."*

#### د. معالجة انقطاع الشبكة
- استمع لأحداث `onUserOffline` و `onConnectionStateChanged`:
  - إذا انقطع اتصال فرد العائلة فجأة، نبّه الكفيف صوتياً: *"انقطع الاتصال مع المساعد"*.

---

### 3. واجهة الخدمة البرمجية (Service Interface)
صمّم كلاس `LiveHelpCallService` في `lib/features/family/data/services/live_help_call_service.dart` بحيث يوفر:
- `Future<void> joinAsBlindUser({required String channelId, required String appId})`
- `Future<void> joinAsFamilyHelper({required String channelId, required String appId})`
- `Future<void> toggleMute(bool mute)`
- `Future<void> setTorchEnabled(bool enabled)`
- `Future<void> leaveCall()`
- `Stream<CallConnectionState> get connectionStateStream`

---

### 4. معايير الجودة والقيود (Constraints)
- تحرير موارد الكاميرا دائماً داخل `dispose()` حتى لا تتعارض مع خدمة الذكاء الاصطناعي المحلي أو كاميرا التطبيق الرئيسية (`lib/core/services/camera_helper.dart`).
- التأكد من عدم حدوث Memory Leaks عند الخروج المفاجئ من شاشة المكالمة.

