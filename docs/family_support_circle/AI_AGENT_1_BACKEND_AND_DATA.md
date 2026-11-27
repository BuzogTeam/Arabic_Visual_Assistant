# توجيه الوكيل الأول: طبقة البيانات السحابية، الإشعارات، وإدارة التزامن
## (Backend, Firestore, FCM & Availability Agent)

### 1. الدور والمهمة (Role & Objective)
أنت مهندس برمجيات متخصص في Flutter و Firebase. مهمتك هي ترقية خدمة العون العائلي الحالية الموجودة في `lib/core/services/family_help_service.dart` (التي تعمل حالياً محلياً عبر `SharedPreferences`) لتصبح خدمة سحابية متزامنة لحظياً باستخدام **Cloud Firestore** و **Firebase Messaging (FCM)**، مع الحفاظ على التوافق مع عقود التطبيق في `lib/core/app_contracts.dart`.

---

### 2. السياق الحالي في المشروع (Context)
- ملف العقود: `lib/core/app_contracts.dart` (يحتوي على `UserRole` و `HelpRequestStatus`).
- ملف الخدمة الحالي: `lib/core/services/family_help_service.dart`.
- ملف الاعتماديات: `pubspec.yaml`.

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

#### ب. إدارة حساب المستخدم وحالة التوفر
1. عند بدء التطبيق، تأكد من تسجيل الدخول عبر `FirebaseAuth.instance.signInAnonymously()` وحفظ `fcmToken` في `users/{uid}`.
2. أضف دالة `setAvailability(bool isAvailable)` لتحديث حقل `isAvailable` في `users/{uid}` فوراً، بحيث لا تصله أي إشعارات طلب مساعدة إذا كانت القيمة `false` ("غير متاح الآن").

#### ج. الانضمام بالرابط (Invite Link / Code)
1. دالة للكفيف `generateOrGetInviteCode()`: تنشئ رمز دعوة فريد ومرتبط بـ `familyId` في Firestore، وتولّد رابطاً مثل: `basira://family/join?code=XXXX`.
2. دالة لفرد العائلة `joinFamilyByCode(String code)`: تبحث عن العائلة بهذا الرمز، وتضيف `uid` الخاص بفرد العائلة إلى قائمة `members` داخل مستند العائلة.

#### د. إرسال الطلب ومنع التضارب (Atomic Claiming)
1. دالة `sendHelpRequest({String? targetMemberId})`:
   - تنشئ مستنداً في `help_requests` بحالة `pending`.
   - تبدأ مؤقت عد تنازلي محلي (45 ثانية)؛ إذا بقي الطلب `pending` عند انتهاء المؤقت، تُحدّث حالته إلى `timeout` وتُصدر إشعاراً صوتياً للكفيف عبر `TtsHapticService`.
2. دالة `acceptHelpRequest(String requestId)` (لفرد العائلة):
   - **إلزامي:** استخدام **Firestore Transaction** للتحقق من أن `status == 'pending'`.
   - إذا كان `pending`، يتم تغييره ذرياً (Atomically) إلى `accepted` وتعبئة `acceptedByUserId` و `acceptedByName`.
   - إذا سبقه شخص آخر، ترفض الـ Transaction وتخبر المستخدم: *"تم قبول الطلب بالفعل من قِبل [الاسم]"*.
3. دالة `approveCameraSharing(String requestId)` (للكفيف):
   - تحدّث الحالة من `accepted` إلى `blindApproved` (ثم `connected` عند دخول قناة الفيديو).

#### هـ. الإشعارات ذات الصوت المميز (FCM & Local Notifications)
1. أضف الحزم: `firebase_core`, `firebase_auth`, `cloud_firestore`, `firebase_messaging`, `flutter_local_notifications`.
2. أنشئ قناة إشعارات في أندرويد (`AndroidNotificationChannel`) بمعرف `family_help_high_priority`، بأولوية `Importance.max`، ومربوطة بصوت `RawResourceAndroidNotificationSound('family_alert')`.
3. عند استلام إشعار:
   - إذا كان الطلب `pending`: اعرض إشعاراً واضحاً مع زر أو إجراء يفتح شاشة قبول المساعدة.
   - إذا وصل تحديث بأن الطلب `accepted` من شخص آخر: ألغِ الإشعار النشط عبر `flutter_local_notifications.cancel(id)` أو اعرض إشعاراً صامتاً: *"تقدم [الاسم] لمساعدة [اسم الكفيف]"*.

---

### 4. معايير الجودة والقيود (Constraints)
- لا تكتب أكواداً متكررة؛ افصل منطق الشبكة (`FamilyRemoteRepository`) عن حالة الواجهة (`FamilyHelpController` / `ChangeNotifier`).
- التزم بإرجاع الأخطاء بشكل آمن (`try/catch`) دون إسقاط التطبيق.
- تأكد من اجتياز `flutter analyze` دون أخطاء.

