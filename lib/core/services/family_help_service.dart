import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../constants/app_constants.dart';

/// فرد من العائلة.
class FamilyMember {
  const FamilyMember({
    required this.id,
    required this.name,
    required this.phone,
  });

  final String id;
  final String name;
  final String phone;

  Map<String, dynamic> toJson() => {'id': id, 'name': name, 'phone': phone};

  factory FamilyMember.fromJson(Map<String, dynamic> json) => FamilyMember(
        id: json['id'] as String,
        name: json['name'] as String,
        phone: json['phone'] as String,
      );
}

enum HelpRequestStatus { noMembers, opened, failed }

class HelpRequestResult {
  const HelpRequestResult(this.status, this.message);
  final HelpRequestStatus status;
  final String message;
}

/// خدمة العون العائلي (Family Support Circle) — نطاق MVP: أفراد العائلة فقط.
///
/// الوضع الحالي (بدون خادم): قائمة العائلة محفوظة محلياً، وطلب المساعدة يفتح
/// رسالة جاهزة فيها رابط الموقع، ويمكن الاتصال بأي فرد بضغطة واحدة.
///
/// الربط لاحقاً (عضو الباك إند): Firebase أو Supabase — انظر مواضع TODO أدناه.
class FamilyHelpService extends ChangeNotifier {
  FamilyHelpService._();
  static final FamilyHelpService instance = FamilyHelpService._();

  static const _kMembers = 'family_members';
  static const _kInvite = 'family_invite_code';
  static const _kJoined = 'family_joined_code';

  SharedPreferences? _prefs;
  List<FamilyMember> _members = <FamilyMember>[];
  String _inviteCode = '';
  String? _joinedCode;

  List<FamilyMember> get members => List.unmodifiable(_members);
  String get inviteCode => _inviteCode;
  String? get joinedCode => _joinedCode;

  /// هل تم ضبط خادم العائلة؟
  bool get isBackendConfigured =>
      AppConstants.familyBackendUrl.isNotEmpty &&
      AppConstants.familyBackendKey.isNotEmpty;

  // ---------------------------------------------------------------------------
  // التحميل والحفظ المحلي
  // ---------------------------------------------------------------------------
  Future<void> load() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final raw = _prefs!.getString(_kMembers);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List<dynamic>;
        _members = list
            .map((e) => FamilyMember.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      _joinedCode = _prefs!.getString(_kJoined);
      var code = _prefs!.getString(_kInvite);
      if (code == null || code.isEmpty) {
        code = _generateInviteCode();
        await _prefs!.setString(_kInvite, code);
      }
      _inviteCode = code;
    } catch (e) {
      debugPrint('FamilyHelpService.load failed: $e');
      _inviteCode = _inviteCode.isEmpty ? _generateInviteCode() : _inviteCode;
    }
    notifyListeners();
  }

  Future<void> _saveMembers() async {
    try {
      await _prefs?.setString(
        _kMembers,
        jsonEncode(_members.map((m) => m.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('FamilyHelpService._saveMembers failed: $e');
    }
  }

  String _generateInviteCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    return List.generate(6, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  // ---------------------------------------------------------------------------
  // إدارة أفراد العائلة
  // ---------------------------------------------------------------------------
  Future<void> addMember({required String name, required String phone}) async {
    final member = FamilyMember(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: name.trim(),
      phone: phone.trim(),
    );
    _members = [..._members, member];
    notifyListeners();
    await _saveMembers();

    // TODO (عضو الباك إند): مزامنة الفرد الجديد مع Firebase/Supabase.
    //   مثال Supabase:  supabase.from('family_members').insert(member.toJson());
    //   مثال Firebase:  FirebaseFirestore.instance.collection('families').doc(code).collection('members')...
  }

  Future<void> removeMember(String id) async {
    _members = _members.where((m) => m.id != id).toList();
    notifyListeners();
    await _saveMembers();
    // TODO (عضو الباك إند): حذف الفرد من الخادم أيضاً.
  }

  // ---------------------------------------------------------------------------
  // رمز / رابط الدعوة العائلي
  // ---------------------------------------------------------------------------
  String buildInviteMessage() =>
      'أدعوك للانضمام إلى دائرة العون العائلي في تطبيق شراع لمساعدتي عند الحاجة. '
      'رمز الدعوة: $_inviteCode';
  // TODO (عضو الباك إند): بعد ربط الخادم استبدل الرمز بـ Deep Link مثل:
  //   https://<your-domain>/join?code=$_inviteCode  (Firebase Dynamic Links بديل / Supabase + App Links).

  Future<void> shareInvite() async {
    try {
      await Share.share(buildInviteMessage());
    } catch (e) {
      debugPrint('shareInvite failed: $e');
    }
  }

  /// الانضمام إلى دائرة عائلة أخرى برمزها (يستخدمه فرد العائلة على جهازه).
  Future<bool> joinWithCode(String code) async {
    final clean = code.trim().toUpperCase();
    if (clean.length < 4) return false;

    // TODO (عضو الباك إند): تحقق من الرمز في الخادم قبل القبول:
    //   Supabase:  final row = await supabase.from('families').select().eq('code', clean).maybeSingle();
    //   Firebase:  تحقق من وجود مستند families/<code>.
    //   إن لم يوجد: return false.
    _joinedCode = clean;
    try {
      await _prefs?.setString(_kJoined, clean);
    } catch (_) {}
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // الاتصال وطلب المساعدة
  // ---------------------------------------------------------------------------
  Future<bool> callMember(FamilyMember member) async {
    try {
      return await launchUrl(
        Uri.parse('tel:${member.phone}'),
        mode: LaunchMode.externalApplication,
      );
    } catch (e) {
      debugPrint('callMember failed: $e');
      return false;
    }
  }

  Future<bool> messageMember(FamilyMember member, String body) async {
    try {
      return await launchUrl(
        Uri.parse('sms:${member.phone}?body=${Uri.encodeComponent(body)}'),
        mode: LaunchMode.externalApplication,
      );
    } catch (e) {
      debugPrint('messageMember failed: $e');
      return false;
    }
  }

  /// طلب مساعدة سريع: يجمع الموقع (إن أمكن) ويجهّز رسالة جاهزة لأول فرد في القائمة
  /// (أو [to] إذا حُدد).
  Future<HelpRequestResult> sendQuickHelp({FamilyMember? to}) async {
    if (_members.isEmpty) {
      return const HelpRequestResult(
        HelpRequestStatus.noMembers,
        'لا يوجد أفراد في دائرة العائلة. أضف فرداً أولاً.',
      );
    }
    final target = to ?? _members.first;

    final locationLink = await _tryGetLocationLink();
    final message = StringBuffer('أحتاج مساعدة الآن، رجاءً تواصل معي بسرعة.');
    if (locationLink != null) {
      message.write(' موقعي الحالي: $locationLink');
    }

    // TODO (عضو الباك إند): أرسل إشعاراً فورياً (Push) لكل أفراد العائلة عبر الخادم
    //   بدل الاعتماد على ضغطة "إرسال" يدوية في تطبيق الرسائل.
    //   انظر _notifyBackend أدناه.
    await _notifyBackend(
      message: message.toString(),
      locationLink: locationLink,
    );

    final opened = await messageMember(target, message.toString());
    if (opened) {
      return HelpRequestResult(
        HelpRequestStatus.opened,
        'جهّزت رسالة المساعدة إلى ${target.name}. اضغط إرسال، أو اتصل به مباشرة.',
      );
    }
    return const HelpRequestResult(
      HelpRequestStatus.failed,
      'تعذر فتح تطبيق الرسائل. حاول الاتصال بأحد أفراد العائلة مباشرة.',
    );
  }

  Future<String?> _tryGetLocationLink() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return null;
      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.denied ||
          permission == LocationPermission.deniedForever) {
        return null;
      }
      final pos = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.high,
          timeLimit: Duration(seconds: 6),
        ),
      );
      return 'https://maps.google.com/?q=${pos.latitude},${pos.longitude}';
    } catch (e) {
      debugPrint('location failed: $e');
      return null;
    }
  }

  /// نقطة الربط مع الخادم (معطلة حالياً وآمنة).
  Future<bool> _notifyBackend({
    required String message,
    String? locationLink,
  }) async {
    if (!isBackendConfigured) return false;
    // TODO (عضو الباك إند): نفّذ هنا إرسال طلب المساعدة. أفكار:
    //   - Supabase: insert في جدول help_requests {family_code, message, location, created_at}
    //     مع Realtime/Edge Function ترسل Push لأفراد العائلة.
    //   - Firebase: كتابة في Firestore + Cloud Function ترسل FCM.
    //   - لقطة الكاميرا: ارفع snapshotJpeg إلى Storage وأرسل رابطها مع الطلب
    //     (فعّل تشويش الوجوه قبل الرفع إن لزم حفاظاً على الخصوصية).
    //   - المفاتيح تأتي من AppConstants.familyBackendUrl / familyBackendKey (dart-define).
    return false;
  }
}
