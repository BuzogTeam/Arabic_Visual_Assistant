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

  /// تسجيل / تحديث بيانات المستخدم في `users/{uid}` دون الكتابة فوق `role`
  /// و `isAvailable` إذا كانا محفوظين مسبقاً في Firestore (إلا عند [forceRole]).
  Future<void> registerUser({
    required String uid,
    String? displayName,
    required UserRole role,
    bool forceRole = false,
  }) async {
    final docRef = _db.collection('users').doc(uid);
    final existing = await docRef.get();

    if (existing.exists && existing.data() != null) {
      final data = existing.data()!;
      final updates = <String, dynamic>{
        'uid': uid,
        'updatedAt': FieldValue.serverTimestamp(),
      };
      if (displayName != null && displayName.trim().isNotEmpty) {
        updates['displayName'] = displayName.trim();
      }
      if (forceRole || data['role'] == null) {
        updates['role'] = role.name;
      }
      if (data['isAvailable'] == null) {
        updates['isAvailable'] = true;
      }
      await docRef.set(updates, SetOptions(merge: true));
      return;
    }

    await docRef.set(<String, dynamic>{
      'uid': uid,
      'displayName': displayName,
      'role': role.name,
      'isAvailable': true,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
  }

  /// جلب حالة التوفر المحفوظة للمستخدم في `users/{uid}` (إن وُجدت).
  Future<bool?> getUserAvailability(String uid) async {
    final snap = await _db.collection('users').doc(uid).get();
    if (!snap.exists) return null;
    return snap.data()?['isAvailable'] as bool?;
  }

  /// تحديث حقل `isAvailable` في `users/{uid}`.
  Future<void> setAvailability(String uid, bool isAvailable) async {
    await _db.collection('users').doc(uid).set(<String, dynamic>{
      'uid': uid,
      'isAvailable': isAvailable,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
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
      final doc = existing.docs.first;
      final savedCode = doc.data()['inviteCode'] as String?;
      if (savedCode != null && savedCode.trim().isNotEmpty) {
        await _setActiveFamilyIfUnset(uid, doc.id, role: UserRole.blind.name);
        return savedCode.trim();
      }
      final newCode = _generateCode();
      await doc.reference.update(<String, dynamic>{'inviteCode': newCode});
      await _setActiveFamilyIfUnset(uid, doc.id, role: UserRole.blind.name);
      return newCode;
    }
    final code = _generateCode();
    final created = await ref.add(<String, dynamic>{
      'blindUserId': uid,
      'inviteCode': code,
      'members': <String>[uid],
      'createdAt': FieldValue.serverTimestamp(),
    });
    await _setActiveFamilyIfUnset(uid, created.id, role: UserRole.blind.name);
    return code;
  }

  Future<void> _setActiveFamilyIfUnset(
    String uid,
    String familyId, {
    required String role,
  }) async {
    final userRef = _db.collection('users').doc(uid);
    final userSnap = await userRef.get();
    final currentActive = userSnap.data()?['activeFamilyId'] as String?;
    if (currentActive == null || currentActive.trim().isEmpty) {
      await userRef.set(<String, dynamic>{
        'uid': uid,
        'activeFamilyId': familyId,
        if (userSnap.data()?['role'] == null) 'role': role,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }
  }

  /// انضمام فرد العائلة بالرمز — يُضيف `uid` إلى `members` ويحفظ `activeFamilyId`
  /// و `role: 'family_helper'` في وثيقة المستخدم `users/{uid}`.
  Future<bool> joinFamilyByCode(String code, String uid) async {
    final snap = await _db
        .collection('families')
        .where('inviteCode', isEqualTo: code.trim().toUpperCase())
        .limit(1)
        .get();
    if (snap.docs.isEmpty) return false;
    final familyDoc = snap.docs.first;
    await familyDoc.reference.update(<String, dynamic>{
      'members': FieldValue.arrayUnion(<String>[uid]),
    });
    await _db.collection('users').doc(uid).set(<String, dynamic>{
      'uid': uid,
      'activeFamilyId': familyDoc.id,
      'role': 'family_helper',
      'isAvailable': true,
      'updatedAt': FieldValue.serverTimestamp(),
    }, SetOptions(merge: true));
    return true;
  }

  /// جلب معرّف العائلة (`families/{familyId}`) للمستخدم:
  /// 1) يقرأ `activeFamilyId` المحفوظ في `users/{uid}` أولاً (لضمان رؤية المرافق لعائلة الكفيف).
  /// 2) يبحث عن العائلة التي ينتمي إليها كعضو في `members` (مع تفضيل عائلة غير مملوكة له).
  /// 3) أخيراً يبحث عن العائلة التي يكون فيها `blindUserId == uid`.
  Future<String?> getUserFamilyId(String uid) async {
    // 1) activeFamilyId المحفوظ في وثيقة المستخدم
    final userSnap = await _db.collection('users').doc(uid).get();
    final activeFamilyId = userSnap.data()?['activeFamilyId'] as String?;
    if (activeFamilyId != null && activeFamilyId.trim().isNotEmpty) {
      return activeFamilyId.trim();
    }

    // 2) هل هو عضو مضاف في عائلة؟ (نفضّل العائلة التي انضم إليها كمرافق)
    final memberSnap = await _db
        .collection('families')
        .where('members', arrayContains: uid)
        .limit(5)
        .get();
    if (memberSnap.docs.isNotEmpty) {
      for (final doc in memberSnap.docs) {
        if (doc.data()['blindUserId'] != uid) {
          return doc.id;
        }
      }
      return memberSnap.docs.first.id;
    }

    // 3) هل هو الكفيف (مالك العائلة)؟
    final ownerSnap = await _db
        .collection('families')
        .where('blindUserId', isEqualTo: uid)
        .limit(1)
        .get();
    if (ownerSnap.docs.isNotEmpty) return ownerSnap.docs.first.id;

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

      // التحقق من عدم انتهاء مهلة الطلب قبل القبول
      final expiresAt = _parseTimestamp(data['expiresAt']);
      if (DateTime.now().isAfter(expiresAt)) {
        tx.update(docRef, <String, dynamic>{
          'status': HelpRequestStatus.timeout.name,
        });
        return null;
      }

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

      final response = await http
          .post(
            Uri.parse('https://api.onesignal.com/notifications'),
            headers: <String, String>{
              'Content-Type': 'application/json; charset=utf-8',
              'Authorization': 'Key ${ApiKeys.oneSignalRestApiKey}',
            },
            body: jsonEncode(body),
          )
          .timeout(const Duration(seconds: 10));

      if (response.statusCode < 200 || response.statusCode >= 300) {
        debugPrint(
          'OneSignal sendPush error (${response.statusCode}): ${response.body}',
        );
      } else {
        debugPrint('OneSignal push sent (${response.statusCode})');
      }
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
