# توجيه الوكيل الأول: طبقة البيانات السحابية، الإشعارات، وإدارة التزامن
## (Backend, Firestore, FCM & Availability Agent)

### 1. الدور والمهمة (Role & Objective)
أنت مهندس برمجيات متخصص في Flutter و Firebase و OneSignal. مهمتك هي ترقية خدمة العون العائلي الحالية الموجودة في `lib/core/services/family_help_service.dart` (التي تعمل حالياً محلياً عبر `SharedPreferences`) لتصبح خدمة سحابية متزامنة لحظياً باستخدام **Cloud Firestore** (على خطة Spark المجانية بدون Cloud Functions) و **OneSignal** لإرسال الإشعارات الفورية، مع الحفاظ على التوافق مع عقود التطبيق في `lib/core/app_contracts.dart`.

---

### 2. السياق الحالي في المشروع (Context)
- ملف العقود: `lib/core/app_contracts.dart` (يحتوي على `UserRole` و `HelpRequestStatus`).
- ملف الخدمة الحالي: `lib/core/services/family_help_service.dart`.
- ملف الاعتماديات: `pubspec.yaml`.
- ملف المفاتيح: `lib/config/api_keys.dart` (يحتوي على `oneSignalAppId` و `oneSignalRestApiKey`).

---

### 3. المتطلبات الوظيفية المطلوبة منك بدقة

#### أ. نماذج البيانات وتحديث العقود
1. حدّث `HelpRequestStatus` في `lib/core/app_contracts.dart` (أو أنشئ نموذجاً موسعاً في `lib/features/family/data/models/`) ليشمل الحالات التالية بالضبط:
   - `pending`: تم إرسال الطلب وينتظر استجابة العائلة.
   - `accepted`: استجاب أول فرد عائلة وضغط "قبول المساعدة" (في انتظار موافقة الكفيف).
   - `blindApproved`: الكفيف وافق على مشاركة الكاميرا.
   - `connected`: الجلسة الصوتية والمرئية جارية الآن.
   - `timeout`: انتهى الوقت (45 ثانية) ولم يستجب أحد.
   - `ended`: انتهت الجلسة.
   - `cancelled`: ألغى الكفيف الطلب قبل البدء.

2. هيكل مستند الطلب في Firestore (`help_requests/{requestId}`):
   ```json
   {
     "requestId": "string",
     "blindUserId": "string",
     "familyId": "string",
     "targetMemberId": "string | null", // null للنداء العام، أو uid لطلب مباشر
     "status": "pending",
     "acceptedByUserId": "string | null",
     "acceptedByName": "string | null",
     "agoraChannelId": "string",
     "createdAt": "timestamp",
     "expiresAt": "timestamp"
   }
   ```

#### ب. إدارة حساب المستخدم، ربط OneSignal، وحالة التوفر
1. عند بدء التطبيق:
   - سجّل الدخول عبر `FirebaseAuth.instance.signInAnonymously()`.
   - هيّئ `OneSignal.initialize(appId)` ثم نفّذ `OneSignal.login(uid)` لربط جهاز المستخدم بمعرّف Firebase (`external_id = uid`).
2. أضف دالة `setAvailability(bool isAvailable)` لتحديث حقل `isAvailable` في `users/{uid}` داخل Firestore، بحيث يتم استبعاد غير المتاحين عند إرسال إشعارات الطلبات.

#### ج. الانضمام بالرابط (Invite Link / Code)
1. دالة للكفيف `generateOrGetInviteCode()`: تنشئ رمز دعوة فريد ومرتبط بـ `familyId` في Firestore، وتولّد رابطاً مثل: `basira://family/join?code=XXXX`.
2. دالة لفرد العائلة `joinFamilyByCode(String code)`: تبحث عن العائلة بهذا الرمز، وتضيف `uid` الخاص بفرد العائلة إلى قائمة `members` داخل مستند العائلة.

#### د. إرسال الطلب ومنع التضارب (Atomic Claiming)
1. دالة `sendHelpRequest({String? targetMemberId})`:
   - تنشئ مستنداً في `help_requests` بحالة `pending`.
   - تجلب قائمة `uid` لأفراد العائلة المتاحين (`isAvailable == true`) من Firestore (أو الفرد المحدد فقط إن وجد `targetMemberId`).
   - ترسل إشعاراً عبر **OneSignal REST API** (`https://api.onesignal.com/notifications`) لهؤلاء المستخدمين (`include_aliases: {"external_id": [...]}`).
   - تبدأ مؤقت عد تنازلي محلي (45 ثانية)؛ إذا بقي الطلب `pending` عند انتهاء المؤقت، تُحدّث حالته إلى `timeout` وتُصدر إشعاراً صوتياً للكفيف عبر `TtsHapticService`.
2. دالة `acceptHelpRequest(String requestId)` (لفرد العائلة):
   - **إلزامي:** استخدام **Firestore Transaction** للتحقق من أن `status == 'pending'`.
   - إذا كان `pending`، يتم تغييره ذرياً (Atomically) إلى `accepted` وتعبئة `acceptedByUserId` و `acceptedByName`.
   - فور نجاح الـ Transaction: أرسل إشعار تحديث عبر OneSignal لبقية الأفراد بنفس `collapse_id = requestId` ليتم استبدال إشعار الطلب برسالة: *"تقدم [الاسم] لمساعدة [اسم الكفيف]"*.
   - إذا سبقه شخص آخر، ترفض الـ Transaction وتخبر المستخدم: *"تم قبول الطلب بالفعل من قِبل [الاسم]"*.
3. دالة `approveCameraSharing(String requestId)` (للكفيف):
   - تحدّث الحالة من `accepted` إلى `blindApproved` (ثم `connected` عند دخول قناة الفيديو).

#### هـ. إعدادات الإشعارات ذات الصوت المميز عبر OneSignal
1. أضف الحزم في `pubspec.yaml`: `firebase_core`, `firebase_auth`, `cloud_firestore`, `onesignal_flutter`, `http` (موجودة مسبقاً).
2. عند إرسال طلب مساعدة عبر OneSignal API:
   - مرّر `android_channel_id` الخاص بقناة `family_help_high_priority` (المربوطة بصوت `family_alert`).
   - مرّر `ios_sound: "family_alert.mp3"` (أو `.wav`).
   - مرّر `collapse_id: requestId` لتمكين تحديث الإشعار تلقائياً لدى بقية الأفراد فور قبول أحدهم.
   - مرّر `data: {"requestId": requestId, "type": "help_request"}` لفتح شاشة القبول مباشرة عند الضغط على الإشعار (`OneSignal.Notifications.addClickListener`).

---

### 4. معايير الجودة والقيود (Constraints)
- لا تكتب أكواداً متكررة؛ افصل منطق الشبكة (`FamilyRemoteRepository`) عن حالة الواجهة (`FamilyHelpController` / `ChangeNotifier`).
- التزم بإرجاع الأخطاء بشكل آمن (`try/catch`) دون إسقاط التطبيق.
- تأكد من اجتياز `flutter analyze` دون أخطاء.

