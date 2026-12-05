import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../config/api_keys.dart';
import '../../../core/app_contracts.dart';
import 'family_formatters.dart';
import 'services/fcm_call_notification_service.dart';

/// نتيجة محاولة الانضمام إلى دائرة عائلية عبر رمز الدعوة.
enum JoinFamilyOutcome {
  success,
  duplicate,
  invalidCode,
  expired,
  permissionDenied,
  networkError,
}

/// عضو متزامن لحظياً من مستند العائلة في Firestore.
class CloudFamilyMember {
  const CloudFamilyMember({
    required this.uid,
    required this.displayName,
    this.phone = '',
    this.role = 'family_helper',
    this.status = 'active',
    this.isAvailable = true,
  });

  final String uid;
  final String displayName;
  final String phone;
  final String role;
  final String status;
  final bool isAvailable;
}

/// النتيجة التفصيلية للانضمام عبر رمز الدعوة.
class JoinFamilyResult {
  const JoinFamilyResult({
    required this.outcome,
    this.familyId,
    this.memberName,
    this.members = const <CloudFamilyMember>[],
    this.errorMessage,
  });

  final JoinFamilyOutcome outcome;
  final String? familyId;
  final String? memberName;
  final List<CloudFamilyMember> members;
  final String? errorMessage;

  bool get isSuccess => outcome == JoinFamilyOutcome.success;
}

/// استثناء يُرمى عند محاولة حذف مكالمة عون جارية أو قيد الانتظار/الرنين.
class ActiveCallDeletionException implements Exception {
  const ActiveCallDeletionException([
    this.message = 'لا يمكن حذف مكالمة جارية أو قيد الانتظار.',
  ]);
  final String message;

  @override
  String toString() => 'ActiveCallDeletionException: $message';
}

/// نتيجة مسح سجلات مكالمات العون من Firestore.
class ClearHistoryResult {
  const ClearHistoryResult({
    required this.deletedCount,
    this.skippedActiveCount = 0,
  });

  final int deletedCount;
  final int skippedActiveCount;
}

/// طبقة البيانات السحابية (Firestore + إشعارات FCM عبر الخادم).
///
/// تفصل منطق الشبكة عن حالة الواجهة ([FamilyHelpService] / [ChangeNotifier]).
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
        'status': 'active',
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
      'status': 'active',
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

  /// حفظ وتحديث رمز إشعارات Firebase Cloud Messaging (`fcmToken`) في `users/{uid}`
  /// باستخدام `SetOptions(merge: true)` للحفاظ على جميع الحقول الحالية للمستخدم.
  Future<void> saveFcmToken({
    required String uid,
    required String fcmToken,
  }) async {
    final cleanUid = uid.trim();
    final cleanToken = fcmToken.trim();
    if (cleanUid.isEmpty || cleanToken.isEmpty) return;

    await _db.collection('users').doc(cleanUid).set(
      <String, dynamic>{
        'fcmToken': cleanToken,
        'updatedAt': FieldValue.serverTimestamp(),
      },
      SetOptions(merge: true),
    );
  }

  /// تحديث اسم العضو داخل `memberProfiles.{uid}` في مستند العائلة ليظهر فوراً للطرف الآخر.
  Future<void> updateMemberProfileInFamily({
    required String familyId,
    required String uid,
    required String displayName,
    bool? isAvailable,
  }) async {
    final clean = displayName.trim();
    if (familyId.isEmpty || uid.isEmpty || clean.isEmpty) return;
    try {
      await _db.collection('families').doc(familyId).update(<String, dynamic>{
        'memberProfiles.$uid.name': clean,
        'memberProfiles.$uid.uid': uid,
        'memberProfiles.$uid.status': 'active',
        if (isAvailable != null)
          'memberProfiles.$uid.isAvailable': isAvailable,
      });
    } catch (e) {
      debugPrint('updateMemberProfileInFamily skipped: $e');
    }
  }

  // -------------------------------------------------------------------------
  // رمز / رابط الدعوة العائلي
  // -------------------------------------------------------------------------

  /// يجلب رمز الدعوة السحابي الموجود مسبقاً للمستخدم إن وُجد دون إنشاء مستند جديد.
  Future<String?> getExistingInviteCode(String uid, {String? familyId}) async {
    try {
      if (familyId != null && familyId.trim().isNotEmpty) {
        final doc = await _db.collection('families').doc(familyId.trim()).get();
        final saved = doc.data()?['inviteCode'] as String?;
        if (saved != null && saved.trim().isNotEmpty) {
          return saved.trim().toUpperCase();
        }
      }
      final existing = await _db
          .collection('families')
          .where('blindUserId', isEqualTo: uid)
          .limit(1)
          .get();
      if (existing.docs.isNotEmpty) {
        final saved = existing.docs.first.data()['inviteCode'] as String?;
        if (saved != null && saved.trim().isNotEmpty) {
          return saved.trim().toUpperCase();
        }
      }
    } catch (e) {
      debugPrint('getExistingInviteCode failed: $e');
    }
    return null;
  }

  /// إنشاء أو جلب رمز الدعوة للكفيف. ينشئ مستند `families` إن لم يوجد،
  /// مع الحفاظ على [preferredCode] (إن كان صالحاً) حتى يطابق الرمز المعروض للمستخدم.
  Future<({String code, String familyId})> generateOrGetInviteCode(
    String uid, {
    String? preferredCode,
    String? ownerDisplayName,
  }) async {
    final ref = _db.collection('families');
    final ownerName = (ownerDisplayName?.trim().isNotEmpty ?? false)
        ? ownerDisplayName!.trim()
        : 'صاحب الدائرة';
    final existing =
        await ref.where('blindUserId', isEqualTo: uid).limit(1).get();
    if (existing.docs.isNotEmpty) {
      final doc = existing.docs.first;
      final savedCode = (doc.data()['inviteCode'] as String?)?.trim();
      final effectiveCode = (savedCode != null && savedCode.isNotEmpty)
          ? savedCode.toUpperCase()
          : _pickOrGenerateCode(preferredCode);
      final updates = <String, dynamic>{
        if (savedCode == null || savedCode.isEmpty)
          'inviteCode': effectiveCode,
        'status': 'active',
        'memberProfiles.$uid': <String, dynamic>{
          'uid': uid,
          'name': ownerName,
          'role': UserRole.blind.name,
          'status': 'active',
          'isAvailable': true,
        },
      };
      try {
        await doc.reference.update(updates);
      } catch (e) {
        debugPrint('generateOrGetInviteCode profile sync skipped: $e');
      }
      await _setActiveFamilyIfUnset(uid, doc.id, role: UserRole.blind.name);
      return (code: effectiveCode, familyId: doc.id);
    }

    final code = _pickOrGenerateCode(preferredCode);
    final created = await ref.add(<String, dynamic>{
      'blindUserId': uid,
      'ownerName': ownerName,
      'inviteCode': code,
      'status': 'active',
      'members': <String>[uid],
      'memberProfiles': <String, dynamic>{
        uid: <String, dynamic>{
          'uid': uid,
          'name': ownerName,
          'role': UserRole.blind.name,
          'status': 'active',
          'isAvailable': true,
        },
      },
      'createdAt': FieldValue.serverTimestamp(),
    });
    await _setActiveFamilyIfUnset(uid, created.id, role: UserRole.blind.name);
    return (code: code, familyId: created.id);
  }

  String _pickOrGenerateCode(String? preferred) {
    final clean = preferred?.trim().toUpperCase() ?? '';
    if (clean.length >= 4 && RegExp(r'^[A-Z0-9]+$').hasMatch(clean)) {
      return clean;
    }
    return _generateCode();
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
        'status': 'active',
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    }
  }

  /// انضمام فرد العائلة بالرمز — يتحقق من الصلاحية والتكرار والانتهاء، ويحدّث
  /// `families/{familyId}` و `users/{uid}` فوراً ويعيد الأعضاء المحدّثين.
  Future<JoinFamilyResult> joinFamilyByCode(
    String normalizedCode,
    String uid, {
    String? displayName,
  }) async {
    try {
      final snap = await _db
          .collection('families')
          .where('inviteCode', isEqualTo: normalizedCode)
          .limit(1)
          .get();

      if (snap.docs.isEmpty) {
        return const JoinFamilyResult(
          outcome: JoinFamilyOutcome.invalidCode,
          errorMessage:
              'رمز الدعوة غير صحيح أو غير موجود. تأكد من كتابته بشكل صحيح وحاول مرة أخرى.',
        );
      }

      final familyDoc = snap.docs.first;
      final data = familyDoc.data();

      // التحقق من انتهاء صلاحية الرمز (إن كان الحقل موجوداً في المستند)
      if (data['expiresAt'] != null) {
        final expiresAt = _parseTimestamp(data['expiresAt']);
        if (DateTime.now().isAfter(expiresAt)) {
          return const JoinFamilyResult(
            outcome: JoinFamilyOutcome.expired,
            errorMessage:
                'انتهت صلاحية رمز الدعوة. اطلب رمز دعوة جديداً من فرد العائلة.',
          );
        }
      }

      final existingMembers =
          List<String>.from(data['members'] ?? const <String>[]);
      final blindOwnerId = data['blindUserId'] as String? ?? '';

      if (blindOwnerId == uid) {
        final members = await getFamilyMembers(familyDoc.id, excludeUid: uid);
        return JoinFamilyResult(
          outcome: JoinFamilyOutcome.duplicate,
          familyId: familyDoc.id,
          members: members,
          errorMessage:
              'هذا رمز الدعوة الخاص بك بالفعل. شاركه مع أحد أفراد عائلتك للانضمام.',
        );
      }

      final cleanName = (displayName?.trim().isNotEmpty ?? false)
          ? displayName!.trim()
          : 'فرد العائلة';

      if (existingMembers.contains(uid)) {
        await _db.collection('users').doc(uid).set(<String, dynamic>{
          'uid': uid,
          'activeFamilyId': familyDoc.id,
          'role': 'family_helper',
          'status': 'active',
          'isAvailable': true,
          'updatedAt': FieldValue.serverTimestamp(),
        }, SetOptions(merge: true));
        final members = await getFamilyMembers(familyDoc.id, excludeUid: uid);
        return JoinFamilyResult(
          outcome: JoinFamilyOutcome.duplicate,
          familyId: familyDoc.id,
          members: members,
          errorMessage: 'أنت منضم بالفعل إلى هذه الدائرة العائلية.',
        );
      }

      await familyDoc.reference.update(<String, dynamic>{
        'members': FieldValue.arrayUnion(<String>[uid]),
        'status': 'active',
        'memberProfiles.$uid': <String, dynamic>{
          'uid': uid,
          'name': cleanName,
          'role': 'family_helper',
          'status': 'active',
          'isAvailable': true,
          'joinedAt': FieldValue.serverTimestamp(),
        },
      });

      await _db.collection('users').doc(uid).set(<String, dynamic>{
        'uid': uid,
        'displayName': cleanName,
        'activeFamilyId': familyDoc.id,
        'role': 'family_helper',
        'status': 'active',
        'isAvailable': true,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      final updatedMembers =
          await getFamilyMembers(familyDoc.id, excludeUid: uid);
      final ownerName = _extractOwnerName(data, updatedMembers);

      return JoinFamilyResult(
        outcome: JoinFamilyOutcome.success,
        familyId: familyDoc.id,
        memberName: ownerName,
        members: updatedMembers,
      );
    } on FirebaseException catch (e) {
      debugPrint('joinFamilyByCode FirebaseException(${e.code}): ${e.message}');
      if (e.code == 'permission-denied') {
        return const JoinFamilyResult(
          outcome: JoinFamilyOutcome.permissionDenied,
          errorMessage:
              'تعذر الانضمام بسبب صلاحيات قاعدة البيانات. يرجى تحديث قواعد Firestore.',
        );
      }
      return const JoinFamilyResult(
        outcome: JoinFamilyOutcome.networkError,
        errorMessage:
            'تعذر الاتصال بقاعدة البيانات للتحقق من الرمز. تحقق من الاتصال بالإنترنت.',
      );
    } catch (e) {
      debugPrint('joinFamilyByCode failed: $e');
      return const JoinFamilyResult(
        outcome: JoinFamilyOutcome.networkError,
        errorMessage: 'حدث خطأ أثناء التحقق من رمز الدعوة. حاول مرة أخرى.',
      );
    }
  }

  String _extractOwnerName(
    Map<String, dynamic> familyData,
    List<CloudFamilyMember> members,
  ) {
    final ownerId = familyData['blindUserId'] as String?;
    if (ownerId != null) {
      for (final m in members) {
        if (m.uid == ownerId && m.displayName.trim().isNotEmpty) {
          return m.displayName.trim();
        }
      }
    }
    final direct = (familyData['ownerName'] as String?)?.trim();
    if (direct != null && direct.isNotEmpty) return direct;
    if (members.isNotEmpty) return members.first.displayName;
    return 'أحد أفراد العائلة';
  }

  /// استماع لحظي لأعضاء الدائرة العائلية (`families/{familyId}`) مع دمج `memberProfiles` و `users`.
  Stream<List<CloudFamilyMember>> streamFamilyMembers(
    String familyId, {
    String? excludeUid,
  }) {
    return _db
        .collection('families')
        .doc(familyId)
        .snapshots()
        .asyncMap((snap) => _parseMembersFromFamilyDoc(snap, excludeUid));
  }

  /// جلب فوري لأعضاء الدائرة العائلية من Firestore.
  Future<List<CloudFamilyMember>> getFamilyMembers(
    String familyId, {
    String? excludeUid,
  }) async {
    try {
      final snap = await _db.collection('families').doc(familyId).get();
      return _parseMembersFromFamilyDoc(snap, excludeUid);
    } catch (e) {
      debugPrint('getFamilyMembers failed: $e');
      return const <CloudFamilyMember>[];
    }
  }

  Future<List<CloudFamilyMember>> _parseMembersFromFamilyDoc(
    DocumentSnapshot<Map<String, dynamic>> snap,
    String? excludeUid,
  ) async {
    if (!snap.exists || snap.data() == null) return const <CloudFamilyMember>[];
    final data = snap.data()!;
    final rawMembers = List<String>.from(data['members'] ?? const <String>[]);
    final blindOwnerId = data['blindUserId'] as String? ?? '';
    if (blindOwnerId.isNotEmpty && !rawMembers.contains(blindOwnerId)) {
      rawMembers.insert(0, blindOwnerId);
    }

    final memberIds = rawMembers
        .where((id) => id.trim().isNotEmpty && id != excludeUid)
        .toSet()
        .toList();
    if (memberIds.isEmpty) return const <CloudFamilyMember>[];

    final profilesRaw = data['memberProfiles'];
    final profilesMap =
        profilesRaw is Map ? Map<String, dynamic>.from(profilesRaw) : const {};

    // نحاول إثراء البيانات من مجموعة users (مغلّف بـ try/catch حتى لا يختفي العضو لو فشل الاستعلام).
    final Map<String, Map<String, dynamic>> userDocs =
        <String, Map<String, dynamic>>{};
    try {
      // تقسيم الاستعلام إذا تجاوز 30 عنصراً (حد Firestore whereIn)
      for (var i = 0; i < memberIds.length; i += 30) {
        final chunk = memberIds.sublist(
          i,
          i + 30 > memberIds.length ? memberIds.length : i + 30,
        );
        final usersSnap = await _db
            .collection('users')
            .where(FieldPath.documentId, whereIn: chunk)
            .get();
        for (final doc in usersSnap.docs) {
          userDocs[doc.id] = doc.data();
        }
      }
    } catch (e) {
      debugPrint('streamFamilyMembers users enrichment skipped: $e');
    }

    final List<CloudFamilyMember> result = <CloudFamilyMember>[];
    for (final uid in memberIds) {
      final profileRaw = profilesMap[uid];
      final profile = profileRaw is Map
          ? Map<String, dynamic>.from(profileRaw)
          : const <String, dynamic>{};
      final user = userDocs[uid] ?? const <String, dynamic>{};

      final status = (profile['status'] as String?) ??
          (user['status'] as String?) ??
          'active';
      // لا نخفي الحالات 'active' أو 'pending'؛ نتجاهل المحذوف فقط.
      if (status == 'removed' || status == 'declined') continue;

      final role = (user['role'] as String?) ??
          (profile['role'] as String?) ??
          (uid == blindOwnerId ? UserRole.blind.name : 'family_helper');

      final rawName = (user['displayName'] as String?)?.trim();
      final profileName = (profile['name'] as String?)?.trim();
      final name = (rawName != null && rawName.isNotEmpty)
          ? rawName
          : (profileName != null && profileName.isNotEmpty)
              ? profileName
              : (uid == blindOwnerId ? 'صاحب الدائرة' : 'فرد العائلة');

      final isAvailable =
          (user['isAvailable'] as bool?) ??
          (profile['isAvailable'] as bool?) ??
          true;
      final phone = (user['phone'] as String?)?.trim() ??
          (profile['phone'] as String?)?.trim() ??
          '';

      result.add(
        CloudFamilyMember(
          uid: uid,
          displayName: name,
          phone: phone,
          role: role,
          status: status,
          isAvailable: isAvailable,
        ),
      );
    }

    return result;
  }

  /// إزالة عضو من الدائرة العائلية في Firestore.
  Future<void> removeMemberFromFamily({
    required String familyId,
    required String memberUid,
  }) async {
    try {
      await _db.collection('families').doc(familyId).update(<String, dynamic>{
        'members': FieldValue.arrayRemove(<String>[memberUid]),
        'memberProfiles.$memberUid.status': 'removed',
      });
    } catch (e) {
      debugPrint('removeMemberFromFamily failed: $e');
    }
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
    String? callerName,
    String? targetMemberId,
    String? targetMemberName,
  }) async {
    final docRef = _db.collection('help_requests').doc();
    final now = DateTime.now();
    final cleanCaller = callerName?.trim();
    final cleanTargetName = targetMemberName?.trim();
    final model = HelpRequestModel(
      requestId: docRef.id,
      blindUserId: blindUserId,
      familyId: familyId,
      callerName: (cleanCaller != null && cleanCaller.isNotEmpty)
          ? cleanCaller
          : null,
      targetMemberId: targetMemberId,
      targetMemberName:
          (cleanTargetName != null && cleanTargetName.isNotEmpty)
              ? cleanTargetName
              : null,
      status: HelpRequestStatus.pending,
      rawStatus: HelpRequestStatus.pending.name,
      agoraChannelId: 'ch_${docRef.id.substring(0, 8)}',
      isFaceBlurEnabled: true,
      createdAt: now,
      expiresAt: now.add(const Duration(seconds: 45)),
    );
    await docRef.set(_toFirestore(model));
    return model;
  }

  /// استماع لحظي لكامل سجل مكالمات العون للعائلة (بدون فهرس مركب وبدون تصفية للحالات المنتهية/الملغية/الفائتة/المرفوضة).
  Stream<List<HelpRequestModel>> streamFamilyHelpCallHistory(String familyId) {
    final cleanFamilyId = familyId.trim();
    if (cleanFamilyId.isEmpty) {
      return Stream<List<HelpRequestModel>>.value(const <HelpRequestModel>[]);
    }
    return _db
        .collection('help_requests')
        .where('familyId', isEqualTo: cleanFamilyId)
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((doc) => helpRequestFromMap(doc.id, doc.data()))
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    });
  }

  /// استماع لحظي لكامل سجل مكالمات العون للمستخدم (بالعائلة إن وُجدت، أو بمعرّف المستخدم كبديل بدون فهرس مركب).
  Stream<List<HelpRequestModel>> streamUserHelpCallHistory({
    required String uid,
    String? familyId,
  }) {
    final cleanFamilyId = familyId?.trim() ?? '';
    if (cleanFamilyId.isNotEmpty) {
      return streamFamilyHelpCallHistory(cleanFamilyId);
    }
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) {
      return Stream<List<HelpRequestModel>>.value(const <HelpRequestModel>[]);
    }
    return _db
        .collection('help_requests')
        .where('blindUserId', isEqualTo: cleanUid)
        .snapshots()
        .map((snap) {
      final list = snap.docs
          .map((doc) => helpRequestFromMap(doc.id, doc.data()))
          .toList()
        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
      return list;
    });
  }

  /// استماع لحظي لخريطة أسماء أعضاء العائلة (`uid -> displayName`) لإظهار الاسم الصحيح حتى في السجلات القديمة.
  Stream<Map<String, String>> streamFamilyMemberNameMap(String familyId) {
    final cleanFamilyId = familyId.trim();
    if (cleanFamilyId.isEmpty) {
      return Stream<Map<String, String>>.value(const <String, String>{});
    }
    return _db.collection('families').doc(cleanFamilyId).snapshots().map((snap) {
      if (!snap.exists || snap.data() == null) return const <String, String>{};
      final data = snap.data()!;
      final names = <String, String>{};
      final blindOwnerId = (data['blindUserId'] as String?)?.trim() ?? '';
      final ownerName = (data['ownerName'] as String?)?.trim() ?? '';
      if (blindOwnerId.isNotEmpty && ownerName.isNotEmpty) {
        names[blindOwnerId] = ownerName;
      }
      final profilesRaw = data['memberProfiles'];
      if (profilesRaw is Map) {
        profilesRaw.forEach((key, value) {
          final uid = key.toString().trim();
          if (uid.isEmpty || value is! Map) return;
          final name = (value['name'] ?? value['displayName'])?.toString().trim() ?? '';
          if (name.isNotEmpty) {
            names[uid] = name;
          }
        });
      }
      return names;
    });
  }

  /// يحذف سجل مكالمة عون واحد نهائياً من Firestore (`help_requests/{requestId}`)
  /// مع التحقق الصارم من أنها ليست مكالمة جارية أو قيد الانتظار/الرنين.
  Future<void> deleteHelpCallHistoryEntry(
    String requestId, {
    DateTime? nowOverride,
  }) async {
    final cleanId = requestId.trim();
    if (cleanId.isEmpty) {
      throw ArgumentError('requestId must not be empty.');
    }

    final docRef = _db.collection('help_requests').doc(cleanId);
    final snap = await docRef.get().timeout(const Duration(seconds: 12));
    if (!snap.exists || snap.data() == null) {
      return;
    }

    final model = helpRequestFromMap(snap.id, snap.data()!);
    if (isHelpRequestActiveOrRinging(model, now: nowOverride)) {
      throw const ActiveCallDeletionException();
    }

    await docRef.delete().timeout(const Duration(seconds: 12));
  }

  /// يمسح جميع سجلات مكالمات العون المنتهية/الملغية/الفائتة/المرفوضة للعائلة أو المستخدم
  /// نهائياً من Firestore مع حماية أي مكالمة جارية أو قيد الانتظار من الحذف.
  Future<ClearHistoryResult> clearHelpCallHistory({
    String? familyId,
    String? uid,
    DateTime? nowOverride,
  }) async {
    final cleanFamilyId = familyId?.trim() ?? '';
    final cleanUid = uid?.trim() ?? '';
    if (cleanFamilyId.isEmpty && cleanUid.isEmpty) {
      throw StateError('Missing familyId and uid for clearing call history.');
    }

    final Query<Map<String, dynamic>> query = cleanFamilyId.isNotEmpty
        ? _db
            .collection('help_requests')
            .where('familyId', isEqualTo: cleanFamilyId)
        : _db
            .collection('help_requests')
            .where('blindUserId', isEqualTo: cleanUid);

    final snap = await query.get().timeout(const Duration(seconds: 15));
    if (snap.docs.isEmpty) {
      return const ClearHistoryResult(deletedCount: 0, skippedActiveCount: 0);
    }

    final deletableRefs = <DocumentReference<Map<String, dynamic>>>[];
    var skippedActive = 0;

    for (final doc in snap.docs) {
      final model = helpRequestFromMap(doc.id, doc.data());
      if (isHelpRequestActiveOrRinging(model, now: nowOverride)) {
        skippedActive++;
      } else {
        deletableRefs.add(doc.reference);
      }
    }

    if (deletableRefs.isEmpty) {
      return ClearHistoryResult(
        deletedCount: 0,
        skippedActiveCount: skippedActive,
      );
    }

    // Firestore WriteBatch limit is 500 operations per batch; commit safely in chunks of 400.
    const chunkSize = 400;
    for (var i = 0; i < deletableRefs.length; i += chunkSize) {
      final end = (i + chunkSize > deletableRefs.length)
          ? deletableRefs.length
          : i + chunkSize;
      final batch = _db.batch();
      for (final ref in deletableRefs.sublist(i, end)) {
        batch.delete(ref);
      }
      await batch.commit().timeout(const Duration(seconds: 15));
    }

    return ClearHistoryResult(
      deletedCount: deletableRefs.length,
      skippedActiveCount: skippedActive,
    );
  }

  // -------------------------------------------------------------------------
  // مشاركة الموقع الجغرافي الحيّة مع أفراد العائلة (Firestore)
  // -------------------------------------------------------------------------

  /// يحفظ سجل موقع جغرافي حقيقي في Firestore (`shared_locations` + تحديث `latestSharedLocation` في `families/{familyId}`)
  /// ولا يعود بالنجاح إلا بعد تأكيد الكتابة فعلياً في قاعدة البيانات.
  Future<SharedLocationModel> shareLocation({
    required String familyId,
    required String senderUid,
    required String senderName,
    required double latitude,
    required double longitude,
    double? accuracy,
    String? address,
  }) async {
    final cleanFamilyId = familyId.trim();
    final cleanSenderUid = senderUid.trim();
    if (cleanFamilyId.isEmpty || cleanSenderUid.isEmpty) {
      throw StateError('Missing familyId or senderUid for location sharing.');
    }
    if (!latitude.isFinite || !longitude.isFinite) {
      throw ArgumentError('Invalid GPS coordinates ($latitude, $longitude).');
    }

    final cleanSenderName = senderName.trim().isNotEmpty
        ? senderName.trim()
        : kDefaultFamilyPersonName;
    final cleanAddress = address?.trim();
    final mapsUrl = buildGoogleMapsUrl(latitude, longitude);
    final clientNow = DateTime.now();
    final docRef = _db.collection('shared_locations').doc();

    final payload = <String, dynamic>{
      'locationId': docRef.id,
      'familyId': cleanFamilyId,
      'activeFamilyId': cleanFamilyId,
      'senderUid': cleanSenderUid,
      'senderName': cleanSenderName,
      'latitude': latitude,
      'longitude': longitude,
      if (accuracy != null && accuracy.isFinite) 'accuracy': accuracy,
      if (cleanAddress != null && cleanAddress.isNotEmpty)
        'address': cleanAddress,
      'mapsUrl': mapsUrl,
      'sentAt': FieldValue.serverTimestamp(),
      'sentAtClientMs': clientNow.millisecondsSinceEpoch,
    };

    var wroteCollection = false;
    var wroteFamilyDoc = false;
    Object? lastError;

    try {
      await docRef.set(payload).timeout(const Duration(seconds: 12));
      wroteCollection = true;
    } catch (e) {
      lastError = e;
      debugPrint('shareLocation(shared_locations) failed: $e');
    }

    try {
      await _db.collection('families').doc(cleanFamilyId).update(<String, dynamic>{
        'latestSharedLocation': payload,
        'latestSharedLocationUpdatedAt': FieldValue.serverTimestamp(),
      }).timeout(const Duration(seconds: 12));
      wroteFamilyDoc = true;
    } catch (e) {
      lastError ??= e;
      debugPrint('shareLocation(families.latestSharedLocation) failed: $e');
    }

    if (!wroteCollection && !wroteFamilyDoc) {
      throw lastError ?? StateError('Firestore location write failed.');
    }

    return SharedLocationModel(
      locationId: docRef.id,
      familyId: cleanFamilyId,
      senderUid: cleanSenderUid,
      senderName: cleanSenderName,
      latitude: latitude,
      longitude: longitude,
      accuracy: accuracy != null && accuracy.isFinite ? accuracy : null,
      address:
          (cleanAddress != null && cleanAddress.isNotEmpty) ? cleanAddress : null,
      mapsUrl: mapsUrl,
      sentAt: clientNow,
    );
  }

  /// استماع لحظي لسجلات المواقع المُشاركة داخل العائلة (الأحدث أولاً، بدون فهرس مركب).
  ///
  /// يدمج مجموعة `shared_locations` مع حقل `latestSharedLocation` في `families/{familyId}`
  /// لضمان وصول الموقع الحيّ حتى في حال اختلاف قواعد Firestore.
  Stream<List<SharedLocationModel>> streamFamilySharedLocations(
    String familyId,
  ) {
    final cleanFamilyId = familyId.trim();
    if (cleanFamilyId.isEmpty) {
      return Stream<List<SharedLocationModel>>.value(
        const <SharedLocationModel>[],
      );
    }

    late final StreamController<List<SharedLocationModel>> controller;
    StreamSubscription<QuerySnapshot<Map<String, dynamic>>>? colSub;
    StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? famSub;

    List<SharedLocationModel> collectionItems = const <SharedLocationModel>[];
    SharedLocationModel? familyLatest;
    bool colReady = false;
    bool famReady = false;
    Object? colError;
    Object? famError;

    void emitMerged() {
      if (controller.isClosed) return;
      if (!colReady && !famReady) return;
      final byId = <String, SharedLocationModel>{};
      if (familyLatest != null) {
        byId[familyLatest!.locationId] = familyLatest!;
      }
      for (final item in collectionItems) {
        byId[item.locationId] = item;
      }
      final merged = byId.values.toList()
        ..sort((a, b) => b.sentAt.compareTo(a.sentAt));
      controller.add(merged);
    }

    controller = StreamController<List<SharedLocationModel>>(
      onListen: () {
        colSub = _db
            .collection('shared_locations')
            .where('familyId', isEqualTo: cleanFamilyId)
            .snapshots()
            .listen(
          (snap) {
            colReady = true;
            colError = null;
            final parsed = <SharedLocationModel>[];
            for (final doc in snap.docs) {
              final item = sharedLocationFromMap(doc.id, doc.data());
              if (item != null) parsed.add(item);
            }
            collectionItems = parsed;
            emitMerged();
          },
          onError: (Object error, StackTrace stack) {
            colError = error;
            debugPrint('streamFamilySharedLocations(collection) error: $error');
            if (famError != null && !famReady && !controller.isClosed) {
              controller.addError(error, stack);
            } else {
              colReady = true;
              emitMerged();
            }
          },
        );

        famSub = _db
            .collection('families')
            .doc(cleanFamilyId)
            .snapshots()
            .listen(
          (snap) {
            famReady = true;
            famError = null;
            final rawLatest = snap.data()?['latestSharedLocation'];
            if (rawLatest is Map) {
              final map = Map<String, dynamic>.from(rawLatest);
              final id = (map['locationId'] as String?)?.trim().isNotEmpty == true
                  ? (map['locationId'] as String).trim()
                  : 'latest_$cleanFamilyId';
              familyLatest = sharedLocationFromMap(id, map);
            } else {
              familyLatest = null;
            }
            emitMerged();
          },
          onError: (Object error, StackTrace stack) {
            famError = error;
            debugPrint('streamFamilySharedLocations(familyDoc) error: $error');
            if (colError != null && !colReady && !controller.isClosed) {
              controller.addError(error, stack);
            } else {
              famReady = true;
              emitMerged();
            }
          },
        );
      },
      onCancel: () async {
        await colSub?.cancel();
        await famSub?.cancel();
      },
    );

    return controller.stream;
  }

  /// قبول طلب المساعدة ذرياً عبر Firestore Transaction.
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

  /// إرفاق الإحداثيات الجغرافية بالطلب في الخلفية بشكل غير حاجب لبدء المكالمة.
  Future<void> attachRequestLocation({
    required String requestId,
    required double latitude,
    required double longitude,
    String? locationUrl,
  }) async {
    await _db.collection('help_requests').doc(requestId).update(
      <String, dynamic>{
        'latitude': latitude,
        'longitude': longitude,
        'locationUrl': locationUrl ?? buildGoogleMapsUrl(latitude, longitude),
        'locationUpdatedAt': FieldValue.serverTimestamp(),
      },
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

  /// أُرجع قائمة `uid` و `fcmToken` للأفراد المتاحين في الدائرة.
  Future<({List<String> uids, List<String> fcmTokens})>
      getAvailableFamilyMemberTargets(
    String familyId, {
    String? excludeUid,
    String? targetMemberId,
  }) async {
    final List<String> candidateUids;
    if (targetMemberId != null) {
      candidateUids = <String>[targetMemberId];
    } else {
      final familySnap = await _db.collection('families').doc(familyId).get();
      if (!familySnap.exists) {
        return (uids: const <String>[], fcmTokens: const <String>[]);
      }
      final allMembers =
          List<String>.from(familySnap.data()?['members'] ?? <String>[]);
      if (excludeUid != null) allMembers.remove(excludeUid);
      if (allMembers.isEmpty) {
        return (uids: const <String>[], fcmTokens: const <String>[]);
      }
      candidateUids = allMembers;
    }

    final uids = <String>[];
    final fcmTokens = <String>[];
    for (var i = 0; i < candidateUids.length; i += 30) {
      final chunk = candidateUids.sublist(
        i,
        i + 30 > candidateUids.length ? candidateUids.length : i + 30,
      );
      Query<Map<String, dynamic>> query = _db
          .collection('users')
          .where(FieldPath.documentId, whereIn: chunk);
      if (targetMemberId == null) {
        query = query.where('isAvailable', isEqualTo: true);
      }
      final usersSnap = await query.get();
      for (final doc in usersSnap.docs) {
        uids.add(doc.id);
        final data = doc.data();
        final token = (data['fcmToken'] as String?)?.trim();
        if (token != null && token.isNotEmpty) {
          fcmTokens.add(token);
        }
      }
    }

    if (targetMemberId != null && uids.isEmpty) {
      uids.add(targetMemberId);
    }

    return (uids: uids, fcmTokens: fcmTokens);
  }

  /// أُرجع قائمة `uid` للأفراد المتاحين (مع استبعاد [excludeUid] — عادةً الكفيف).
  Future<List<String>> getAvailableFamilyMemberUids(
    String familyId, {
    String? excludeUid,
    String? targetMemberId,
  }) async {
    final targets = await getAvailableFamilyMemberTargets(
      familyId,
      excludeUid: excludeUid,
      targetMemberId: targetMemberId,
    );
    return targets.uids;
  }

  // -------------------------------------------------------------------------
  // إرسال إشعارات المكالمات والمواقع العاجلة عبر FCM (نقطة Render `/send-push`)
  // -------------------------------------------------------------------------

  /// رابط نقطة إرسال إشعارات FCM على خادم Render (قابل للتجاوز عبر `--dart-define=PUSH_DISPATCH_URL=...`).
  static const String defaultPushDispatchUrl = String.fromEnvironment(
    'PUSH_DISPATCH_URL',
    defaultValue: ApiKeys.pushDispatchUrl,
  );

  /// هل رابط نقطة إرسال إشعارات FCM مضبوط وجاهز؟
  bool get isPushDispatchConfigured => defaultPushDispatchUrl.trim().isNotEmpty;

  /// يحدد معرّف قناة إشعارات أندرويد المناسبة لكل نوع تنبيه حتى لا ترنّ الإلغاءات كنغمة مكالمة واردة.
  static String resolveAndroidChannelIdForType(String notificationType) {
    switch (notificationType.trim().toLowerCase()) {
      case 'incoming_call':
      case 'help_request':
      case 'ringing':
      case 'incoming':
        return FcmCallNotificationService.incomingCallChannelId;
      case 'location_share':
      case 'location_shared':
      case 'shared_location':
        return FcmCallNotificationService.locationShareChannelId;
      default:
        return FcmCallNotificationService.callStatusChannelId;
    }
  }

  /// يبني جسم طلب JSON عالي الأولوية (Data-Only) المتوافق مع نقطة Render `POST /send-push`
  /// بدون إرسال كائن `notification` علوي يسبب ازدواج الإشعار مع المعالج الخلفي في أندرويد.
  static Map<String, dynamic> buildPushDispatchBody({
    required List<String> targetExternalIds,
    required List<String> targetFcmTokens,
    required String title,
    required String message,
    required String collapseId,
    required String requestId,
    String notificationType = 'incoming_call',
    String? callerName,
    String? agoraChannelId,
    String? channelName,
    String? familyId,
    Map<String, String>? extraData,
  }) {
    final cleanTokens = targetFcmTokens
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList();
    final resolvedChannelName = (channelName ?? agoraChannelId)?.trim();
    final androidChannelId = resolveAndroidChannelIdForType(notificationType);

    final dataPayload = <String, String>{
      'requestId': requestId,
      'type': notificationType,
      'callState': notificationType,
      'android_channel_id': androidChannelId,
      'title': title,
      'body': message,
      if (callerName != null && callerName.trim().isNotEmpty)
        'callerName': callerName.trim(),
      if (resolvedChannelName != null &&
          resolvedChannelName.isNotEmpty) ...<String, String>{
        'channelName': resolvedChannelName,
        'agoraChannelId': resolvedChannelName,
      },
      if (familyId != null && familyId.trim().isNotEmpty)
        'familyId': familyId.trim(),
      if (extraData != null) ...extraData,
    };

    return <String, dynamic>{
      'tokens': cleanTokens,
      'fcmTokens': cleanTokens,
      'targetUids': targetExternalIds,
      'collapseId': collapseId,
      'android_channel_id': androidChannelId,
      'priority': 'high',
      'ttl': 45,
      'dataOnly': true,
      'data': dataPayload,
    };
  }

  /// يُرسل إشعار FCM عالي الأولوية (Data-Only Wake-Up) عبر نقطة Render `POST /send-push`.
  ///
  /// يقرأ رموز `fcmToken` من `users/{uid}` ويرسلها كرسالة بيانات عالية الأولوية حتى يتولى
  /// `@pragma('vm:entry-point') firebaseMessagingBackgroundHandler` عرض الإشعار المحلي المخصص
  /// دون تكرار أو ازدواج في شريط الإشعارات.
  Future<void> sendPushNotification({
    required List<String> targetExternalIds,
    List<String> targetFcmTokens = const <String>[],
    required String title,
    required String message,
    required String collapseId,
    required String requestId,
    String notificationType = 'incoming_call',
    String? callerName,
    String? agoraChannelId,
    String? channelName,
    String? familyId,
    Map<String, String>? extraData,
    http.Client? httpClient,
    String? dispatchUrlOverride,
  }) async {
    final cleanTokens = targetFcmTokens
        .map((t) => t.trim())
        .where((t) => t.isNotEmpty)
        .toSet()
        .toList();
    if (cleanTokens.isEmpty) {
      debugPrint(
        '[FCM] Server push dispatch skipped: no target fcmTokens '
        '(targetUids=${targetExternalIds.length}, type=$notificationType).',
      );
      return;
    }

    final effectiveUrl =
        (dispatchUrlOverride ?? defaultPushDispatchUrl).trim();
    if (effectiveUrl.isEmpty) {
      debugPrint(
        '[FCM] Server push dispatch skipped: PUSH_DISPATCH_URL is empty '
        '(fcmTokens=${cleanTokens.length}, type=$notificationType).',
      );
      return;
    }

    final bodyMap = buildPushDispatchBody(
      targetExternalIds: targetExternalIds,
      targetFcmTokens: cleanTokens,
      title: title,
      message: message,
      collapseId: collapseId,
      requestId: requestId,
      notificationType: notificationType,
      callerName: callerName,
      agoraChannelId: agoraChannelId,
      channelName: channelName,
      familyId: familyId,
      extraData: extraData,
    );
    final encodedBody = jsonEncode(bodyMap);
    final uri = Uri.parse(effectiveUrl);

    for (var attempt = 1; attempt <= 2; attempt++) {
      try {
        final response = await (httpClient != null
                ? httpClient.post(
                    uri,
                    headers: const <String, String>{
                      'Content-Type': 'application/json; charset=utf-8',
                    },
                    body: encodedBody,
                  )
                : http.post(
                    uri,
                    headers: const <String, String>{
                      'Content-Type': 'application/json; charset=utf-8',
                    },
                    body: encodedBody,
                  ))
            .timeout(const Duration(seconds: 15));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          debugPrint(
            '[FCM] Server push dispatch sent (${response.statusCode}, '
            'tokens=${cleanTokens.length}, type=$notificationType)',
          );
          return;
        }
        final isTransient = response.statusCode >= 500 ||
            response.statusCode == 408 ||
            response.statusCode == 429;
        debugPrint(
          '[FCM] Server push dispatch error (${response.statusCode}, attempt=$attempt): '
          '${response.body}',
        );
        if (!isTransient || attempt >= 2) return;
      } catch (e) {
        debugPrint('[FCM] Server push dispatch failed (attempt=$attempt): $e');
        if (attempt >= 2) return;
      }
      await Future<void>.delayed(const Duration(milliseconds: 900));
    }
  }

  // -------------------------------------------------------------------------
  // Firestore ↔ Model conversion
  // -------------------------------------------------------------------------

  Map<String, dynamic> _toFirestore(HelpRequestModel m) => <String, dynamic>{
        'requestId': m.requestId,
        'blindUserId': m.blindUserId,
        'familyId': m.familyId,
        if (m.callerName != null && m.callerName!.trim().isNotEmpty)
          'callerName': m.callerName!.trim(),
        'targetMemberId': m.targetMemberId,
        if (m.targetMemberName != null &&
            m.targetMemberName!.trim().isNotEmpty)
          'targetMemberName': m.targetMemberName!.trim(),
        'status': m.status.name,
        'acceptedByUserId': m.acceptedByUserId,
        'acceptedByName': m.acceptedByName,
        'agoraChannelId': m.agoraChannelId,
        'isFaceBlurEnabled': m.isFaceBlurEnabled,
        'createdAt': Timestamp.fromDate(m.createdAt),
        'expiresAt': Timestamp.fromDate(m.expiresAt),
      };

  HelpRequestModel _fromFirestore(String id, Map<String, dynamic> data) =>
      helpRequestFromMap(id, data);

  /// يحوّل خريطة مستند `help_requests` إلى [HelpRequestModel] مع دعم كل مرادفات الحالات.
  static HelpRequestModel helpRequestFromMap(
    String id,
    Map<String, dynamic> data,
  ) {
    final rawStatus = data['status']?.toString();
    final callerName = (data['callerName'] ??
            data['blindUserName'] ??
            data['senderName'])
        ?.toString()
        .trim();
    final targetMemberName =
        (data['targetMemberName'] ?? data['targetName'])?.toString().trim();
    final lat = _parseDouble(data['latitude']);
    final lng = _parseDouble(data['longitude']);
    return HelpRequestModel(
      requestId: id,
      blindUserId: data['blindUserId'] as String? ?? '',
      familyId: data['familyId'] as String? ?? '',
      callerName:
          (callerName != null && callerName.isNotEmpty) ? callerName : null,
      targetMemberId: data['targetMemberId'] as String?,
      targetMemberName: (targetMemberName != null && targetMemberName.isNotEmpty)
          ? targetMemberName
          : null,
      status: parseHelpRequestStatus(rawStatus),
      rawStatus: rawStatus,
      acceptedByUserId: data['acceptedByUserId'] as String?,
      acceptedByName: data['acceptedByName'] as String?,
      agoraChannelId: data['agoraChannelId'] as String? ?? '',
      isFaceBlurEnabled: data['isFaceBlurEnabled'] as bool? ?? true,
      latitude: lat,
      longitude: lng,
      locationUrl: data['locationUrl'] as String?,
      createdAt: _parseTimestampStatic(data['createdAt']),
      expiresAt: _parseTimestampStatic(data['expiresAt']),
    );
  }

  /// يحوّل خريطة مستند موقع مشارَك إلى [SharedLocationModel] (يعيد `null` إن غابت الإحداثيات الحقيقية).
  static SharedLocationModel? sharedLocationFromMap(
    String id,
    Map<String, dynamic> data,
  ) {
    final lat = _parseDouble(data['latitude'] ?? data['lat']);
    final lng = _parseDouble(data['longitude'] ?? data['lng']);
    if (lat == null || lng == null || !lat.isFinite || !lng.isFinite) {
      return null;
    }

    final familyId =
        (data['familyId'] ?? data['activeFamilyId'] ?? '').toString().trim();
    final senderUid = (data['senderUid'] ?? '').toString().trim();
    final rawName =
        (data['senderName'] ?? data['callerName'] ?? '').toString().trim();
    final senderName =
        rawName.isNotEmpty ? rawName : kDefaultFamilyPersonName;
    final rawMapsUrl = (data['mapsUrl'] ?? data['locationUrl'] ?? '')
        .toString()
        .trim();
    final mapsUrl = rawMapsUrl.isNotEmpty
        ? rawMapsUrl
        : buildGoogleMapsUrl(lat, lng);
    final rawAddress = (data['address'] ?? '').toString().trim();
    final accuracy = _parseDouble(data['accuracy']);
    final sentAt = data['sentAt'] != null
        ? _parseTimestampStatic(data['sentAt'])
        : _parseTimestampStatic(data['sentAtClientMs']);

    return SharedLocationModel(
      locationId: id,
      familyId: familyId,
      senderUid: senderUid,
      senderName: senderName,
      latitude: lat,
      longitude: lng,
      accuracy: (accuracy != null && accuracy.isFinite) ? accuracy : null,
      address: rawAddress.isNotEmpty ? rawAddress : null,
      mapsUrl: mapsUrl,
      sentAt: sentAt,
    );
  }

  static double? _parseDouble(dynamic value) {
    if (value is num) return value.toDouble();
    if (value is String) return double.tryParse(value.trim());
    return null;
  }

  DateTime _parseTimestamp(dynamic value) => _parseTimestampStatic(value);

  static DateTime _parseTimestampStatic(dynamic value) {
    if (value is Timestamp) return value.toDate();
    if (value is int) return DateTime.fromMillisecondsSinceEpoch(value);
    if (value is String) {
      final parsed = DateTime.tryParse(value.trim());
      if (parsed != null) return parsed;
    }
    return DateTime.now();
  }
}
