import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../config/api_keys.dart';
import '../../../core/app_contracts.dart';

/// طبقة البيانات السحابية (Firestore + OneSignal REST API).
///
/// تفصل منطق الشبكة عن حالة الواجهة ([FamilyHelpService] / [ChangeNotifier]).
/// جميع استدعاءات OneSignal مغلّفة بـ try/catch وتُتخطى بأمان إذا كان
/// [ApiKeys.oneSignalAppId] فارغاً.
class FamilyRemoteRepository {
  FamilyRemoteRepository._();
  static final FamilyRemoteRepository instance = FamilyRemoteRepository._();

  final FirebaseFirestore _db = FirebaseFirestore.instance;

  // -------------------------------------------------------------------------
  // تسجيل المستخدم وحالة التوفر
  // -------------------------------------------------------------------------

  /// تسجيل / تحديث بيانات المستخدم في `users/{uid}`.
  Future<void> registerUser({
    required String uid,
    String? displayName,
    required UserRole role,
  }) async {
    await _db.collection('users').doc(uid).set(<String, dynamic>{
      'uid': uid,
      'displayName': displayName,
      'role': role.name,
      'isAvailable': true,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// تحديث حقل `isAvailable` في `users/{uid}`.
  Future<void> setAvailability(String uid, bool isAvailable) async {
    await _db.collection('users').doc(uid).update(<String, dynamic>{
      'isAvailable': isAvailable,
      'updatedAt': FieldValue.serverTimestamp(),
    });
  }

  // -------------------------------------------------------------------------
  // رمز / رابط الدعوة العائلي
  // -------------------------------------------------------------------------

  /// إنشاء أو جلب رمز الدعوة للكفيف. ينشئ مستند `families` إن لم يوجد.
  Future<String> generateOrGetInviteCode(String uid) async {
    final ref = _db.collection('families');
    final existing =
        await ref.where('blindUserId', isEqualTo: uid).limit(1).get();
    if (existing.docs.isNotEmpty) {
      return existing.docs.first.data()['inviteCode'] as String;
    }
    final code = _generateCode();
    await ref.add(<String, dynamic>{
      'blindUserId': uid,
      'inviteCode': code,
      'members': <String>[uid],
      'createdAt': FieldValue.serverTimestamp(),
    });
    return code;
  }

  /// انضمام فرد العائلة بالرمز — يُضيف `uid` إلى `members`.
  Future<bool> joinFamilyByCode(String code, String uid) async {
    final snap = await _db
        .collection('families')
        .where('inviteCode', isEqualTo: code.trim().toUpperCase())
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return false;
    await snap.docs.first.reference.update(<String, dynamic>{
      'members': FieldValue.arrayUnion(<String>[uid]),
    });
    return true;
  }

  /// جلب معرّف العائلة (`families/{familyId}`) للمستخدم.
  Future<String?> getUserFamilyId(String uid) async {
    // هل هو الكفيف (مالك العائلة)؟
    var snap = await _db
        .collection('families')
        .where('blindUserId', isEqualTo: uid)
        .limit(1)
        .get();
    if (snap.docs.isNotEmpty) return snap.docs.first.id;

    // هل هو عضو؟
    snap = await _db
        .collection('families')
        .where('members', arrayContains: uid)
        .limit(1)
        .get();
    if (snap.docs.isNotEmpty) return snap.docs.first.id;

    return null;
  }

  String _generateCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    return List.generate(6, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  // -------------------------------------------------------------------------
  // إدارة طلبات المساعدة (help_requests)
  // -------------------------------------------------------------------------

  /// إنشاء طلب مساعدة جديد بحالة `pending` في Firestore.
  Future<HelpRequestModel> createHelpRequest({
    required String blindUserId,
    required String familyId,
    String? targetMemberId,
  }) async {
    final docRef = _db.collection('help_requests').doc();
    final now = DateTime.now();
    final model = HelpRequestModel(
      requestId: docRef.id,
      blindUserId: blindUserId,
      familyId: familyId,
      targetMemberId: targetMemberId,
      status: HelpRequestStatus.pending,
      agoraChannelId: 'ch_${docRef.id.substring(0, 8)}',
      isFaceBlurEnabled: true,
      createdAt: now,
      expiresAt: now.add(const Duration(seconds: 45)),
    );
    await docRef.set(_toFirestore(model));
    return model;
  }

  /// قبول طلب المساعدة ذرياً عبر Firestore Transaction.
  ///
  /// يُرجع النموذج المحدّث إن نجحت العملية، أو `null` إن سبقه شخص آخر
  /// أو لم يكن الطلب بحالة `pending`.
  Future<HelpRequestModel?> acceptHelpRequest({
    required String requestId,
    required String acceptorUid,
    required String acceptorName,
  }) async {
    final docRef = _db.collection('help_requests').doc(requestId);

    return _db.runTransaction<HelpRequestModel?>((tx) async {
      final snap = await tx.get(docRef);
      if (!snap.exists) return null;

      final data = snap.data()!;
      if (data['status'] != HelpRequestStatus.pending.name) return null;

      final updates = <String, dynamic>{
        'status': HelpRequestStatus.accepted.name,
        'acceptedByUserId': acceptorUid,
        'acceptedByName': acceptorName,
      };
      tx.update(docRef, updates);

      return _fromFirestore(snap.id, <String, dynamic>{...data, ...updates});
    });
  }

  /// موافقة الكفيف على مشاركة الكاميرا (`accepted` → `blindApproved`).
  Future<void> approveCameraSharing(String requestId) async {
    await _db.collection('help_requests').doc(requestId).update(
      <String, dynamic>{'status': HelpRequestStatus.blindApproved.name},
    );
  }

  /// تحديث حالة الطلب إلى [status].
  Future<void> updateRequestStatus(
    String requestId,
    HelpRequestStatus status,
  ) async {
    await _db.collection('help_requests').doc(requestId).update(
      <String, dynamic>{'status': status.name},
    );
  }

  /// تحديث حالة الكشاف (`isTorchOn`) في مستند الطلب.
  Future<void> setTorchEnabled(String requestId, bool enabled) async {
    await _db.collection('help_requests').doc(requestId).update(
      <String, dynamic>{'isTorchOn': enabled},
    );
  }

  /// الاستماع لتغييرات طلب المساعدة لحظياً عبر Firestore snapshots.
  Stream<HelpRequestModel?> streamHelpRequest(String requestId) {
    return _db
        .collection('help_requests')
        .doc(requestId)
        .snapshots()
        .map((snap) {
      if (!snap.exists || snap.data() == null) return null;
      return _fromFirestore(snap.id, snap.data()!);
    });
  }

  // -------------------------------------------------------------------------
  // جلب أفراد العائلة المتاحين
  // -------------------------------------------------------------------------

  /// أُرجع قائمة `uid` للأفراد المتاحين (مع استبعاد [excludeUid] — عادةً الكفيف).
  Future<List<String>> getAvailableFamilyMemberUids(
    String familyId, {
    String? excludeUid,
    String? targetMemberId,
  }) async {
    // طلب مباشر لفرد محدد
    if (targetMemberId != null) return <String>[targetMemberId];

    final familySnap = await _db.collection('families').doc(familyId).get();
    if (!familySnap.exists) return <String>[];

    final allMembers =
        List<String>.from(familySnap.data()?['members'] ?? <String>[]);
    if (excludeUid != null) allMembers.remove(excludeUid);
    if (allMembers.isEmpty) return <String>[];

    // Firestore whereIn يقبل حتى 30 عنصراً — كافٍ لدائرة عائلية.
    final usersSnap = await _db
        .collection('users')
        .where(FieldPath.documentId, whereIn: allMembers)
        .where('isAvailable', isEqualTo: true)
        .get();

    return usersSnap.docs.map((d) => d.id).toList();
  }

  // -------------------------------------------------------------------------
  // إرسال إشعارات OneSignal REST API
  // -------------------------------------------------------------------------

  /// يُرسل إشعاراً فورياً عبر OneSignal REST API.
  ///
  /// **يُتخطى بأمان** إذا كان [ApiKeys.oneSignalAppId] أو
  /// [ApiKeys.oneSignalRestApiKey] فارغاً.
  Future<void> sendPushNotification({
    required List<String> targetExternalIds,
    required String title,
    required String message,
    required String collapseId,
    required String requestId,
    String notificationType = 'help_request',
  }) async {
    if (ApiKeys.oneSignalAppId.isEmpty ||
        ApiKeys.oneSignalRestApiKey.isEmpty) {
      debugPrint('OneSignal: مفاتيح فارغة — تُتخطى الإشعارات.');
      return;
    }
    if (targetExternalIds.isEmpty) return;

    try {
      final body = <String, dynamic>{
        'app_id': ApiKeys.oneSignalAppId,
        'include_aliases': <String, dynamic>{
          'external_id': targetExternalIds,
        },
        'target_channel': 'push',
        'headings': <String, String>{'ar': title, 'en': title},
        'contents': <String, String>{'ar': message, 'en': message},
        'collapse_id': collapseId,
        'data': <String, String>{
          'requestId': requestId,
          'type': notificationType,
        },
        if (ApiKeys.oneSignalAndroidChannelId.isNotEmpty)
          'android_channel_id': ApiKeys.oneSignalAndroidChannelId,
        'ios_sound': 'family_alert.wav',
      };

      final response = await http.post(
        Uri.parse('https://api.onesignal.com/notifications'),
        headers: <String, String>{
          'Content-Type': 'application/json; charset=utf-8',
          'Authorization': 'Basic ${ApiKeys.oneSignalRestApiKey}',
        },
        body: jsonEncode(body),
      );
      debugPrint('OneSignal response: ${response.statusCode}');
    } catch (e) {
      debugPrint('OneSignal sendPush failed: $e');
    }
  }

  // -------------------------------------------------------------------------
  // Firestore ↔ Model conversion (private)
  // -------------------------------------------------------------------------

  Map<String, dynamic> _toFirestore(HelpRequestModel m) => <String, dynamic>{
        'requestId': m.requestId,
        'blindUserId': m.blindUserId,
        'familyId': m.familyId,
        'targetMemberId': m.targetMemberId,
        'status': m.status.name,
        'acceptedByUserId': m.acceptedByUserId,
        'acceptedByName': m.acceptedByName,
        'agoraChannelId': m.agoraChannelId,
        'isFaceBlurEnabled': m.isFaceBlurEnabled,
        'createdAt': Timestamp.fromDate(m.createdAt),
        'expiresAt': Timestamp.fromDate(m.expiresAt),
      };

  HelpRequestModel _fromFirestore(String id, Map<String, dynamic> data) {
    return HelpRequestModel(
      requestId: id,
      blindUserId: data['blindUserId'] as String? ?? '',
      familyId: data['familyId'] as String? ?? '',
      targetMemberId: data['targetMemberId'] as String?,
      status: HelpRequestStatus.values.firstWhere(
        (e) => e.name == data['status'],
        orElse: () => HelpRequestStatus.pending,
      ),
      acceptedByUserId: data['acceptedByUserId'] as String?,
      acceptedByName: data['acceptedByName'] as String?,
      agoraChannelId: data['agoraChannelId'] as String? ?? '',
      isFaceBlurEnabled: data['isFaceBlurEnabled'] as bool? ?? true,
      createdAt: _parseTimestamp(data['createdAt']),
      expiresAt: _parseTimestamp(data['expiresAt']),
    );
  }

  DateTime _parseTimestamp(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    return DateTime.now();
  }
}
