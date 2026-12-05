import 'dart:convert';
import 'dart:math';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../../config/api_keys.dart';
import '../../../core/app_contracts.dart';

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

  /// حفظ وتحديث معرّف اشتراك OneSignal ورمز الإشعارات الفوري (FCM/APNs) في `users/{uid}`
  /// عند تسجيل الدخول وعند تغيّر التوكن تلقائياً لضمان إيقاظ التطبيق في الخلفية أو بعد إغلاقه.
  Future<void> savePushSubscription({
    required String uid,
    String? subscriptionId,
    String? pushToken,
    bool? optedIn,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return;

    final cleanSub = subscriptionId?.trim();
    final cleanToken = pushToken?.trim();
    final payload = <String, dynamic>{
      'uid': cleanUid,
      if (cleanSub != null && cleanSub.isNotEmpty) ...<String, dynamic>{
        'oneSignalSubscriptionId': cleanSub,
        'oneSignalPlayerId': cleanSub,
      },
      if (cleanToken != null && cleanToken.isNotEmpty) ...<String, dynamic>{
        'pushToken': cleanToken,
        'fcmToken': cleanToken,
      },
      if (optedIn != null) 'pushOptedIn': optedIn,
      'pushUpdatedAt': FieldValue.serverTimestamp(),
      'updatedAt': FieldValue.serverTimestamp(),
    };

    // لا تكتب إذا لم يتوفر أي حقل دفع فعلي سوى uid والطابع الزمني
    if (payload.length <= 3) return;

    await _db
        .collection('users')
        .doc(cleanUid)
        .set(payload, SetOptions(merge: true));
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
        'locationUrl':
            locationUrl ?? 'https://maps.google.com/?q=$latitude,$longitude',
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

  /// أُرجع قائمة `uid` و `oneSignalSubscriptionId` للأفراد المتاحين في الدائرة.
  Future<({List<String> uids, List<String> subscriptionIds})>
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
        return (uids: const <String>[], subscriptionIds: const <String>[]);
      }
      final allMembers =
          List<String>.from(familySnap.data()?['members'] ?? <String>[]);
      if (excludeUid != null) allMembers.remove(excludeUid);
      if (allMembers.isEmpty) {
        return (uids: const <String>[], subscriptionIds: const <String>[]);
      }
      candidateUids = allMembers;
    }

    final uids = <String>[];
    final subIds = <String>[];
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
        final subId = (data['oneSignalSubscriptionId'] as String?)?.trim() ??
            (data['oneSignalPlayerId'] as String?)?.trim();
        if (subId != null && subId.isNotEmpty) {
          subIds.add(subId);
        }
      }
    }

    if (targetMemberId != null && uids.isEmpty) {
      uids.add(targetMemberId);
    }

    return (uids: uids, subscriptionIds: subIds);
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
  // إرسال إشعارات المكالمات العاجلة (Cloud/Edge Function أو OneSignal)
  // -------------------------------------------------------------------------

  /// رابط نقطة إرسال الإشعارات الآمنة على الخادم (يُمرَّر عبر `--dart-define=PUSH_DISPATCH_URL=...`
  /// بدون تضمين أي مفتاح REST سري داخل التطبيق).
  static const String _pushDispatchUrl = String.fromEnvironment(
    'PUSH_DISPATCH_URL',
    defaultValue: '',
  );

  static const String _defaultOneSignalAndroidChannelId =
      '52af8b48-a2e1-49b9-aa37-b4a2d3b8e888';

  /// يُرسل إشعاراً عالي الأولوية (Wake-Up) لإيقاظ جهاز المساعد حتى عند إغلاق التطبيق.
  Future<void> sendPushNotification({
    required List<String> targetExternalIds,
    List<String> targetSubscriptionIds = const <String>[],
    required String title,
    required String message,
    required String collapseId,
    required String requestId,
    String notificationType = 'incoming_call',
    String? callerName,
    String? agoraChannelId,
    String? channelName,
    String? familyId,
  }) async {
    if (targetExternalIds.isEmpty && targetSubscriptionIds.isEmpty) return;

    final resolvedChannelName = (channelName ?? agoraChannelId)?.trim();
    final androidChannelId =
        ApiKeys.oneSignalAndroidChannelId.trim().isNotEmpty
            ? ApiKeys.oneSignalAndroidChannelId.trim()
            : _defaultOneSignalAndroidChannelId;

    final dataPayload = <String, String>{
      'requestId': requestId,
      'type': notificationType,
      if (callerName != null && callerName.trim().isNotEmpty)
        'callerName': callerName.trim(),
      if (resolvedChannelName != null &&
          resolvedChannelName.isNotEmpty) ...<String, String>{
        'channelName': resolvedChannelName,
        'agoraChannelId': resolvedChannelName,
      },
      if (familyId != null && familyId.trim().isNotEmpty)
        'familyId': familyId.trim(),
    };

    // 1) المسار الآمن المفضّل: عبر Cloud / Edge Function (بدون مفتاح سري في العميل).
    if (_pushDispatchUrl.trim().isNotEmpty) {
      try {
        final response = await http
            .post(
              Uri.parse(_pushDispatchUrl.trim()),
              headers: const <String, String>{
                'Content-Type': 'application/json; charset=utf-8',
              },
              body: jsonEncode(<String, dynamic>{
                'targetExternalIds': targetExternalIds,
                'targetSubscriptionIds': targetSubscriptionIds,
                'title': title,
                'message': message,
                'collapseId': collapseId,
                'android_channel_id': androidChannelId,
                'data': dataPayload,
                'priority': 10,
                'ttl': 45,
              }),
            )
            .timeout(const Duration(seconds: 10));
        if (response.statusCode >= 200 && response.statusCode < 300) {
          debugPrint('Server push dispatch sent (${response.statusCode})');
          return;
        }
        debugPrint(
          'Server push dispatch error (${response.statusCode}): ${response.body}',
        );
      } catch (e) {
        debugPrint('Server push dispatch failed: $e');
      }
    }

    // 2) احتياطي للتطوير المحلي فقط إذا زُوِّد OneSignal REST key في api_keys.dart المحلي.
    if (ApiKeys.oneSignalAppId.isEmpty ||
        ApiKeys.oneSignalRestApiKey.isEmpty) {
      debugPrint(
        'Push dispatch skipped: configure PUSH_DISPATCH_URL or OneSignal server function.',
      );
      return;
    }

    try {
      final useSubscriptionIds = targetSubscriptionIds.isNotEmpty &&
          (targetExternalIds.isEmpty ||
              targetSubscriptionIds.length >= targetExternalIds.length);
      final body = <String, dynamic>{
        'app_id': ApiKeys.oneSignalAppId,
        if (useSubscriptionIds)
          'include_subscription_ids': targetSubscriptionIds
        else
          'include_aliases': <String, dynamic>{
            'external_id': targetExternalIds,
          },
        'target_channel': 'push',
        'headings': <String, String>{'ar': title, 'en': title},
        'contents': <String, String>{'ar': message, 'en': message},
        'collapse_id': collapseId,
        'priority': 10,
        'ttl': 45,
        'android_visibility': 1,
        'android_channel_id': androidChannelId,
        'data': dataPayload,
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
