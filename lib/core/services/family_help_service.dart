import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_contracts.dart';
import '../constants/app_constants.dart';
 
import '../../config/api_keys.dart';
import '../../features/family/data/family_remote_repository.dart';
import '../../features/family/data/services/live_help_call_service.dart';
import 'app_settings.dart';
import 'tts_haptic_service.dart';

// ---------------------------------------------------------------------------
// نتيجة طلب المساعدة المحلي (للتوافق مع واجهة FamilyCircleScreen)
// ---------------------------------------------------------------------------

/// نتيجة طلب المساعدة السريع (لعرضها في الواجهة).
enum QuickHelpOutcome { noMembers, sent, failed }

/// نتيجة عملية طلب المساعدة.
class QuickHelpResult {
  const QuickHelpResult(this.outcome, this.message);
  final QuickHelpOutcome outcome;
  final String message;
}

/// فرد من العائلة (تخزين محلي — اسم + هاتف).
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

/// خدمة العون العائلي — نسخة سحابية عبر **Firestore + OneSignal**
/// مع fallback محلي (SharedPreferences + SMS).
///
/// تفصل بين:
///   - **[FamilyRemoteRepository]**: منطق الشبكة (Firestore / OneSignal).
///   - **[FamilyHelpService]** (هنا): حالة الواجهة (ChangeNotifier + مؤقتات).
class FamilyHelpService extends ChangeNotifier {
  FamilyHelpService._();
  static final FamilyHelpService instance = FamilyHelpService._();

  final FamilyRemoteRepository _repo = FamilyRemoteRepository.instance;

  // ---------------------------------------------------------------------------
  // حالة محلية (SharedPreferences)
  // ---------------------------------------------------------------------------
  static const _kMembers = 'family_members';
  static const _kInvite = 'family_invite_code';
  static const _kJoined = 'family_joined_code';
  static const _kHelperName = 'family_helper_name';
  static const _kActiveFamilyId = 'family_active_id';
  static const _kUserRole = 'family_user_role';

  SharedPreferences? _prefs;
  List<FamilyMember> _members = <FamilyMember>[];
  String _inviteCode = '';
  String? _joinedCode;
  String _helperName = 'فرد العائلة';
  String _userRole = UserRole.blind.name;

  List<FamilyMember> get members => List.unmodifiable(_members);
  String get inviteCode => _inviteCode;
  String? get joinedCode => _joinedCode;
  String get helperName => _helperName;
  String get userRole => _userRole;

  // ---------------------------------------------------------------------------
  // حالة سحابية (Firestore)
  // ---------------------------------------------------------------------------
  String? _uid;
  String? _familyId;
  HelpRequestModel? _activeRequest;
  StreamSubscription<HelpRequestModel?>? _requestSub;
  Timer? _timeoutTimer;
  bool _isAvailable = true;
  bool _isLoading = false;
  bool _isJoiningCall = false;
  String? _lastError;
  LiveHelpCallService? _callService;
  Completer<void> _loadCompleter = Completer<void>();

  /// ينتظر اكتمال التهيئة الأولية لـ [load] (مفيد عند فتح التطبيق من إشعار Cold Start).
  Future<void> ensureLoaded() => _loadCompleter.future;

  /// خدمة البث المباشر (كاميرا خلفية + صوت ثنائي الاتجاه عبر Agora).
  LiveHelpCallService get callService => _callService ??= LiveHelpCallService();

  /// هل جارٍ تحميل بيانات العائلة؟
  bool get isLoading => _isLoading;

  /// آخر رسالة خطأ (إن وُجدت).
  String? get lastError => _lastError;

  /// معرّف المستخدم من Firebase Auth.
  String? get uid => _uid;

  /// معرّف العائلة في Firestore.
  String? get familyId => _familyId;

  /// طلب المساعدة النشط حالياً (إن وجد).
  HelpRequestModel? get activeRequest => _activeRequest;

  /// هل فرد العائلة متاح لاستقبال طلبات المساعدة؟
  bool get isAvailable => _isAvailable;

  /// هل الاتصال السحابي جاهز؟
  bool get isCloudReady => _uid != null;

  /// للتوافق مع الواجهة القديمة.
  bool get isBackendConfigured => isCloudReady;

  // ---------------------------------------------------------------------------
  // التحميل والتهيئة
  // ---------------------------------------------------------------------------

  /// يحمّل البيانات المحلية ويهيّئ الاتصال السحابي (إن وُجد [uid]).
  /// لا ينشئ عائلة سحابية تلقائياً عند التشغيل الأول حتى لا يتعارض مع انضمام المرافق.
  Future<void> load({String? uid}) async {
    _uid = uid ?? _uid;
    _isLoading = true;
    _lastError = null;
    if (_loadCompleter.isCompleted) {
      _loadCompleter = Completer<void>();
    }
    notifyListeners();

    // ---- تحميل محلي ----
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
      final savedFamilyId = _prefs!.getString(_kActiveFamilyId);
      if (savedFamilyId != null && savedFamilyId.trim().isNotEmpty) {
        _familyId = savedFamilyId.trim();
      }
      final savedRole = _prefs!.getString(_kUserRole);
      if (savedRole != null && savedRole.trim().isNotEmpty) {
        _userRole = savedRole.trim();
      }
      final savedHelperName = _prefs!.getString(_kHelperName);
      if (savedHelperName != null && savedHelperName.trim().isNotEmpty) {
        _helperName = savedHelperName.trim();
      }
      var code = _prefs!.getString(_kInvite);
      if (code == null || code.isEmpty) {
        code = _generateInviteCode();
        await _prefs!.setString(_kInvite, code);
      }
      _inviteCode = code;
    } catch (e) {
      debugPrint('FamilyHelpService.load (local) failed: $e');
      _lastError = 'تعذر تحميل بيانات العائلة المحلية.';
      _inviteCode = _inviteCode.isEmpty ? _generateInviteCode() : _inviteCode;
    }

    // ---- تهيئة سحابية (بدون إنشاء عائلة تلقائياً) ----
    if (_uid != null) {
      try {
        await _repo.registerUser(
          uid: _uid!,
          displayName: _helperName,
          role: _userRole == 'family_helper' ? UserRole.family : UserRole.blind,
        );
        final remoteAvail = await _repo.getUserAvailability(_uid!);
        if (remoteAvail != null) {
          _isAvailable = remoteAvail;
        }
        final remoteFamilyId = await _repo.getUserFamilyId(_uid!);
        if (remoteFamilyId != null && remoteFamilyId.isNotEmpty) {
          _familyId = remoteFamilyId;
          await _prefs?.setString(_kActiveFamilyId, remoteFamilyId);
        }
      } catch (e) {
        debugPrint('FamilyHelpService.load (cloud) failed: $e');
      }
    }

    _isLoading = false;
    if (!_loadCompleter.isCompleted) {
      _loadCompleter.complete();
    }
    notifyListeners();
  }

  /// ينشئ أو يجلب رمز الدعوة السحابي لعائلة الكفيف عند الطلب الفعلي فقط
  /// (مشاركة الرمز أو إرسال طلب مساعدة).
  Future<String> ensureCloudInviteCode() async {
    if (_uid == null) return _inviteCode;
    try {
      final cloudCode = await _repo.generateOrGetInviteCode(_uid!);
      _inviteCode = cloudCode;
      await _prefs?.setString(_kInvite, cloudCode);
      final remoteFamilyId = await _repo.getUserFamilyId(_uid!);
      if (remoteFamilyId != null && remoteFamilyId.isNotEmpty) {
        _familyId = remoteFamilyId;
        await _prefs?.setString(_kActiveFamilyId, remoteFamilyId);
      }
      notifyListeners();
      return cloudCode;
    } catch (e) {
      debugPrint('ensureCloudInviteCode failed: $e');
      return _inviteCode;
    }
  }

  // ---------------------------------------------------------------------------
  // حالة التوفر
  // ---------------------------------------------------------------------------

  /// تحديث الاسم الظاهر لفرد العائلة عند قبول طلب المساعدة.
  Future<void> setHelperName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    _helperName = trimmed;
    notifyListeners();
    try {
      await _prefs?.setString(_kHelperName, trimmed);
      if (_uid != null) {
        await _repo.registerUser(
          uid: _uid!,
          displayName: trimmed,
          role: UserRole.family,
        );
      }
    } catch (e) {
      debugPrint('setHelperName failed: $e');
    }
  }

  /// تحديث حالة التوفر (`isAvailable`) في `users/{uid}`.
  Future<void> setAvailability(bool available) async {
    _isAvailable = available;
    notifyListeners();
    if (_uid == null) return;
    try {
      await _repo.setAvailability(_uid!, available);
    } catch (e) {
      debugPrint('setAvailability failed: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // إدارة أفراد العائلة (محلي)
  // ---------------------------------------------------------------------------

  Future<void> addMember({required String name, required String phone}) async {
    final cleanName = name.trim();
    final cleanPhone = phone.trim();
    if (cleanName.isEmpty || cleanPhone.isEmpty) return;

    final member = FamilyMember(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      name: cleanName,
      phone: cleanPhone,
    );
    _members = [..._members, member];
    notifyListeners();
    await _saveMembers();
  }

  Future<void> removeMember(String id) async {
    _members = _members.where((m) => m.id != id).toList();
    notifyListeners();
    await _saveMembers();
  }

  Future<void> _saveMembers() async {
    try {
      await _prefs?.setString(
        _kMembers,
        jsonEncode(_members.map((m) => m.toJson()).toList()),
      );
    } catch (e) {
      debugPrint('_saveMembers failed: $e');
    }
  }

  String _generateInviteCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random.secure();
    return List.generate(6, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  // ---------------------------------------------------------------------------
  // رمز / رابط الدعوة العائلي
  // ---------------------------------------------------------------------------

  String buildInviteMessage() =>
      'أدعوك للانضمام إلى دائرة العون العائلي في تطبيق ${AppConstants.appName} لمساعدتي عند الحاجة. '
      'رمز الدعوة: $_inviteCode\n'
      'basira://family/join?code=$_inviteCode';

  Future<void> shareInvite() async {
    try {
      await ensureCloudInviteCode();
      await Share.share(buildInviteMessage());
    } catch (e) {
      debugPrint('shareInvite failed: $e');
    }
  }

  /// الانضمام إلى دائرة عائلة أخرى برمزها.
  Future<bool> joinWithCode(String code) async {
    final clean = code.trim().toUpperCase();
    if (clean.length < 4) return false;

    // محاولة سحابية أولاً
    if (_uid != null) {
      try {
        final ok = await _repo.joinFamilyByCode(clean, _uid!);
        if (ok) {
          _joinedCode = clean;
          _userRole = 'family_helper';
          _familyId = await _repo.getUserFamilyId(_uid!);
          _lastError = null;
          await _prefs?.setString(_kJoined, clean);
          await _prefs?.setString(_kUserRole, _userRole);
          if (_familyId != null && _familyId!.isNotEmpty) {
            await _prefs?.setString(_kActiveFamilyId, _familyId!);
          }
          notifyListeners();
          return true;
        }
        return false;
      } catch (e) {
        debugPrint('Cloud joinWithCode failed: $e');
        _lastError = 'تعذر الاتصال بالخادم للتحقق من رمز الدعوة.';
        notifyListeners();
        return false;
      }
    }

    // fallback محلي عند عدم وجود اتصال سحابي
    _joinedCode = clean;
    _userRole = 'family_helper';
    try {
      await _prefs?.setString(_kJoined, clean);
      await _prefs?.setString(_kUserRole, _userRole);
    } catch (_) {}
    notifyListeners();
    return true;
  }

  // ---------------------------------------------------------------------------
  // الاتصال المباشر (محلي)
  // ---------------------------------------------------------------------------

  String _sanitizePhone(String raw) =>
      raw.replaceAll(RegExp(r'[^\d+*#]'), '');

  Future<bool> callMember(FamilyMember member) async {
    try {
      final phone = _sanitizePhone(member.phone);
      if (phone.isEmpty) return false;
      return await launchUrl(
        Uri(scheme: 'tel', path: phone),
        mode: LaunchMode.externalApplication,
      );
    } catch (e) {
      debugPrint('callMember failed: $e');
      return false;
    }
  }

  Future<bool> messageMember(FamilyMember member, String body) async {
    try {
      final phone = _sanitizePhone(member.phone);
      if (phone.isEmpty) return false;
      return await launchUrl(
        Uri(
          scheme: 'sms',
          path: phone,
          queryParameters: <String, String>{'body': body},
        ),
        mode: LaunchMode.externalApplication,
      );
    } catch (e) {
      debugPrint('messageMember failed: $e');
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // طلب المساعدة (سحابي + fallback محلي)
  // ---------------------------------------------------------------------------

  /// طلب مساعدة سريع — يحاول عبر Firestore + OneSignal أولاً، ثم SMS محلياً.
  Future<QuickHelpResult> sendQuickHelp({FamilyMember? to}) async {
    if (_uid != null && _familyId == null) {
      await ensureCloudInviteCode();
    }

    if (_members.isEmpty && _familyId == null) {
      return const QuickHelpResult(
        QuickHelpOutcome.noMembers,
        'لا يوجد أفراد في دائرة العائلة. أضف فرداً أولاً.',
      );
    }

    // ---- محاولة سحابية ----
    if (_uid != null && _familyId != null) {
      try {
        // التحقق من وجود أفراد عائلة متاحين في الدائرة السحابية قبل إنشاء طلب عالق
        final targets = await _repo.getAvailableFamilyMemberUids(
          _familyId!,
          excludeUid: _uid,
        );

        if (targets.isEmpty) {
          if (_members.isNotEmpty) {
            return _sendLocalQuickHelp(to: to);
          }
          return const QuickHelpResult(
            QuickHelpOutcome.noMembers,
            'لا يوجد أفراد عائلة متاحون في الدائرة السحابية حالياً. '
            'شارك رمز الدعوة أو أضف رقم هاتف للاتصال المباشر.',
          );
        }

        final request = await _repo.createHelpRequest(
          blindUserId: _uid!,
          familyId: _familyId!,
        );
        _activeRequest = request;
        notifyListeners();

        final customMsg = AppSettings.instance.helpMessage;
        await _repo.sendPushNotification(
          targetExternalIds: targets,
          title: 'طلب مساعدة عاجل 🆘',
          message: to != null ? '$customMsg (موجه إلى ${to.name})' : customMsg,
          collapseId: request.requestId,
          requestId: request.requestId,
        );

        // الاستماع لتغييرات الحالة لحظياً
        _listenToRequest(request.requestId);

        // مؤقت 45 ثانية
        _startTimeoutTimer(request.requestId);

        return const QuickHelpResult(
          QuickHelpOutcome.sent,
          'تم إرسال طلب المساعدة. بانتظار استجابة أحد أفراد العائلة…',
        );
      } catch (e) {
        debugPrint('Cloud sendQuickHelp failed: $e');
        // fall through to local
      }
    }

    // ---- fallback محلي (SMS) ----
    return _sendLocalQuickHelp(to: to);
  }

  /// قبول طلب المساعدة (يُنفَّذ من جهاز فرد العائلة) — ذري عبر Transaction.
  Future<HelpRequestModel?> acceptHelpRequest(String requestId) async {
    if (_uid == null) return null;
    try {
      final result = await _repo.acceptHelpRequest(
        requestId: requestId,
        acceptorUid: _uid!,
        acceptorName: _helperName,
      );

      if (result != null && _familyId != null) {
        // إشعار بقية الأفراد بأن الطلب قُبل (نفس collapse_id يستبدل الإشعار)
        final others = await _repo.getAvailableFamilyMemberUids(
          _familyId!,
          excludeUid: _uid,
        );
        others.remove(result.acceptedByUserId);
        if (others.isNotEmpty) {
          await _repo.sendPushNotification(
            targetExternalIds: others,
            title: 'تم قبول الطلب',
            message:
                'تقدم ${result.acceptedByName} لمساعدة أحد أفراد العائلة.',
            collapseId: requestId,
            requestId: requestId,
            notificationType: 'help_accepted',
          );
        }
      }

      return result;
    } catch (e) {
      debugPrint('acceptHelpRequest failed: $e');
      return null;
    }
  }

  /// موافقة الكفيف على مشاركة الكاميرا (`accepted` → `blindApproved`).
  /// هذه هي نقطة الدخول الوحيدة لبدء بث الكفيف عبر Agora (محمية بـ `_isJoiningCall`).
  Future<void> approveCameraSharing(
    String requestId, {
    HelpRequestModel? request,
  }) async {
    if (_isJoiningCall) return;
    _isJoiningCall = true;
    try {
      await _repo.approveCameraSharing(requestId);
      final req = request ?? _activeRequest;
      if (req != null &&
          req.requestId == requestId &&
          (callService.currentState == CallConnectionState.idle ||
              callService.currentState == CallConnectionState.disconnected ||
              callService.currentState == CallConnectionState.failed)) {
        await callService.joinAsBlindUser(
          channelId: req.agoraChannelId,
          appId: ApiKeys.agoraAppId,
          requestId: req.requestId,
          helperName: req.acceptedByName,
        );
      }
    } catch (e) {
      debugPrint('approveCameraSharing failed: $e');
      rethrow;
    } finally {
      _isJoiningCall = false;
    }
  }

  /// انضمام فرد العائلة إلى جلسة البث المباشر لاستقبال فيديو الكفيف والتحدث معه.
  Future<void> joinAsHelperLiveCall(HelpRequestModel request) async {
    await callService.joinAsFamilyHelper(
      channelId: request.agoraChannelId,
      appId: ApiKeys.agoraAppId,
      requestId: request.requestId,
    );
  }

  /// إنهاء جلسة البث المباشر الحالية وتحرير موارد الكاميرا والصوت.
  Future<void> endLiveCall() async {
    await _callService?.leaveCall();
  }

  /// إلغاء الطلب الحالي.
  Future<void> cancelCurrentRequest() async {
    final req = _activeRequest;
    if (req == null) return;
    _timeoutTimer?.cancel();
    _requestSub?.cancel();
    await _callService?.leaveCall();
    try {
      await _repo.updateRequestStatus(
          req.requestId, HelpRequestStatus.cancelled);
    } catch (e) {
      debugPrint('cancelCurrentRequest failed: $e');
    }
    _activeRequest = null;
    notifyListeners();
  }

  // ---------------------------------------------------------------------------
  // استماع لحظي (Firestore Realtime)
  // ---------------------------------------------------------------------------

  void _listenToRequest(String requestId) {
    _requestSub?.cancel();
    _requestSub = _repo.streamHelpRequest(requestId).listen(
      (model) {
        if (model == null) return;
        _activeRequest = model;
        notifyListeners();

        if (model.status == HelpRequestStatus.accepted) {
          _timeoutTimer?.cancel();
          TtsHapticService.instance.feedback(
            'تقدم ${model.acceptedByName ?? 'أحد أفراد العائلة'} لمساعدتك. '
            'هل توافق على مشاركة الكاميرا؟',
            kind: HapticKind.success,
          );
        } else if (model.status == HelpRequestStatus.ended ||
            model.status == HelpRequestStatus.cancelled ||
            model.status == HelpRequestStatus.timeout) {
          final endedNormally = model.status == HelpRequestStatus.ended;
          _cleanup();
          notifyListeners();
          if (endedNormally) {
            TtsHapticService.instance.feedback(
              'انتهت جلسة المساعدة.',
              kind: HapticKind.tap,
            );
          }
        }
      },
      onError: (Object e) {
        debugPrint('Request stream error: $e');
      },
    );
  }

  void _startTimeoutTimer(String requestId) {
    _timeoutTimer?.cancel();
    _timeoutTimer = Timer(const Duration(seconds: 45), () async {
      if (_activeRequest?.requestId == requestId &&
          _activeRequest?.status == HelpRequestStatus.pending) {
        try {
          await _repo.updateRequestStatus(
              requestId, HelpRequestStatus.timeout);
        } catch (e) {
          debugPrint('Timeout update failed: $e');
        }
        _cleanup();
        notifyListeners();
      }
    });
  }

  void _cleanup() {
    _timeoutTimer?.cancel();
    _requestSub?.cancel();
    _activeRequest = null;
  }

  // ---------------------------------------------------------------------------
  // طلب المساعدة المحلي (SMS fallback)
  // ---------------------------------------------------------------------------

  Future<QuickHelpResult> _sendLocalQuickHelp({FamilyMember? to}) async {
    if (_members.isEmpty) {
      return const QuickHelpResult(
        QuickHelpOutcome.noMembers,
        'لا يوجد أفراد في دائرة العائلة. أضف فرداً أولاً.',
      );
    }
    final target = to ?? _members.first;

    final locationLink = await _tryGetLocationLink();
    final message = StringBuffer(AppSettings.instance.helpMessage);
    if (locationLink != null) {
      message.write(' موقعي الحالي: $locationLink');
    }

    final opened = await messageMember(target, message.toString());
    if (opened) {
      return QuickHelpResult(
        QuickHelpOutcome.sent,
        'جهّزت رسالة المساعدة إلى ${target.name}. '
        'اضغط إرسال، أو اتصل به مباشرة.',
      );
    }
    return const QuickHelpResult(
      QuickHelpOutcome.failed,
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

  @override
  void dispose() {
    _cleanup();
    _callService?.dispose();
    _callService = null;
    super.dispose();
  }
}
