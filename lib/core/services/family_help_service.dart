import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:geolocator/geolocator.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_contracts.dart';
import '../constants/app_constants.dart';
import '../../config/api_keys.dart';
import '../../features/family/data/family_formatters.dart';
import '../../features/family/data/family_remote_repository.dart';
import '../../features/family/data/services/fcm_call_notification_service.dart';
import '../../features/family/data/services/incoming_call_bridge.dart';
import '../../features/family/data/services/live_help_call_service.dart';
import 'app_settings.dart';
import 'offline_voice_command_service.dart';
import 'tts_haptic_service.dart';

// ---------------------------------------------------------------------------
// نتيجة طلب المساعدة المحلي (للتوافق مع واجهة FamilyCircleScreen)
// ---------------------------------------------------------------------------

/// تنبيه فوري لطلب مساعدة وارد على مستوى التطبيق بالكامل.
class IncomingHelpCallAlert {
  const IncomingHelpCallAlert({
    required this.request,
    required this.callerDisplayName,
  });

  final HelpRequestModel request;
  final String callerDisplayName;
}

/// نتيجة طلب المساعدة السريع (لعرضها في الواجهة).
enum QuickHelpOutcome { noMembers, sent, failed }

/// نتيجة عملية طلب المساعدة.
class QuickHelpResult {
  const QuickHelpResult(
    this.outcome,
    this.message, {
    this.sharedLocation,
    this.locationStatus,
  });
  final QuickHelpOutcome outcome;
  final String message;
  final SharedLocationModel? sharedLocation;
  final LocationAcquisitionStatus? locationStatus;
}

/// نتيجة حذف سجل واحد أو مسح سجل مكالمات العون بالكامل.
enum HistoryDeleteOutcome { deleted, protectedActive, empty, failed }

class HistoryDeleteResult {
  const HistoryDeleteResult(
    this.outcome,
    this.message, {
    this.deletedCount = 0,
    this.skippedActiveCount = 0,
  });

  final HistoryDeleteOutcome outcome;
  final String message;
  final int deletedCount;
  final int skippedActiveCount;

  bool get isSuccess => outcome == HistoryDeleteOutcome.deleted;
}

/// حالة الحصول على الموقع الجغرافي الحقيقي من الجهاز (GPS + الأذونات).
enum LocationAcquisitionStatus {
  success,
  serviceDisabled,
  permissionDenied,
  permissionPermanentlyDenied,
  failed,
}

/// نتيجة جلب الإحداثيات الحقيقية من خدمة الموقع على الجهاز.
class LocationAcquisitionResult {
  const LocationAcquisitionResult({
    required this.status,
    this.latitude,
    this.longitude,
    this.accuracy,
    this.address,
  });

  final LocationAcquisitionStatus status;
  final double? latitude;
  final double? longitude;
  final double? accuracy;
  final String? address;
}

/// فرد من العائلة (يدعم الأعضاء المتزامنين لحظياً عبر السحابة والأرقام المحفوظة محلياً).
class FamilyMember {
  const FamilyMember({
    required this.id,
    required this.name,
    required this.phone,
    this.isCloud = false,
    this.isAvailable = true,
    this.status = 'active',
  });

  final String id;
  final String name;
  final String phone;
  final bool isCloud;
  final bool isAvailable;
  final String status;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'phone': phone,
        'isCloud': isCloud,
        'isAvailable': isAvailable,
        'status': status,
      };

  factory FamilyMember.fromJson(Map<String, dynamic> json) => FamilyMember(
        id: json['id'] as String,
        name: json['name'] as String,
        phone: json['phone'] as String? ?? '',
        isCloud: json['isCloud'] as bool? ?? false,
        isAvailable: json['isAvailable'] as bool? ?? true,
        status: json['status'] as String? ?? 'active',
      );

  factory FamilyMember.fromCloud(CloudFamilyMember m) => FamilyMember(
        id: m.uid,
        name: m.displayName,
        phone: m.phone,
        isCloud: true,
        isAvailable: m.isAvailable,
        status: m.status,
      );
}

/// خدمة العون العائلي — نسخة سحابية عبر **Firestore + FCM**
/// مع fallback محلي (SharedPreferences + SMS) وتزامن لحظي لأعضاء الدائرة.
class FamilyHelpService extends ChangeNotifier {
  FamilyHelpService._();
  static final FamilyHelpService instance = FamilyHelpService._();

  FamilyRemoteRepository get _repo => FamilyRemoteRepository.instance;

  /// يتيح حقن خدمة مكالمة مخصصة أثناء اختبارات الوحدات والواجهات فقط.
  @visibleForTesting
  void setCallServiceForTesting(LiveHelpCallService? service) {
    _detachCallServiceRevisionListener();
    _callService = service;
    if (service != null) {
      _attachCallServiceRevisionListener(service);
    }
    _activeCallUiRevision.value++;
  }

  Future<LocationAcquisitionResult> Function()? _locationAcquisitionOverride;
  Future<SharedLocationModel> Function({
    required String familyId,
    required String senderUid,
    required String senderName,
    required double latitude,
    required double longitude,
    double? accuracy,
    String? address,
  })? _shareLocationOverride;
  Future<void> Function({
    required String familyId,
    required SharedLocationModel sharedLocation,
    FamilyMember? to,
  })? _locationPushOverride;
  Future<bool> Function(LocationAcquisitionStatus status)?
      _locationPermissionActionOverride;

  /// يتيح حقن مزود الموقع وكاتب Firestore للاختبارات دون الاعتماد على GPS حقيقي أو شبكة.
  @visibleForTesting
  void configureLocationTesting({
    String? uid,
    String? familyId,
    String? helperName,
    Future<LocationAcquisitionResult> Function()? locationAcquirer,
    Future<SharedLocationModel> Function({
      required String familyId,
      required String senderUid,
      required String senderName,
      required double latitude,
      required double longitude,
      double? accuracy,
      String? address,
    })? locationWriter,
    Future<void> Function({
      required String familyId,
      required SharedLocationModel sharedLocation,
      FamilyMember? to,
    })? pushDispatcher,
    Future<bool> Function(LocationAcquisitionStatus status)?
        locationPermissionAction,
  }) {
    _uid = uid;
    _familyId = familyId;
    if (helperName != null) {
      _helperName = helperName;
    }
    _locationAcquisitionOverride = locationAcquirer;
    _shareLocationOverride = locationWriter;
    _locationPushOverride = pushDispatcher;
    _locationPermissionActionOverride = locationPermissionAction;
  }

  @visibleForTesting
  void resetLocationTesting() {
    _locationAcquisitionOverride = null;
    _shareLocationOverride = null;
    _locationPushOverride = null;
    _locationPermissionActionOverride = null;
  }

  Future<void> Function(String requestId)? _deleteHistoryEntryOverride;
  Future<ClearHistoryResult> Function({
    required List<String> deletableIds,
    required int skippedActiveCount,
  })? _clearHistoryOverride;

  /// يتيح حقن دوال حذف السجل للاختبارات دون الحاجة لاتصال Firestore مباشر.
  @visibleForTesting
  void configureHistoryDeletionTesting({
    String? uid,
    String? familyId,
    Future<void> Function(String requestId)? deleteEntryHandler,
    Future<ClearHistoryResult> Function({
      required List<String> deletableIds,
      required int skippedActiveCount,
    })? clearHistoryHandler,
  }) {
    if (uid != null) _uid = uid;
    if (familyId != null) _familyId = familyId;
    _deleteHistoryEntryOverride = deleteEntryHandler;
    _clearHistoryOverride = clearHistoryHandler;
  }

  @visibleForTesting
  void resetHistoryDeletionTesting() {
    _deleteHistoryEntryOverride = null;
    _clearHistoryOverride = null;
  }

  /// يحذف سجل مكالمة عون واحد من Firestore مع منع حذف المكالمات الجارية أو قيد الانتظار.
  Future<HistoryDeleteResult> deleteHelpCallHistoryEntry(
    HelpRequestModel request, {
    DateTime? nowOverride,
  }) async {
    if (isHelpRequestActiveOrRinging(request, now: nowOverride)) {
      return const HistoryDeleteResult(
        HistoryDeleteOutcome.protectedActive,
        'لا يمكن حذف مكالمة جارية أو قيد الانتظار.',
        skippedActiveCount: 1,
      );
    }

    try {
      if (_deleteHistoryEntryOverride != null) {
        await _deleteHistoryEntryOverride!(request.requestId);
      } else {
        await _repo.deleteHelpCallHistoryEntry(
          request.requestId,
          nowOverride: nowOverride,
        );
      }
      if (_activeRequest?.requestId == request.requestId &&
          !isHelpRequestActiveOrRinging(_activeRequest!, now: nowOverride)) {
        _activeRequest = null;
        notifyListeners();
      }
      return const HistoryDeleteResult(
        HistoryDeleteOutcome.deleted,
        'تم حذف سجل المكالمة بنجاح.',
        deletedCount: 1,
      );
    } on ActiveCallDeletionException catch (e) {
      return HistoryDeleteResult(
        HistoryDeleteOutcome.protectedActive,
        e.message,
        skippedActiveCount: 1,
      );
    } catch (e) {
      debugPrint('deleteHelpCallHistoryEntry failed: $e');
      return const HistoryDeleteResult(
        HistoryDeleteOutcome.failed,
        'تعذر حذف سجل المكالمة حالياً. تحقق من الاتصال بالإنترنت وحاول مرة أخرى.',
      );
    }
  }

  /// يمسح جميع سجلات مكالمات العون المنتهية/الملغية/الفائتة/المرفوضة من Firestore
  /// دون المساس بأي مكالمة جارية أو قيد الانتظار.
  Future<HistoryDeleteResult> clearHelpCallHistory(
    List<HelpRequestModel> records, {
    String? familyIdOverride,
    String? uidOverride,
    DateTime? nowOverride,
  }) async {
    final deletable = records
        .where((r) => canDeleteHelpCallHistoryEntry(r, now: nowOverride))
        .toList();
    final protectedCount = records.length - deletable.length;

    if (records.isEmpty) {
      return const HistoryDeleteResult(
        HistoryDeleteOutcome.empty,
        'لا توجد سجلات لحذفها.',
      );
    }

    if (deletable.isEmpty && protectedCount > 0) {
      return HistoryDeleteResult(
        HistoryDeleteOutcome.protectedActive,
        'لا يمكن مسح المكالمات الجارية أو قيد الانتظار.',
        skippedActiveCount: protectedCount,
      );
    }

    final effectiveFamilyId = (familyIdOverride ?? _familyId)?.trim() ?? '';
    final effectiveUid = (uidOverride ?? _uid)?.trim() ?? '';

    try {
      final ClearHistoryResult res;
      if (_clearHistoryOverride != null) {
        res = await _clearHistoryOverride!(
          deletableIds: deletable.map((r) => r.requestId).toList(),
          skippedActiveCount: protectedCount,
        );
      } else {
        if (effectiveFamilyId.isEmpty && effectiveUid.isEmpty) {
          return const HistoryDeleteResult(
            HistoryDeleteOutcome.failed,
            'تعذر مسح السجل لعدم توفر معرّف الحساب أو العائلة.',
          );
        }
        res = await _repo.clearHelpCallHistory(
          familyId: effectiveFamilyId.isNotEmpty ? effectiveFamilyId : null,
          uid: effectiveUid.isNotEmpty ? effectiveUid : null,
          nowOverride: nowOverride,
        );
      }

      if (res.deletedCount == 0 && res.skippedActiveCount > 0) {
        return HistoryDeleteResult(
          HistoryDeleteOutcome.protectedActive,
          'لا يمكن مسح المكالمات الجارية أو قيد الانتظار.',
          skippedActiveCount: res.skippedActiveCount,
        );
      }

      if (_activeRequest != null &&
          !isHelpRequestActiveOrRinging(_activeRequest!, now: nowOverride)) {
        _activeRequest = null;
        notifyListeners();
      }

      final msg = res.skippedActiveCount > 0
          ? 'تم مسح سجلات مكالمات العون السابقة بنجاح، مع الإبقاء على المكالمات الجارية.'
          : 'تم مسح جميع سجلات مكالمات العون بنجاح.';

      return HistoryDeleteResult(
        HistoryDeleteOutcome.deleted,
        msg,
        deletedCount: res.deletedCount,
        skippedActiveCount: res.skippedActiveCount,
      );
    } catch (e) {
      debugPrint('clearHelpCallHistory failed: $e');
      return const HistoryDeleteResult(
        HistoryDeleteOutcome.failed,
        'تعذر مسح سجل مكالمات العون حالياً. تحقق من الاتصال بالإنترنت وحاول مرة أخرى.',
      );
    }
  }

  // ---------------------------------------------------------------------------
  // تطبيع رمز الدعوة (إزالة المسافات + أحرف كبيرة + تحويل الأرقام العربية ٠-٩ إلى 0-9)
  // ---------------------------------------------------------------------------
  static String normalizeInviteCode(String raw) {
    final buffer = StringBuffer();
    for (final rune in raw.trim().runes) {
      if (rune >= 0x0660 && rune <= 0x0669) {
        // الأرقام العربية الهندية ٠-٩
        buffer.writeCharCode(0x30 + (rune - 0x0660));
      } else if (rune >= 0x06F0 && rune <= 0x06F9) {
        // الأرقام الفارسية/الأردية ۰-۹
        buffer.writeCharCode(0x30 + (rune - 0x06F0));
      } else {
        final ch = String.fromCharCode(rune);
        if (ch != ' ' && ch != '-' && ch != '–' && ch != '—') {
          buffer.write(ch);
        }
      }
    }
    return buffer.toString().toUpperCase();
  }

  // ---------------------------------------------------------------------------
  // حالة محلية (SharedPreferences)
  // ---------------------------------------------------------------------------
  static const _kMembers = 'family_members';
  static const _kCloudMembersCache = 'family_cloud_members_cache';
  static const _kInvite = 'family_invite_code';
  static const _kJoined = 'family_joined_code';
  static const _kHelperName = 'family_helper_name';
  static const _kActiveFamilyId = 'family_active_id';
  static const _kUserRole = 'family_user_role';
  static const _kIsAvailable = 'family_helper_is_available';
  static const _kLinkedFamilyName = 'family_linked_owner_name';

  SharedPreferences? _prefs;
  List<FamilyMember> _localMembers = <FamilyMember>[];
  List<FamilyMember> _cloudMembers = <FamilyMember>[];
  final Set<String> _knownCloudMemberIds = <String>{};
  bool _initialCloudSyncDone = false;
  String _inviteCode = '';
  String? _joinedCode;
  String _helperName = 'فرد العائلة';
  String _userRole = UserRole.blind.name;
  String? _linkedFamilyName;

  Future<JoinFamilyResult> Function(
    String normalizedCode,
    String uid, {
    String? displayName,
  })? _joinFamilyByCodeOverride;
  Future<Map<String, dynamic>?> Function(String uid)? _getUserProfileOverride;
  Future<void> Function({
    required String uid,
    required String role,
    String? familyId,
    String? displayName,
    bool? isAvailable,
    String? linkedFamilyName,
  })? _persistHelperProfileOverride;
  Future<String?> Function(String uid, {bool preferJoinedFamily})?
      _getUserFamilyIdOverride;

  /// هل هذا الجهاز مرتبط فعلياً كفرد عائلة/مساعد بدائرة عائلية محفوظة؟
  bool get isLinkedFamilyHelper =>
      _userRole == 'family_helper' &&
      _familyId != null &&
      _familyId!.trim().isNotEmpty;

  /// اسم صاحب العائلة المرتبط بها فرد العائلة (إن وُجد).
  String? get linkedFamilyName => _linkedFamilyName;

  /// يتيح حقن بدائل Firestore لاختبار حفظ واستعادة حالة فرد العائلة دون شبكة حقيقية.
  @visibleForTesting
  void configureHelperPersistenceTesting({
    String? uid,
    Future<JoinFamilyResult> Function(
      String normalizedCode,
      String uid, {
      String? displayName,
    })? joinFamilyByCode,
    Future<Map<String, dynamic>?> Function(String uid)? getUserProfile,
    Future<void> Function({
      required String uid,
      required String role,
      String? familyId,
      String? displayName,
      bool? isAvailable,
      String? linkedFamilyName,
    })? persistHelperProfile,
    Future<String?> Function(String uid, {bool preferJoinedFamily})?
        getUserFamilyId,
  }) {
    if (uid != null) _uid = uid;
    _joinFamilyByCodeOverride = joinFamilyByCode;
    _getUserProfileOverride = getUserProfile;
    _persistHelperProfileOverride = persistHelperProfile;
    _getUserFamilyIdOverride = getUserFamilyId;
  }

  /// يحاكي إعادة تشغيل التطبيق بمسح الحالة في الذاكرة فقط مع إبقاء `SharedPreferences`.
  @visibleForTesting
  void resetMemoryStateForRestartTesting() {
    _globalIncomingRequestsSub?.cancel();
    _globalIncomingRequestsSub = null;
    _membersSub?.cancel();
    _membersSub = null;
    _subscribedFamilyId = null;
    _incomingSubscribedFamilyId = null;
    _prefs = null;
    _localMembers = <FamilyMember>[];
    _cloudMembers = <FamilyMember>[];
    _knownCloudMemberIds.clear();
    _initialCloudSyncDone = false;
    _inviteCode = '';
    _joinedCode = null;
    _helperName = 'فرد العائلة';
    _userRole = UserRole.blind.name;
    _linkedFamilyName = null;
    _uid = null;
    _familyId = null;
    _isAvailable = true;
    _lastError = null;
    _loadCompleter = Completer<void>();
    notifyListeners();
  }

  @visibleForTesting
  void resetHelperPersistenceTesting() {
    _joinFamilyByCodeOverride = null;
    _getUserProfileOverride = null;
    _persistHelperProfileOverride = null;
    _getUserFamilyIdOverride = null;
  }

  /// القائمة الموحّدة لأفراد الدائرة (الأعضاء السحابيون المتزامنون لحظياً + الجهات المحلية).
  List<FamilyMember> get members {
    final seen = <String>{};
    final combined = <FamilyMember>[];
    for (final m in _cloudMembers) {
      if (seen.add(m.id)) combined.add(m);
    }
    for (final m in _localMembers) {
      if (seen.add(m.id)) combined.add(m);
    }
    return List.unmodifiable(combined);
  }

  List<FamilyMember> get cloudMembers => List.unmodifiable(_cloudMembers);
  List<FamilyMember> get localMembers => List.unmodifiable(_localMembers);
  String get inviteCode => _inviteCode;
  String? get joinedCode => _joinedCode;
  String get helperName => _helperName;
  String get userRole => _userRole;

  // ---------------------------------------------------------------------------
  // حالة سحابية (Firestore)
  // ---------------------------------------------------------------------------
  String? _uid;
  String? _familyId;
  String? _subscribedFamilyId;
  HelpRequestModel? _activeRequest;
  StreamSubscription<HelpRequestModel?>? _requestSub;
  StreamSubscription<List<CloudFamilyMember>>? _membersSub;
  StreamSubscription<List<HelpRequestModel>>? _globalIncomingRequestsSub;
  String? _incomingSubscribedFamilyId;
  List<HelpRequestModel> _latestFamilyRequests = const <HelpRequestModel>[];
  final Set<String> _handledIncomingRequestIds = <String>{};
  String? _openIncomingSheetRequestId;
  IncomingHelpCallAlert? _pendingIncomingCallAlert;
  final StreamController<IncomingHelpCallAlert> _incomingHelpCallsController =
      StreamController<IncomingHelpCallAlert>.broadcast();
  final StreamController<HelpRequestModel> _incomingRequestUpdatesController =
      StreamController<HelpRequestModel>.broadcast();
  final ValueNotifier<int> _activeCallUiRevision = ValueNotifier<int>(0);
  VoidCallback? _callServiceRevisionListener;
  LiveHelpCallService? _observedCallService;
  Stream<List<HelpRequestModel>> Function(String familyId)?
      _incomingRequestsStreamOverride;
  DateTime Function()? _incomingNowProvider;
  Timer? _timeoutTimer;
  bool _isAvailable = true;
  bool _isLoading = false;
  bool _isJoiningCall = false;
  String? _lastError;
  LiveHelpCallService? _callService;
  Completer<void> _loadCompleter = Completer<void>();

  /// ينتظر اكتمال التهيئة الأولية لـ [load] (مفيد عند فتح التطبيق من إشعار Cold Start).
  Future<void> ensureLoaded() => _loadCompleter.future;

  /// بث فوري لطلبات المساعدة الواردة على مستوى التطبيق بالكامل (مهما كانت الشاشة المفتوحة).
  Stream<IncomingHelpCallAlert> get incomingHelpCalls =>
      _incomingHelpCallsController.stream;

  /// بث تحديثات حالة طلبات العون الواردة (إلغاء / انتهاء / قبول من مساعد آخر) لإغلاق التنبيه فوراً.
  Stream<HelpRequestModel> get incomingRequestUpdates =>
      _incomingRequestUpdatesController.stream;

  /// مؤشر تفاعلي يبث تغيّرات المكالمة النشطة أو ظهور شاشتها لتحديث الزر العائم العام فوراً.
  ValueListenable<int> get activeCallUiRevision => _activeCallUiRevision;

  bool get isGlobalIncomingCallListenerActive =>
      _globalIncomingRequestsSub != null;

  bool get hasActiveCall => _callService?.hasActiveCall ?? false;

  bool get shouldShowFloatingCallButton =>
      _callService?.shouldShowFloatingReturnButton ?? false;

  ActiveCallMetadata? get activeCallMetadata =>
      _callService?.activeCallMetadata;

  bool _uiRevisionBumpScheduled = false;

  void _notifyActiveCallUiRevision() {
    try {
      final scheduler = SchedulerBinding.instance;
      if (scheduler.schedulerPhase == SchedulerPhase.persistentCallbacks ||
          scheduler.schedulerPhase == SchedulerPhase.midFrameMicrotasks) {
        if (_uiRevisionBumpScheduled) return;
        _uiRevisionBumpScheduled = true;
        scheduler.addPostFrameCallback((_) {
          _uiRevisionBumpScheduled = false;
          _activeCallUiRevision.value++;
        });
        return;
      }
    } catch (_) {
      // الاختبارات غير الرسومية بدون SchedulerBinding تُحدّث القيمة مباشرةً.
    }
    _activeCallUiRevision.value++;
  }

  void _attachCallServiceRevisionListener(LiveHelpCallService service) {
    if (identical(_observedCallService, service)) return;
    _detachCallServiceRevisionListener();
    _observedCallService = service;
    void listener() {
      _notifyActiveCallUiRevision();
    }
    _callServiceRevisionListener = listener;
    service.uiRevision.addListener(listener);
  }

  void _detachCallServiceRevisionListener() {
    final prev = _observedCallService;
    final listener = _callServiceRevisionListener;
    _observedCallService = null;
    _callServiceRevisionListener = null;
    if (prev != null && listener != null) {
      try {
        prev.uiRevision.removeListener(listener);
      } catch (_) {}
    }
  }

  /// هل نافذة استلام المكالمة [IncomingHelpRequestSheet] مفتوحة حالياً؟
  bool get isIncomingSheetOpen => _openIncomingSheetRequestId != null;

  /// هل توجد مكالمة طوارئ مرئية/صوتية نشطة أو نداء عون وارد يرن حالياً؟
  ///
  /// يُستخدم في حارس دورة حياة التطبيق لضمان عدم قطع مكالمات الطوارئ أو إسكات رنينها
  /// عند تصغير التطبيق إلى الخلفية.
  bool get hasActiveEmergencyCallOrRing {
    if (isIncomingSheetOpen) return true;
    final callState = _callService?.currentState ?? CallConnectionState.idle;
    if (callState == CallConnectionState.waitingApproval ||
        callState == CallConnectionState.connecting ||
        callState == CallConnectionState.connected ||
        callState == CallConnectionState.reconnecting) {
      return true;
    }
    if (IncomingCallBridge.instance.isNavigatingToCall ||
        (IncomingCallBridge.instance.activeCallChannel?.isNotEmpty ?? false)) {
      return true;
    }
    return false;
  }

  /// هل نافذة استلام المكالمة مفتوحة حالياً لهذا الطلب تحديداً؟
  bool isIncomingRequestSheetOpen(String requestId) =>
      requestId.trim().isNotEmpty &&
      _openIncomingSheetRequestId == requestId.trim();

  /// هل سبق فتح/معالجة هذا الطلب تلقائياً؟
  bool hasAutoHandledIncomingRequest(String requestId) =>
      _handledIncomingRequestIds.contains(requestId.trim());

  /// يسجّل الطلب كمُعالَج تلقائياً لمنع التكرار بين المستمع العالمي ولوحة فرد العائلة وFCM.
  bool tryMarkIncomingRequestAutoHandled(String requestId) {
    final clean = requestId.trim();
    if (clean.isEmpty) return false;
    if (_openIncomingSheetRequestId == clean) return false;
    return _handledIncomingRequestIds.add(clean);
  }

  /// يحجز قفل عرض [IncomingHelpRequestSheet] لمنع فتح النافذة مرتين لنفس الطلب أو تداخل نافذتين.
  bool tryAcquireIncomingSheetLock(String requestId) {
    final clean = requestId.trim();
    if (clean.isEmpty) return true;
    if (_openIncomingSheetRequestId != null) {
      debugPrint(
        '[IncomingCall] Suppressed duplicate sheet for $clean '
        '(already open: $_openIncomingSheetRequestId)',
      );
      return false;
    }
    _openIncomingSheetRequestId = clean;
    _handledIncomingRequestIds.add(clean);
    return true;
  }

  /// يحرّر قفل عرض [IncomingHelpRequestSheet] فور إغلاقها.
  void releaseIncomingSheetLock(String requestId) {
    final clean = requestId.trim();
    if (clean.isEmpty || _openIncomingSheetRequestId == clean) {
      _openIncomingSheetRequestId = null;
    }
  }

  /// يستهلك أي تنبيه مكالمة وارد وصل قبل جهوزية الـ Navigator.
  IncomingHelpCallAlert? takePendingIncomingCallAlert() {
    final pending = _pendingIncomingCallAlert;
    _pendingIncomingCallAlert = null;
    return pending;
  }

  /// يخزّن تنبيه مكالمة وارد مؤقتاً لحين جهوزية الـ Navigator.
  void bufferPendingIncomingCallAlert(IncomingHelpCallAlert alert) {
    _pendingIncomingCallAlert = alert;
  }

  /// يفعّل الاستماع العالمي اللحظي لطلبات المساعدة الواردة للعائلة النشطة عند توفر المستخدم.
  void startGlobalIncomingCallListener({bool force = false}) {
    final fid = _familyId?.trim();
    if (!_isAvailable || _uid == null || fid == null || fid.isEmpty) {
      stopGlobalIncomingCallListener();
      return;
    }
    _subscribeToGlobalIncomingCalls(fid, force: force);
  }

  /// يفصل المستمع العالمي لطلبات العون الواردة بأمان (عند إطفاء «متاح للمساعدة» أو تسجيل الخروج).
  void stopGlobalIncomingCallListener() {
    _globalIncomingRequestsSub?.cancel();
    _globalIncomingRequestsSub = null;
    _incomingSubscribedFamilyId = null;
    _pendingIncomingCallAlert = null;
  }

  /// يعالج تغيّر حالة المصادقة (تسجيل دخول جديد أو تسجيل خروج) لربط/فصل المستمع العالمي تلقائياً
  /// مع الحفاظ التام على بيانات ربط فرد العائلة المحفوظة محلياً عند انقطاع الشبكة.
  void handleAuthUserChanged(String? nextUid) {
    final cleanUid = nextUid?.trim();
    if (cleanUid == null || cleanUid.isEmpty) {
      stopGlobalIncomingCallListener();
      _membersSub?.cancel();
      _membersSub = null;
      _subscribedFamilyId = null;
      _uid = null;
      _handledIncomingRequestIds.clear();
      notifyListeners();
      return;
    }
    if (cleanUid != _uid) {
      unawaited(syncWithCloud(uid: cleanUid));
    } else if (_isAvailable && _familyId != null && _familyId!.isNotEmpty) {
      startGlobalIncomingCallListener();
    }
  }

  /// يتيح حقن بث الطلبات الواردة ومزوّد الوقت لاختبارات المستمع العالمي وإزالة التكرار.
  @visibleForTesting
  void configureGlobalIncomingCallTesting({
    String? uid,
    String? familyId,
    bool isAvailable = true,
    Stream<List<HelpRequestModel>> Function(String familyId)?
        incomingRequestsStream,
    DateTime Function()? nowProvider,
    List<FamilyMember>? cloudMembers,
    List<FamilyMember>? localMembers,
  }) {
    _globalIncomingRequestsSub?.cancel();
    _globalIncomingRequestsSub = null;
    _incomingSubscribedFamilyId = null;
    _latestFamilyRequests = const <HelpRequestModel>[];
    _handledIncomingRequestIds.clear();
    _openIncomingSheetRequestId = null;
    _pendingIncomingCallAlert = null;

    _uid = uid;
    _familyId = familyId;
    _isAvailable = isAvailable;
    _incomingRequestsStreamOverride = incomingRequestsStream;
    _incomingNowProvider = nowProvider;
    if (cloudMembers != null) {
      _cloudMembers = List<FamilyMember>.from(cloudMembers);
    }
    if (localMembers != null) {
      _localMembers = List<FamilyMember>.from(localMembers);
    }

    if (_isAvailable &&
        _uid != null &&
        _familyId != null &&
        _familyId!.isNotEmpty) {
      _subscribeToGlobalIncomingCalls(_familyId!, force: true);
    }
    notifyListeners();
  }

  @visibleForTesting
  void resetGlobalIncomingCallTesting() {
    _globalIncomingRequestsSub?.cancel();
    _globalIncomingRequestsSub = null;
    _incomingSubscribedFamilyId = null;
    _latestFamilyRequests = const <HelpRequestModel>[];
    _handledIncomingRequestIds.clear();
    _openIncomingSheetRequestId = null;
    _pendingIncomingCallAlert = null;
    _incomingRequestsStreamOverride = null;
    _incomingNowProvider = null;
    _cloudMembers = <FamilyMember>[];
    _localMembers = <FamilyMember>[];
    _uid = null;
    _familyId = null;
    _isAvailable = true;
    notifyListeners();
  }

  /// يتيح حقن قائمة أعضاء محليين وسحابيين لاختبارات واجهة دائرة العون العائلي.
  @visibleForTesting
  void setMembersForTesting({
    List<FamilyMember> cloudMembers = const <FamilyMember>[],
    List<FamilyMember> localMembers = const <FamilyMember>[],
    String? inviteCode,
  }) {
    _cloudMembers = List<FamilyMember>.from(cloudMembers);
    _localMembers = List<FamilyMember>.from(localMembers);
    if (inviteCode != null) {
      _inviteCode = inviteCode;
    }
    notifyListeners();
  }

  /// خدمة البث المباشر (كاميرا خلفية + صوت ثنائي الاتجاه عبر Agora).
  LiveHelpCallService get callService {
    final existing = _callService;
    if (existing != null) {
      _attachCallServiceRevisionListener(existing);
      return existing;
    }
    final created = LiveHelpCallService();
    _callService = created;
    _attachCallServiceRevisionListener(created);
    return created;
  }

  bool get isLoading => _isLoading;
  String? get lastError => _lastError;
  String? get uid => _uid;
  String? get familyId => _familyId;
  HelpRequestModel? get activeRequest => _activeRequest;
  bool get isAvailable => _isAvailable;
  bool get isCloudReady => _uid != null;
  bool get isBackendConfigured => isCloudReady;

  // ---------------------------------------------------------------------------
  // التحميل والتهيئة (محلي فوري بدون شبكة + مزامنة سحابية آمنة بالخلفية)
  // ---------------------------------------------------------------------------

  Future<void> _persistHelperStateLocally() async {
    try {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      await prefs.setString(_kUserRole, _userRole);
      await prefs.setString(_kHelperName, _helperName);
      await prefs.setBool(_kIsAvailable, _isAvailable);
      if (_familyId != null && _familyId!.trim().isNotEmpty) {
        await prefs.setString(_kActiveFamilyId, _familyId!.trim());
      }
      if (_joinedCode != null && _joinedCode!.trim().isNotEmpty) {
        await prefs.setString(_kJoined, _joinedCode!.trim());
      }
      if (_linkedFamilyName != null && _linkedFamilyName!.trim().isNotEmpty) {
        await prefs.setString(_kLinkedFamilyName, _linkedFamilyName!.trim());
      }
      if (_cloudMembers.isNotEmpty) {
        await prefs.setString(
          _kCloudMembersCache,
          jsonEncode(_cloudMembers.map((m) => m.toJson()).toList()),
        );
      }
    } catch (e) {
      debugPrint('FamilyHelpService._persistHelperStateLocally failed: $e');
    }
  }

  /// يحمّل كامل حالة العائلة وفرد العائلة فوراً من `SharedPreferences` بدون أي اتصال بالإنترنت.
  ///
  /// لا يمسح أبداً `familyId` أو `role` صالحين محفوظين محلياً، ويُنهي [_loadCompleter] فوراً
  /// لضمان إقلاع فوري وخالٍ من التجميد في وضع الطيران أو انقطاع الشبكة.
  Future<void> loadLocalOnly() async {
    try {
      _prefs = await SharedPreferences.getInstance();
      final raw = _prefs!.getString(_kMembers);
      if (raw != null && raw.isNotEmpty) {
        final list = jsonDecode(raw) as List<dynamic>;
        _localMembers = list
            .map((e) => FamilyMember.fromJson(e as Map<String, dynamic>))
            .toList();
      }
      final rawCloud = _prefs!.getString(_kCloudMembersCache);
      if (rawCloud != null && rawCloud.isNotEmpty && _cloudMembers.isEmpty) {
        final list = jsonDecode(rawCloud) as List<dynamic>;
        _cloudMembers = list
            .map((e) => FamilyMember.fromJson(e as Map<String, dynamic>))
            .toList();
        _knownCloudMemberIds
          ..clear()
          ..addAll(_cloudMembers.map((m) => m.id));
      }
      final savedJoined = _prefs!.getString(_kJoined)?.trim();
      if (savedJoined != null && savedJoined.isNotEmpty) {
        _joinedCode = savedJoined;
      }
      final savedFamilyId = _prefs!.getString(_kActiveFamilyId)?.trim();
      if (savedFamilyId != null && savedFamilyId.isNotEmpty) {
        _familyId = savedFamilyId;
      }
      final savedRole = _prefs!.getString(_kUserRole)?.trim();
      if (savedRole != null && savedRole.isNotEmpty) {
        _userRole = savedRole;
      }
      final savedHelperName = _prefs!.getString(_kHelperName)?.trim();
      if (savedHelperName != null && savedHelperName.isNotEmpty) {
        _helperName = savedHelperName;
      }
      final savedAvailable = _prefs!.getBool(_kIsAvailable);
      if (savedAvailable != null) {
        _isAvailable = savedAvailable;
      }
      final savedLinkedName = _prefs!.getString(_kLinkedFamilyName)?.trim();
      if (savedLinkedName != null && savedLinkedName.isNotEmpty) {
        _linkedFamilyName = savedLinkedName;
      }
      var code = _prefs!.getString(_kInvite);
      if (code == null || code.isEmpty) {
        code = _generateInviteCode();
        await _prefs!.setString(_kInvite, code);
      }
      _inviteCode = normalizeInviteCode(code);
    } catch (e) {
      debugPrint('FamilyHelpService.loadLocalOnly failed: $e');
      _lastError = 'تعذر تحميل بيانات العائلة المحلية.';
      _inviteCode = _inviteCode.isEmpty ? _generateInviteCode() : _inviteCode;
    }

    _isLoading = false;
    if (!_loadCompleter.isCompleted) {
      _loadCompleter.complete();
    }
    notifyListeners();
  }

  /// مزامنة سحابية آمنة مع Firestore (لا تحجب الإقلاع، ولا تكتب أبداً فوق `familyId` أو `role`
  /// صالحين محفوظين محلياً بقيم `null` أو فارغة أو مستند جزئي عند انقطاع الإنترنت).
  Future<void> syncWithCloud({String? uid}) async {
    final cleanUid = (uid ?? _uid)?.trim();
    if (cleanUid == null || cleanUid.isEmpty) return;
    _uid = cleanUid;

    // ضمان تحميل الحالة المحلية أولاً حتى لا نخسر أي رابط محفوظ قبل المزامنة السحابية.
    if (_prefs == null) {
      await loadLocalOnly();
    }

    final hadLocalHelperLink = isLinkedFamilyHelper;
    final preservedFamilyId = _familyId?.trim();

    try {
      // 1) مزامنة بياناتنا المحلية نحو Firestore باستخدام SetOptions(merge: true)
      if (_persistHelperProfileOverride != null) {
        await _persistHelperProfileOverride!(
          uid: cleanUid,
          role: _userRole,
          familyId: _familyId,
          displayName: _helperName,
          isAvailable: _isAvailable,
          linkedFamilyName: _linkedFamilyName,
        );
      } else if (hadLocalHelperLink) {
        await _repo.persistHelperProfile(
          uid: cleanUid,
          role: 'family_helper',
          familyId: preservedFamilyId,
          displayName: _helperName,
          isAvailable: _isAvailable,
          linkedFamilyName: _linkedFamilyName,
        );
      } else {
        await _repo.registerUser(
          uid: cleanUid,
          displayName: _helperName,
          role: _userRole == 'family_helper' ? UserRole.family : UserRole.blind,
          roleOverride: _userRole,
          activeFamilyId: preservedFamilyId,
          isAvailable: _isAvailable,
          linkedFamilyName: _linkedFamilyName,
        );
      }

      unawaited(
        FcmCallNotificationService.instance.syncFcmTokenForUser(
          cleanUid,
          familyId: _familyId,
        ),
      );

      // 2) قراءة مستند users/{uid} بمهلة قصيرة ودمج الحقول غير الفارغة فقط
      final Map<String, dynamic>? remoteProfile = _getUserProfileOverride != null
          ? await _getUserProfileOverride!(cleanUid)
          : await _repo.getUserProfile(cleanUid);

      if (remoteProfile != null) {
        final remoteRoleRaw = (remoteProfile['role'] as String?)?.trim() ?? '';
        final remoteRole = remoteRoleRaw == UserRole.family.name
            ? 'family_helper'
            : remoteRoleRaw;
        final remoteFamily =
            (remoteProfile['activeFamilyId'] as String?)?.trim().isNotEmpty ==
                    true
                ? (remoteProfile['activeFamilyId'] as String).trim()
                : ((remoteProfile['familyId'] as String?)?.trim() ?? '');
        final remoteAvail = remoteProfile['isAvailable'] as bool?;
        final remoteName = (remoteProfile['displayName'] as String?)?.trim();
        final remoteLinkedName =
            (remoteProfile['linkedFamilyName'] as String?)?.trim();

        // لا نستبدل أبداً دور family_helper المحفوظ محلياً بـ blind أو فارغ.
        if (remoteRole == 'family_helper') {
          _userRole = 'family_helper';
        } else if (!hadLocalHelperLink && remoteRole.isNotEmpty) {
          _userRole = remoteRole;
        }

        // لا نستبدل أبداً familyId الصالح بـ null أو فارغ أو عائلة فارغة.
        if (remoteFamily.isNotEmpty &&
            (!hadLocalHelperLink ||
                preservedFamilyId == null ||
                preservedFamilyId.isEmpty)) {
          _familyId = remoteFamily;
        }

        if (remoteAvail != null && _prefs?.getBool(_kIsAvailable) == null) {
          _isAvailable = remoteAvail;
        }
        if (remoteName != null &&
            remoteName.isNotEmpty &&
            (_helperName == 'فرد العائلة' || _helperName.trim().isEmpty)) {
          _helperName = remoteName;
        }
        if (remoteLinkedName != null && remoteLinkedName.isNotEmpty) {
          _linkedFamilyName = remoteLinkedName;
        }
      }

      // 3) إذا لم يكن لدينا familyId بعد، نبحث عنه سحابياً دون إجبار المساعد على عائلة كفيف فارغة.
      if (_familyId == null || _familyId!.trim().isEmpty) {
        final remoteFamilyId = _getUserFamilyIdOverride != null
            ? await _getUserFamilyIdOverride!(
                cleanUid,
                preferJoinedFamily: _userRole == 'family_helper',
              )
            : await _repo.getUserFamilyId(
                cleanUid,
                preferJoinedFamily: _userRole == 'family_helper',
              );
        if (remoteFamilyId != null && remoteFamilyId.trim().isNotEmpty) {
          _familyId = remoteFamilyId.trim();
        }
      }

      if (!isLinkedFamilyHelper) {
        final existingCode = await _repo.getExistingInviteCode(
          cleanUid,
          familyId: _familyId,
        );
        if (existingCode != null && existingCode.isNotEmpty) {
          _inviteCode = normalizeInviteCode(existingCode);
          await _prefs?.setString(_kInvite, _inviteCode);
        }
      }

      await _persistHelperStateLocally();

      if (_familyId != null && _familyId!.trim().isNotEmpty) {
        unawaited(
          FcmCallNotificationService.instance.syncFcmTokenForUser(
            cleanUid,
            familyId: _familyId,
          ),
        );
        _subscribeToFamilyMembers(_familyId!);
      }
    } catch (e) {
      debugPrint('FamilyHelpService.syncWithCloud failed (preserving local state): $e');
      // حتى لو فشل الاتصال السحابي نحافظ على الحالة المحلية ونعيد تفعيل المستمع إذا توفر familyId
      if (_familyId != null && _familyId!.trim().isNotEmpty) {
        _subscribeToFamilyMembers(_familyId!);
      }
    }

    notifyListeners();
  }

  Future<void> load({String? uid}) async {
    _uid = uid ?? _uid;
    _isLoading = true;
    _lastError = null;
    if (_loadCompleter.isCompleted) {
      _loadCompleter = Completer<void>();
    }
    notifyListeners();

    await loadLocalOnly();

    if (_uid != null && _uid!.trim().isNotEmpty) {
      await syncWithCloud(uid: _uid);
    }
  }

  /// الاستماع اللحظي لأعضاء الدائرة العائلية وطلبات العون الواردة على مستوى التطبيق بالكامل.
  void _subscribeToFamilyMembers(String familyId, {bool force = false}) {
    if (_uid == null || familyId.trim().isEmpty) return;
    _subscribeToGlobalIncomingCalls(familyId, force: force);
    if (!force && _subscribedFamilyId == familyId && _membersSub != null) {
      return;
    }
    _membersSub?.cancel();
    _subscribedFamilyId = familyId;
    _initialCloudSyncDone = false;

    try {
      _membersSub = _repo
          .streamFamilyMembers(familyId, excludeUid: _uid)
          .listen(
        (cloudList) {
          final mapped = cloudList.map(FamilyMember.fromCloud).toList();
          final newJoiners = <FamilyMember>[];
          if (_initialCloudSyncDone) {
            for (final m in mapped) {
              if (!_knownCloudMemberIds.contains(m.id)) {
                newJoiners.add(m);
              }
            }
          }
          _knownCloudMemberIds
            ..clear()
            ..addAll(mapped.map((m) => m.id));
          _initialCloudSyncDone = true;
          _cloudMembers = mapped;
          unawaited(_persistHelperStateLocally());
          notifyListeners();

          // إعلان صوتي فوري عند انضمام عضو جديد للدائرة بالرمز
          for (final joined in newJoiners) {
            TtsHapticService.instance.feedback(
              'تمت إضافة ${joined.name} إلى دائرة العون بنجاح',
              kind: HapticKind.success,
            );
          }
        },
        onError: (Object e) {
          debugPrint('FamilyHelpService members stream error: $e');
        },
      );
    } catch (e) {
      debugPrint('FamilyHelpService members stream setup skipped: $e');
    }
  }

  /// الاستماع اللحظي العالمي لطلبات المساعدة (`help_requests`) للعائلة النشطة في Firestore
  /// بحيث تستقبل شاشة فرد العائلة النداء الطارئ أينما كان داخل التطبيق.
  void _subscribeToGlobalIncomingCalls(String familyId, {bool force = false}) {
    final cleanFamilyId = familyId.trim();
    if (!_isAvailable || _uid == null || cleanFamilyId.isEmpty) {
      stopGlobalIncomingCallListener();
      return;
    }
    if (!force &&
        _incomingSubscribedFamilyId == cleanFamilyId &&
        _globalIncomingRequestsSub != null) {
      return;
    }
    _globalIncomingRequestsSub?.cancel();
    _incomingSubscribedFamilyId = cleanFamilyId;
    _latestFamilyRequests = const <HelpRequestModel>[];

    try {
      final stream = _incomingRequestsStreamOverride != null
          ? _incomingRequestsStreamOverride!(cleanFamilyId)
          : _repo.streamFamilyHelpCallHistory(cleanFamilyId);
      _globalIncomingRequestsSub = stream.listen(
        _handleGlobalFamilyRequestsSnapshot,
        onError: (Object e) {
          debugPrint('[IncomingCall] Global help_requests stream error: $e');
        },
      );
    } catch (e) {
      debugPrint('[IncomingCall] Failed to subscribe globally: $e');
    }
  }

  void _handleGlobalFamilyRequestsSnapshot(List<HelpRequestModel> rawRequests) {
    final requests = List<HelpRequestModel>.from(rawRequests)
      ..sort((a, b) => b.createdAt.compareTo(a.createdAt));
    _latestFamilyRequests = requests;

    final currentUid = _uid?.trim();
    // إذا انتهى أو أُلغي طلب سبق فتحه/التعامل معه أو قبله مساعد آخر، نوقف الرنين ونحدّث التنبيه فوراً.
    for (final r in requests) {
      final reqId = r.requestId.trim();
      final isOpenOrHandled = reqId.isNotEmpty &&
          (_openIncomingSheetRequestId == reqId ||
              _handledIncomingRequestIds.contains(reqId));
      if (isOpenOrHandled && !_incomingRequestUpdatesController.isClosed) {
        _incomingRequestUpdatesController.add(r);
      }

      final isClosed = r.status == HelpRequestStatus.cancelled ||
          r.status == HelpRequestStatus.ended ||
          r.status == HelpRequestStatus.timeout ||
          r.status == HelpRequestStatus.declined;
      final acceptedByOther = (r.status == HelpRequestStatus.accepted ||
              r.status == HelpRequestStatus.blindApproved ||
              r.status == HelpRequestStatus.connected) &&
          r.acceptedByUserId != null &&
          r.acceptedByUserId!.trim().isNotEmpty &&
          r.acceptedByUserId!.trim() != currentUid;

      if (isOpenOrHandled && (isClosed || acceptedByOther)) {
        unawaited(
          FcmCallNotificationService.instance
              .dismissIncomingCallNotification(r.requestId),
        );
        unawaited(IncomingCallBridge.instance.dismissIncomingCall(r.requestId));
      }
    }

    _evaluatePendingIncomingCalls(requests);
  }

  void _evaluatePendingIncomingCalls(List<HelpRequestModel> requests) {
    final currentUid = _uid?.trim();
    if (currentUid == null || currentUid.isEmpty) return;
    if (!_isAvailable) return;
    if (isIncomingSheetOpen) return;
    if (IncomingCallBridge.instance.isNavigatingToCall) return;

    final now = _incomingNowProvider?.call() ?? DateTime.now();
    final nameMap = _currentMemberNameMap();

    for (final r in requests) {
      final cleanReqId = r.requestId.trim();
      if (cleanReqId.isEmpty) continue;
      if (r.status != HelpRequestStatus.pending) continue;
      if (now.isAfter(r.expiresAt)) continue;
      if (r.blindUserId.trim() == currentUid) continue;

      final targetId = r.targetMemberId?.trim() ?? '';
      if (targetId.isNotEmpty && targetId != currentUid) continue;

      final channel = r.agoraChannelId.trim();
      if (channel.isNotEmpty &&
          IncomingCallBridge.instance.activeCallChannel == channel) {
        continue;
      }

      // احترام قرار الرد أو الرفض الأصلي من شاشة القفل حتى لا تُفتح نافذة مكررة بعد الفتح.
      final nativeMarker = _prefs?.getString(
        '${FcmCallNotificationService.nativeCallEventPrefPrefix}$cleanReqId',
      );
      if (nativeMarker != null &&
          (nativeMarker.startsWith('declined:') ||
              nativeMarker.startsWith('accepted:'))) {
        continue;
      }

      if (!tryMarkIncomingRequestAutoHandled(cleanReqId)) continue;

      final callerName = resolveCallPersonName(
        r,
        currentUid: currentUid,
        memberNames: nameMap,
      );
      final alert = IncomingHelpCallAlert(
        request: r,
        callerDisplayName: callerName,
      );

      if (_incomingHelpCallsController.hasListener &&
          !_incomingHelpCallsController.isClosed) {
        _incomingHelpCallsController.add(alert);
      } else {
        _pendingIncomingCallAlert = alert;
      }
      break;
    }
  }

  Map<String, String> _currentMemberNameMap() {
    final map = <String, String>{};
    for (final m in members) {
      if (m.id.trim().isNotEmpty && m.name.trim().isNotEmpty) {
        map.putIfAbsent(m.id.trim(), () => m.name.trim());
      }
    }
    return map;
  }

  /// ينشئ أو يجلب رمز الدعوة السحابي لعائلة الكفيف ويضمن حفظه في Firestore
  /// وتشغيل البث اللحظي لأعضاء الدائرة فوراً.
  ///
  /// حماية حرجة: إذا كان الجهاز مرتبطاً فعلياً كفرد عائلة (`isLinkedFamilyHelper`)،
  /// لا يجوز أبداً استبدال `_familyId` أو `_kActiveFamilyId` بعائلة كفيف جديدة فارغة!
  Future<String> ensureCloudInviteCode() async {
    if (_inviteCode.isEmpty) {
      _inviteCode = _generateInviteCode();
      await _prefs?.setString(_kInvite, _inviteCode);
      notifyListeners();
    }
    if (_uid == null) return _inviteCode;
    final preserveLinkedHelper = isLinkedFamilyHelper;
    try {
      final result = await _repo.generateOrGetInviteCode(
        _uid!,
        preferredCode: _inviteCode,
        ownerDisplayName: _helperName,
      );
      _inviteCode = normalizeInviteCode(result.code);
      await _prefs?.setString(_kInvite, _inviteCode);
      if (!preserveLinkedHelper && result.familyId.isNotEmpty) {
        _familyId = result.familyId;
        await _persistHelperStateLocally();
        _subscribeToFamilyMembers(result.familyId);
      }
      notifyListeners();
      return _inviteCode;
    } catch (e) {
      debugPrint('ensureCloudInviteCode failed: $e');
      return _inviteCode;
    }
  }

  // ---------------------------------------------------------------------------
  // حالة التوفر
  // ---------------------------------------------------------------------------

  Future<void> setHelperName(String name) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) return;
    _helperName = trimmed;
    notifyListeners();
    try {
      await _persistHelperStateLocally();
      if (_uid != null) {
        if (_persistHelperProfileOverride != null) {
          await _persistHelperProfileOverride!(
            uid: _uid!,
            role: _userRole,
            familyId: _familyId,
            displayName: trimmed,
            isAvailable: _isAvailable,
            linkedFamilyName: _linkedFamilyName,
          );
        } else {
          await _repo.persistHelperProfile(
            uid: _uid!,
            role: _userRole,
            familyId: _familyId,
            displayName: trimmed,
            isAvailable: _isAvailable,
            linkedFamilyName: _linkedFamilyName,
          );
        }
        if (_familyId != null && _familyId!.isNotEmpty) {
          await _repo.updateMemberProfileInFamily(
            familyId: _familyId!,
            uid: _uid!,
            displayName: trimmed,
            isAvailable: _isAvailable,
          );
        }
      }
    } catch (e) {
      debugPrint('setHelperName failed: $e');
    }
  }

  Future<void> setAvailability(bool available) async {
    _isAvailable = available;
    notifyListeners();
    await _persistHelperStateLocally();
    if (available) {
      if (_familyId != null && _familyId!.isNotEmpty) {
        _subscribeToGlobalIncomingCalls(_familyId!, force: true);
        _evaluatePendingIncomingCalls(_latestFamilyRequests);
      }
    } else {
      stopGlobalIncomingCallListener();
    }
    if (_uid == null) return;
    if (available) {
      // ضمان تحديث إذن الإشعارات وحفظ fcmToken في users/{uid} (ومستند العائلة) فور تفعيل «متاح للمساعدة».
      unawaited(FcmCallNotificationService.instance.requestPermissions());
      unawaited(
        FcmCallNotificationService.instance.syncFcmTokenForUser(
          _uid!,
          familyId: _familyId,
          force: true,
        ),
      );
    }
    try {
      if (_persistHelperProfileOverride != null) {
        await _persistHelperProfileOverride!(
          uid: _uid!,
          role: _userRole,
          familyId: _familyId,
          displayName: _helperName,
          isAvailable: available,
          linkedFamilyName: _linkedFamilyName,
        );
      } else {
        await _repo.setAvailability(_uid!, available);
      }
      if (_familyId != null && _familyId!.isNotEmpty) {
        await _repo.updateMemberProfileInFamily(
          familyId: _familyId!,
          uid: _uid!,
          displayName: _helperName,
          isAvailable: available,
        );
      }
    } catch (e) {
      debugPrint('setAvailability failed: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // إدارة أفراد العائلة (محلي + سحابي)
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
    _localMembers = [..._localMembers, member];
    notifyListeners();
    await _saveMembers();
  }

  Future<void> removeMember(String id) async {
    final isCloud = _cloudMembers.any((m) => m.id == id);
    _localMembers = _localMembers.where((m) => m.id != id).toList();
    _cloudMembers = _cloudMembers.where((m) => m.id != id).toList();
    _knownCloudMemberIds.remove(id);
    notifyListeners();
    await _saveMembers();
    if (isCloud && _familyId != null && _familyId!.isNotEmpty) {
      await _repo.removeMemberFromFamily(familyId: _familyId!, memberUid: id);
    }
  }

  Future<void> _saveMembers() async {
    try {
      await _prefs?.setString(
        _kMembers,
        jsonEncode(_localMembers.map((m) => m.toJson()).toList()),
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

  /// الانضمام إلى دائرة عائلة أخرى برمزها مع تطبيع الأرقام العربية ورسائل خطأ واضحة
  /// وتحديث فوري لقائمة الأعضاء على الشاشة.
  Future<JoinFamilyResult> joinWithCodeDetailed(String rawCode) async {
    final clean = normalizeInviteCode(rawCode);
    if (clean.length < 4) {
      _lastError = 'يرجى إدخال رمز دعوة صحيح (4 أحرف أو أرقام على الأقل).';
      notifyListeners();
      return JoinFamilyResult(
        outcome: JoinFamilyOutcome.invalidCode,
        errorMessage: _lastError,
      );
    }

    // ---- محاولة سحابية (Firestore) ----
    if (_uid != null) {
      final result = _joinFamilyByCodeOverride != null
          ? await _joinFamilyByCodeOverride!(
              clean,
              _uid!,
              displayName: _helperName,
            )
          : await _repo.joinFamilyByCode(
              clean,
              _uid!,
              displayName: _helperName,
            );

      final isOwnInviteDuplicate = result.outcome == JoinFamilyOutcome.duplicate &&
          (result.errorMessage?.contains('الخاص بك') ?? false);
      final linkedToJoinedFamily = result.familyId != null &&
          result.familyId!.trim().isNotEmpty &&
          !isOwnInviteDuplicate;

      if (linkedToJoinedFamily) {
        final joinedFamilyId = result.familyId!.trim();
        _familyId = joinedFamilyId;
        _joinedCode = clean;
        _userRole = 'family_helper';
        if (result.memberName != null && result.memberName!.trim().isNotEmpty) {
          _linkedFamilyName = result.memberName!.trim();
        }
        // تحديث فوري لقائمة الأعضاء قبل حتى وصول أول حدث من الـ Stream
        if (result.members.isNotEmpty) {
          final mapped = result.members.map(FamilyMember.fromCloud).toList();
          _cloudMembers = mapped;
          _knownCloudMemberIds
            ..clear()
            ..addAll(mapped.map((m) => m.id));
          _initialCloudSyncDone = true;
        }
        await _persistHelperStateLocally();
        try {
          if (_persistHelperProfileOverride != null) {
            await _persistHelperProfileOverride!(
              uid: _uid!,
              role: 'family_helper',
              familyId: joinedFamilyId,
              displayName: _helperName,
              isAvailable: _isAvailable,
              linkedFamilyName: _linkedFamilyName,
            );
          } else {
            await _repo.persistHelperProfile(
              uid: _uid!,
              role: 'family_helper',
              familyId: joinedFamilyId,
              displayName: _helperName,
              isAvailable: _isAvailable,
              linkedFamilyName: _linkedFamilyName,
            );
          }
        } catch (e) {
          debugPrint('joinWithCodeDetailed persistHelperProfile skipped: $e');
        }
        _subscribeToFamilyMembers(joinedFamilyId, force: true);
        unawaited(
          FcmCallNotificationService.instance.syncFcmTokenForUser(
            _uid!,
            familyId: joinedFamilyId,
            force: true,
          ),
        );
      }

      if (result.isSuccess) {
        _lastError = null;
        notifyListeners();
        return result;
      }

      _lastError = result.errorMessage;
      notifyListeners();
      return result;
    }

    // ---- fallback محلي عند عدم وجود اتصال سحابي ----
    if (clean == _inviteCode) {
      _lastError =
          'هذا رمز الدعوة الخاص بك. شاركه مع أحد أفراد عائلتك للانضمام.';
      notifyListeners();
      return JoinFamilyResult(
        outcome: JoinFamilyOutcome.duplicate,
        errorMessage: _lastError,
      );
    }
    if (_joinedCode == clean) {
      _lastError = 'تمت إضافة هذا الرمز بالفعل إلى دائرة العون.';
      notifyListeners();
      return JoinFamilyResult(
        outcome: JoinFamilyOutcome.duplicate,
        errorMessage: _lastError,
      );
    }

    _joinedCode = clean;
    _userRole = 'family_helper';
    _lastError = null;
    final memberName = 'دائرة العائلة ($clean)';
    _linkedFamilyName = memberName;
    final localJoined = FamilyMember(
      id: 'code_$clean',
      name: memberName,
      phone: '',
      isCloud: true,
      isAvailable: true,
    );
    _cloudMembers = [
      ..._cloudMembers.where((m) => m.id != localJoined.id),
      localJoined,
    ];
    await _persistHelperStateLocally();
    notifyListeners();
    return JoinFamilyResult(
      outcome: JoinFamilyOutcome.success,
      memberName: memberName,
    );
  }

  /// واجهة مختصرة للتوافق مع الروابط العميقة (`basira://family/join?code=...`).
  Future<bool> joinWithCode(String code) async {
    final result = await joinWithCodeDetailed(code);
    return result.isSuccess;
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

  Future<QuickHelpResult> sendQuickHelp({FamilyMember? to}) async {
    if (_uid != null && _familyId == null) {
      await ensureCloudInviteCode();
    }

    if (members.isEmpty && _familyId == null) {
      return const QuickHelpResult(
        QuickHelpOutcome.noMembers,
        'لا يوجد أفراد في دائرة العائلة. أضف فرداً أولاً.',
      );
    }

    // ---- محاولة سحابية ----
    if (_uid != null && _familyId != null) {
      try {
        final String? targetUid =
            (to != null && to.isCloud && !to.id.startsWith('code_'))
                ? to.id
                : null;
        final targets = await _repo.getAvailableFamilyMemberTargets(
          _familyId!,
          excludeUid: _uid,
          targetMemberId: targetUid,
        );

        if (targets.uids.isEmpty && targets.fcmTokens.isEmpty) {
          if (_localMembers.isNotEmpty) {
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
          callerName: _helperName,
          targetMemberId: targetUid,
          targetMemberName: to?.name,
        );
        _activeRequest = request;
        notifyListeners();

        // إرفاق الموقع الجغرافي في الخلفية دون تعطيل بدء الطلب أو المكالمة.
        unawaited(_attachRequestLocationInBackground(request.requestId));

        _listenToRequest(request.requestId);
        _startTimeoutTimer(request.requestId);

        final customMsg = AppSettings.instance.helpMessage;
        // إرسال إشعار FCM عبر Render بالخلفية (بمهلة 45 ثانية + إعادة محاولة)
        // حتى لا يتوقف انتقال واجهة الكفيف إلى شاشة الانتظار أثناء إيقاظ الخادم البارد.
        unawaited(
          _repo.sendPushNotification(
            targetExternalIds: targets.uids,
            targetFcmTokens: targets.fcmTokens,
            title: 'اتصال عون وارد من $_helperName',
            message: to != null ? '$customMsg (موجه إلى ${to.name})' : customMsg,
            collapseId: request.requestId,
            requestId: request.requestId,
            notificationType: 'incoming_call',
            status: HelpRequestStatus.pending.name,
            callerName: _helperName,
            agoraChannelId: request.agoraChannelId,
            channelName: request.agoraChannelId,
            familyId: _familyId,
          ),
        );

        return const QuickHelpResult(
          QuickHelpOutcome.sent,
          'تم إرسال طلب المساعدة. بانتظار استجابة أحد أفراد العائلة…',
        );
      } catch (e) {
        debugPrint('Cloud sendQuickHelp failed: $e');
      }
    }

    // ---- fallback محلي (SMS) ----
    return _sendLocalQuickHelp(to: to);
  }

  /// إرسال الموقع الجغرافي الحقيقي إلى دائرة العائلة عبر Firestore مع انتظار تأكيد الكتابة فعلياً.
  ///
  /// لا يعيد نجاحاً أبداً في حال رفض إذن الموقع، أو إغلاق GPS، أو غياب `activeFamilyId`،
  /// أو فشل الكتابة في Firestore.
  Future<QuickHelpResult> sendMyLocation({FamilyMember? to}) async {
    final senderUid = _uid?.trim() ?? '';
    if (senderUid.isEmpty) {
      return const QuickHelpResult(
        QuickHelpOutcome.failed,
        'تعذر إرسال الموقع: لم يتم تسجيل الدخول إلى الخدمة السحابية بعد. تحقق من الإنترنت وحاول مجدداً.',
      );
    }

    var activeFamilyId = _familyId?.trim() ?? '';
    if (activeFamilyId.isEmpty && _shareLocationOverride == null) {
      try {
        final resolved = await _repo.getUserFamilyId(senderUid);
        if (resolved != null && resolved.trim().isNotEmpty) {
          activeFamilyId = resolved.trim();
          _familyId = activeFamilyId;
          try {
            await _prefs?.setString(_kActiveFamilyId, activeFamilyId);
          } catch (_) {}
          _subscribeToFamilyMembers(activeFamilyId);
        }
      } catch (e) {
        debugPrint('sendMyLocation getUserFamilyId failed: $e');
      }
    }

    if (activeFamilyId.isEmpty) {
      return const QuickHelpResult(
        QuickHelpOutcome.failed,
        'تعذر إرسال الموقع: حسابك غير مرتبط بدائرة عائلية نشطة حالياً. انضم إلى عائلة أو شارك رمز الدعوة أولاً.',
      );
    }

    // 1) جلب الإحداثيات الحقيقية من GPS مع التحقق من حالة الخدمة والإذن.
    final locationResult = await _acquireCurrentLocation();
    switch (locationResult.status) {
      case LocationAcquisitionStatus.serviceDisabled:
        return const QuickHelpResult(
          QuickHelpOutcome.failed,
          'خدمة الموقع (GPS) مغلقة حالياً. يرجى تفعيل الموقع من إعدادات الجهاز ثم المحاولة مجدداً.',
          locationStatus: LocationAcquisitionStatus.serviceDisabled,
        );
      case LocationAcquisitionStatus.permissionDenied:
        return const QuickHelpResult(
          QuickHelpOutcome.failed,
          'لم يتم منح إذن الوصول إلى الموقع الجغرافي. يرجى تفعيل إذن الموقع للتطبيق ثم المحاولة مجدداً.',
          locationStatus: LocationAcquisitionStatus.permissionDenied,
        );
      case LocationAcquisitionStatus.permissionPermanentlyDenied:
        return const QuickHelpResult(
          QuickHelpOutcome.failed,
          'إذن الوصول إلى الموقع الجغرافي مرفوض بشكل دائم. يرجى تفعيله من إعدادات التطبيق ثم المحاولة مجدداً.',
          locationStatus: LocationAcquisitionStatus.permissionPermanentlyDenied,
        );
      case LocationAcquisitionStatus.failed:
        return const QuickHelpResult(
          QuickHelpOutcome.failed,
          'تعذر تحديد موقعك الجغرافي حالياً. تأكد من قوة إشارة الموقع وحاول مجدداً.',
          locationStatus: LocationAcquisitionStatus.failed,
        );
      case LocationAcquisitionStatus.success:
        break;
    }

    final latitude = locationResult.latitude;
    final longitude = locationResult.longitude;
    if (latitude == null ||
        longitude == null ||
        !latitude.isFinite ||
        !longitude.isFinite) {
      return const QuickHelpResult(
        QuickHelpOutcome.failed,
        'تعذر الحصول على إحداثيات صالحة لموقعك الحالي. حاول مرة أخرى.',
      );
    }

    final senderName = _helperName.trim().isNotEmpty
        ? _helperName.trim()
        : kDefaultFamilyPersonName;

    // 2) انتظار الكتابة الفعلية في Firestore قبل إعلان أي نجاح.
    final SharedLocationModel savedLocation;
    try {
      if (_shareLocationOverride != null) {
        savedLocation = await _shareLocationOverride!(
          familyId: activeFamilyId,
          senderUid: senderUid,
          senderName: senderName,
          latitude: latitude,
          longitude: longitude,
          accuracy: locationResult.accuracy,
          address: locationResult.address,
        );
      } else {
        savedLocation = await _repo.shareLocation(
          familyId: activeFamilyId,
          senderUid: senderUid,
          senderName: senderName,
          latitude: latitude,
          longitude: longitude,
          accuracy: locationResult.accuracy,
          address: locationResult.address,
        );
      }
    } catch (e) {
      debugPrint('sendMyLocation Firestore write failed: $e');
      return const QuickHelpResult(
        QuickHelpOutcome.failed,
        'تعذر حفظ وإرسال موقعك إلى العائلة عبر السحابة. تحقق من الاتصال بالإنترنت وحاول مرة أخرى.',
      );
    }

    // 3) بعد تأكيد Firestore فقط: إرسال إشعار الدفع الاختياري عبر PUSH_DISPATCH_URL إن كان مضبوطاً.
    unawaited(
      _dispatchOptionalLocationPush(
        familyId: activeFamilyId,
        sharedLocation: savedLocation,
        to: to,
      ),
    );

    final formattedTime = formatArabicDateTime(savedLocation.sentAt);
    return QuickHelpResult(
      QuickHelpOutcome.sent,
      'تم إرسال وتأكيد حفظ موقعك الحالي لأفراد العائلة بنجاح ($formattedTime).',
      sharedLocation: savedLocation,
      locationStatus: LocationAcquisitionStatus.success,
    );
  }

  /// يطلب إذن الموقع أو يفتح إعدادات الموقع/التطبيق مباشرة لمساعدة المستخدم على التفعيل السريع.
  ///
  /// يعيد `true` إذا تم منح إذن الموقع وتفعيله مباشرةً، وإلا `false` (مثلاً عند فتح إعدادات النظام).
  Future<bool> resolveLocationPermissionIssue(
    LocationAcquisitionStatus status,
  ) async {
    if (_locationPermissionActionOverride != null) {
      return _locationPermissionActionOverride!(status);
    }
    try {
      if (status == LocationAcquisitionStatus.serviceDisabled) {
        await Geolocator.openLocationSettings();
        return false;
      }
      if (status == LocationAcquisitionStatus.permissionPermanentlyDenied) {
        await Geolocator.openAppSettings();
        return false;
      }
      final perm = await Geolocator.requestPermission();
      if (perm == LocationPermission.whileInUse ||
          perm == LocationPermission.always) {
        return true;
      }
      if (perm == LocationPermission.deniedForever) {
        await Geolocator.openAppSettings();
      }
      return false;
    } catch (e) {
      debugPrint('resolveLocationPermissionIssue failed: $e');
      return false;
    }
  }

  /// يتحقق مما إذا كانت خدمة وإذن الموقع جاهزين حالياً (للتعافي التلقائي بعد العودة من الإعدادات).
  Future<bool> isLocationReadyNow() async {
    if (_locationAcquisitionOverride != null) {
      final res = await _locationAcquisitionOverride!();
      return res.status == LocationAcquisitionStatus.success;
    }
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      if (!enabled) return false;
      final perm = await Geolocator.checkPermission();
      return perm == LocationPermission.whileInUse ||
          perm == LocationPermission.always;
    } catch (_) {
      return false;
    }
  }

  Future<void> _dispatchOptionalLocationPush({
    required String familyId,
    required SharedLocationModel sharedLocation,
    FamilyMember? to,
  }) async {
    try {
      if (_locationPushOverride != null) {
        await _locationPushOverride!(
          familyId: familyId,
          sharedLocation: sharedLocation,
          to: to,
        );
        return;
      }
      if (!_repo.isPushDispatchConfigured) return;

      final String? targetUid = (to != null && to.isCloud) ? to.id : null;
      final targets = await _repo.getAvailableFamilyMemberTargets(
        familyId,
        excludeUid: _uid,
        targetMemberId: targetUid,
      );
      if (targets.uids.isEmpty && targets.fcmTokens.isEmpty) return;

      final body =
          'شارك ${sharedLocation.senderName} موقعه الحالي عبر ${AppConstants.appName}: ${sharedLocation.mapsUrl}';
      await _repo.sendPushNotification(
        targetExternalIds: targets.uids,
        targetFcmTokens: targets.fcmTokens,
        title: 'موقع جغرافي جديد من ${sharedLocation.senderName}',
        message: to != null ? '$body (موجه إلى ${to.name})' : body,
        collapseId: sharedLocation.locationId,
        requestId: sharedLocation.locationId,
        notificationType: 'location_share',
        callerName: sharedLocation.senderName,
        familyId: familyId,
        extraData: <String, String>{
          'locationId': sharedLocation.locationId,
          'senderUid': sharedLocation.senderUid,
          'senderName': sharedLocation.senderName,
          'latitude': sharedLocation.latitude.toString(),
          'longitude': sharedLocation.longitude.toString(),
          'mapsUrl': sharedLocation.mapsUrl,
        },
      );
    } catch (e) {
      debugPrint('Optional location push dispatch skipped: $e');
    }
  }

  Future<LocationAcquisitionResult> _acquireCurrentLocation() async {
    if (_locationAcquisitionOverride != null) {
      return _locationAcquisitionOverride!();
    }
    try {
      final serviceEnabled = await Geolocator.isLocationServiceEnabled();
      if (!serviceEnabled) {
        return const LocationAcquisitionResult(
          status: LocationAcquisitionStatus.serviceDisabled,
        );
      }

      var permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) {
        permission = await Geolocator.requestPermission();
      }
      if (permission == LocationPermission.deniedForever) {
        return const LocationAcquisitionResult(
          status: LocationAcquisitionStatus.permissionPermanentlyDenied,
        );
      }
      if (permission == LocationPermission.denied) {
        return const LocationAcquisitionResult(
          status: LocationAcquisitionStatus.permissionDenied,
        );
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 12),
          ),
        );
      } catch (e) {
        debugPrint('getCurrentPosition timed out or failed, checking recent lastKnown: $e');
        final lastKnown = await Geolocator.getLastKnownPosition();
        if (lastKnown != null) {
          final age = DateTime.now().difference(lastKnown.timestamp);
          if (age.inMinutes.abs() <= 5) {
            pos = lastKnown;
          }
        }
      }

      if (pos == null || !pos.latitude.isFinite || !pos.longitude.isFinite) {
        return const LocationAcquisitionResult(
          status: LocationAcquisitionStatus.failed,
        );
      }

      return LocationAcquisitionResult(
        status: LocationAcquisitionStatus.success,
        latitude: pos.latitude,
        longitude: pos.longitude,
        accuracy: pos.accuracy.isFinite ? pos.accuracy : null,
      );
    } catch (e) {
      debugPrint('_acquireCurrentLocation failed: $e');
      return const LocationAcquisitionResult(
        status: LocationAcquisitionStatus.failed,
      );
    }
  }

  /// قبول طلب المساعدة (يُنفَّذ من جهاز فرد العائلة) — ذري عبر Transaction.
  Future<HelpRequestModel?> acceptHelpRequest(String requestId) async {
    unawaited(
      FcmCallNotificationService.instance.dismissIncomingCallNotification(
        requestId,
      ),
    );
    await OfflineVoiceCommandService.instance.stopAndReleaseMicrophone();
    if (_uid == null) return null;
    try {
      final result = await _repo.acceptHelpRequest(
        requestId: requestId,
        acceptorUid: _uid!,
        acceptorName: _helperName,
      );

      if (result != null && _familyId != null) {
        final acceptedFamilyId = _familyId!;
        unawaited(
          _notifyOtherHelpersAcceptedInBackground(
            familyId: acceptedFamilyId,
            requestId: requestId,
            acceptedByUserId: result.acceptedByUserId,
            acceptedByName: result.acceptedByName,
          ),
        );
      }

      return result;
    } catch (e) {
      debugPrint('acceptHelpRequest failed: $e');
      return null;
    }
  }

  Future<void> _notifyOtherHelpersAcceptedInBackground({
    required String familyId,
    required String requestId,
    String? acceptedByUserId,
    String? acceptedByName,
  }) async {
    try {
      final others = await _repo.getAvailableFamilyMemberTargets(
        familyId,
        excludeUid: _uid,
      );
      final otherUids = others.uids
          .where((id) => id != acceptedByUserId)
          .toList();
      if (otherUids.isNotEmpty && others.fcmTokens.isNotEmpty) {
        await _repo.sendPushNotification(
          targetExternalIds: otherUids,
          targetFcmTokens: others.fcmTokens,
          title: 'تم قبول الطلب',
          message: 'تقدم $acceptedByName لمساعدة أحد أفراد العائلة.',
          collapseId: requestId,
          requestId: requestId,
          notificationType: 'help_accepted',
          status: HelpRequestStatus.accepted.name,
        );
      }
    } catch (e) {
      debugPrint('acceptHelpRequest notify others skipped: $e');
    }
  }

  Future<void> approveCameraSharing(
    String requestId, {
    HelpRequestModel? request,
  }) async {
    if (_isJoiningCall) return;
    _isJoiningCall = true;
    try {
      await OfflineVoiceCommandService.instance.stopAndReleaseMicrophone();
      await _repo.approveCameraSharing(requestId);
      final req = request ?? _activeRequest;
      if (req != null &&
          req.requestId == requestId &&
          (callService.currentState == CallConnectionState.idle ||
              callService.currentState == CallConnectionState.disconnected ||
              callService.currentState == CallConnectionState.failed)) {
        final helperName = (req.acceptedByName?.trim().isNotEmpty ?? false)
            ? req.acceptedByName!.trim()
            : 'فرد العائلة';
        callService.registerActiveCallMetadata(
          ActiveCallMetadata(
            request: req,
            isBlindUser: true,
            peerName: helperName,
          ),
        );
        await callService.joinAsBlindUser(
          channelId: req.agoraChannelId,
          appId: ApiKeys.agoraAppId,
          requestId: req.requestId,
          helperName: helperName,
        );
      }
    } catch (e) {
      debugPrint('approveCameraSharing failed: $e');
      rethrow;
    } finally {
      _isJoiningCall = false;
    }
  }

  Future<void> joinAsHelperLiveCall(
    HelpRequestModel request, {
    String? callerName,
  }) async {
    final resolvedName = (callerName != null && callerName.trim().isNotEmpty)
        ? callerName.trim()
        : 'أحد أفراد العائلة';
    callService.registerActiveCallMetadata(
      ActiveCallMetadata(
        request: request,
        isBlindUser: false,
        peerName: resolvedName,
      ),
    );
    await callService.joinAsFamilyHelper(
      channelId: request.agoraChannelId,
      appId: ApiKeys.agoraAppId,
      requestId: request.requestId,
      peerName: resolvedName,
    );
  }

  /// إعادة محاولة بدء المكالمة المرئية للكفيف بعد الموافقة المسبقة على الكاميرا.
  Future<void> retryBlindLiveCall(HelpRequestModel request) async {
    final helperName = (request.acceptedByName?.trim().isNotEmpty ?? false)
        ? request.acceptedByName!.trim()
        : 'فرد العائلة';
    callService.registerActiveCallMetadata(
      ActiveCallMetadata(
        request: request,
        isBlindUser: true,
        peerName: helperName,
      ),
    );
    await callService.joinAsBlindUser(
      channelId: request.agoraChannelId,
      appId: ApiKeys.agoraAppId,
      requestId: request.requestId,
      helperName: helperName,
      alreadyApproved: true,
    );
  }

  /// ينهي المكالمة الجارية فوراً بدون حجب الواجهة عند استدعاء الأمر الصوتي («انهي المكالمة»).
  ///
  /// يعيد `true` إذا كانت هناك مكالمة نشطة (أو طلب عون قيد الانتظار) وتم إنهاؤها، وإلا `false`.
  Future<bool> endActiveCallByVoice() async {
    final cs = _callService;
    if (cs != null && cs.hasActiveCall) {
      final meta = cs.activeCallMetadata;
      final reqId = (meta?.request.requestId.trim().isNotEmpty ?? false)
          ? meta!.request.requestId.trim()
          : (cs.activeRequestId ?? _activeRequest?.requestId);
      final isConnected = cs.currentState == CallConnectionState.connected;
      final endStatus =
          isConnected ? HelpRequestStatus.ended : HelpRequestStatus.cancelled;
      final notifyCancelled = cs.isBlindUser && !isConnected;
      final peerName = (meta?.peerName.trim().isNotEmpty ?? false)
          ? meta!.peerName.trim()
          : cs.peerDisplayName;

      endLiveCallInBackground(
        requestId: reqId,
        status: endStatus,
        notifyFamilyCancelled: notifyCancelled,
        peerName: peerName,
        stopAudioImmediately: false,
      );
      return true;
    }

    final activeReq = _activeRequest;
    if (activeReq != null &&
        (activeReq.status == HelpRequestStatus.pending ||
            activeReq.status == HelpRequestStatus.accepted ||
            activeReq.status == HelpRequestStatus.blindApproved ||
            activeReq.status == HelpRequestStatus.connected)) {
      endLiveCallInBackground(
        requestId: activeReq.requestId,
        status: HelpRequestStatus.cancelled,
        notifyFamilyCancelled: true,
        peerName: activeReq.acceptedByName,
        stopAudioImmediately: false,
      );
      return true;
    }

    return false;
  }

  /// إنهاء المكالمة فوراً دون حجب واجهة المستخدم؛ يُنفَّذ تحرير Agora وتحديث Firestore بالخلفية.
  void endLiveCallInBackground({
    String? requestId,
    HelpRequestStatus status = HelpRequestStatus.ended,
    bool notifyFamilyCancelled = false,
    String? peerName,
    bool stopAudioImmediately = true,
  }) {
    final targetId = (requestId != null && requestId.trim().isNotEmpty)
        ? requestId.trim()
        : _activeRequest?.requestId;
    final targetFamilyId = _activeRequest?.familyId ?? _familyId;
    final resolvedPeerName = (peerName != null && peerName.trim().isNotEmpty)
        ? peerName.trim()
        : _activeRequest?.acceptedByName;

    // إيقاف أي رنين وتحديث حالة المكالمة في شريط الإشعارات فوراً بدون حجب الواجهة.
    unawaited(IncomingCallBridge.instance.dismissIncomingCall(targetId));
    if (targetId != null && targetId.isNotEmpty) {
      unawaited(
        FcmCallNotificationService.instance.syncHelpRequestStatusToNotificationBar(
          requestId: targetId,
          status: status,
          peerName: resolvedPeerName,
        ),
      );
    } else {
      unawaited(
        FcmCallNotificationService.instance.dismissIncomingCallNotification(null),
      );
      unawaited(
        FcmCallNotificationService.instance.dismissActiveCallNotification(null),
      );
    }

    // إلغاء مؤقتات واستماعات الطلب محلياً لمنع إعلانات مكررة بعد الإغلاق.
    if (targetId != null && _activeRequest?.requestId == targetId) {
      _cleanup();
      notifyListeners();
    }

    if (_callService != null) {
      _callService!.leaveCallInBackground(
        requestIdOverride: targetId,
        status: status,
        updateFirestore: true,
        stopAudioImmediately: stopAudioImmediately,
        announceEnded: false,
      );
    } else if (targetId != null && targetId.isNotEmpty) {
      try {
        unawaited(
          _repo.updateRequestStatus(targetId, status).catchError((Object e) {
            debugPrint('endLiveCallInBackground status update failed: $e');
          }),
        );
      } catch (e) {
        debugPrint('endLiveCallInBackground status update skipped: $e');
      }
    }

    if (notifyFamilyCancelled &&
        targetId != null &&
        targetId.isNotEmpty &&
        targetFamilyId != null &&
        targetFamilyId.isNotEmpty) {
      unawaited(
        _notifyFamilyRequestCancelledInBackground(
          requestId: targetId,
          familyId: targetFamilyId,
        ),
      );
    }
  }

  Future<void> endLiveCall({
    String? requestId,
    HelpRequestStatus status = HelpRequestStatus.ended,
    String? peerName,
  }) async {
    endLiveCallInBackground(
      requestId: requestId,
      status: status,
      peerName: peerName,
    );
  }

  /// إلغاء الطلب الحالي فوراً وإبلاغ الخادم/أفراد العائلة لإيقاف الرنين وتحرير موارد الوسائط.
  Future<void> cancelCurrentRequest({String? requestId}) async {
    final targetId = requestId ?? _activeRequest?.requestId;
    final targetFamilyId = _activeRequest?.familyId ?? _familyId;
    final peerName = _activeRequest?.acceptedByName;
    _timeoutTimer?.cancel();
    _requestSub?.cancel();
    unawaited(IncomingCallBridge.instance.dismissIncomingCall(targetId));
    if (targetId != null && targetId.isNotEmpty) {
      unawaited(
        FcmCallNotificationService.instance.syncHelpRequestStatusToNotificationBar(
          requestId: targetId,
          status: HelpRequestStatus.cancelled,
          peerName: peerName,
        ),
      );
    }
    _callService?.leaveCallInBackground(
      requestIdOverride: targetId,
      status: HelpRequestStatus.cancelled,
      updateFirestore: false,
      stopAudioImmediately: true,
      announceEnded: false,
    );
    if (targetId != null && targetId.isNotEmpty) {
      try {
        await _repo.updateRequestStatus(
          targetId,
          HelpRequestStatus.cancelled,
        );
      } catch (e) {
        debugPrint('cancelCurrentRequest status update failed: $e');
      }
      if (targetFamilyId != null && targetFamilyId.isNotEmpty) {
        unawaited(
          _notifyFamilyRequestCancelledInBackground(
            requestId: targetId,
            familyId: targetFamilyId,
          ),
        );
      }
    }
    _activeRequest = null;
    notifyListeners();
  }

  Future<void> _notifyFamilyRequestCancelledInBackground({
    required String requestId,
    required String familyId,
  }) async {
    try {
      final targets = await _repo.getAvailableFamilyMemberTargets(
        familyId,
        excludeUid: _uid,
      );
      if (targets.uids.isNotEmpty || targets.fcmTokens.isNotEmpty) {
        await _repo.sendPushNotification(
          targetExternalIds: targets.uids,
          targetFcmTokens: targets.fcmTokens,
          title: 'تم إلغاء مكالمة العون',
          message: 'تم إلغاء طلب العون من $_helperName.',
          collapseId: requestId,
          requestId: requestId,
          callerName: _helperName,
          notificationType: 'call_cancelled',
        );
      }
    } catch (e) {
      debugPrint('cancelCurrentRequest notify skipped: $e');
    }
  }

  /// يجلب الموقع الحالي في الخلفية فقط إذا كان الإذن ممنوحاً مسبقاً، ويرفقه بمستند الطلب
  /// في Firestore دون أن يعطّل بدء المكالمة أو يفتح حوارات أذونات مزعجة.
  Future<void> _attachRequestLocationInBackground(String requestId) async {
    if (requestId.trim().isEmpty) return;
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      final permission = await Geolocator.checkPermission();
      if (permission != LocationPermission.whileInUse &&
          permission != LocationPermission.always) {
        return;
      }

      Position? pos;
      try {
        pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 6),
          ),
        );
      } catch (_) {
        pos = await Geolocator.getLastKnownPosition();
      }
      if (pos == null) return;

      await _repo.attachRequestLocation(
        requestId: requestId,
        latitude: pos.latitude,
        longitude: pos.longitude,
      );
    } catch (e) {
      debugPrint('Background geolocation attach skipped: $e');
    }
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
            model.status == HelpRequestStatus.timeout ||
            model.status == HelpRequestStatus.declined) {
          final endedNormally = model.status == HelpRequestStatus.ended;
          unawaited(
            FcmCallNotificationService.instance
                .syncHelpRequestStatusToNotificationBar(
              requestId: model.requestId,
              status: model.status,
              peerName: model.acceptedByName,
            ),
          );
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
        final targetFamilyId = _activeRequest?.familyId ?? _familyId;
        try {
          await _repo.updateRequestStatus(
              requestId, HelpRequestStatus.timeout);
        } catch (e) {
          debugPrint('Timeout update failed: $e');
        }
        unawaited(
          FcmCallNotificationService.instance
              .syncHelpRequestStatusToNotificationBar(
            requestId: requestId,
            status: HelpRequestStatus.timeout,
            peerName: _helperName,
          ),
        );
        if (targetFamilyId != null && targetFamilyId.isNotEmpty) {
          try {
            final targets = await _repo.getAvailableFamilyMemberTargets(
              targetFamilyId,
              excludeUid: _uid,
            );
            if (targets.uids.isNotEmpty || targets.fcmTokens.isNotEmpty) {
              await _repo.sendPushNotification(
                targetExternalIds: targets.uids,
                targetFcmTokens: targets.fcmTokens,
                title: 'مكالمة عون فائتة',
                message: 'فاتتك مكالمة عون من $_helperName.',
                collapseId: requestId,
                requestId: requestId,
                callerName: _helperName,
                notificationType: 'call_missed',
              );
            }
          } catch (e) {
            debugPrint('Timeout cancel push skipped: $e');
          }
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
    final phoneCandidates = _localMembers.where((m) => m.phone.trim().isNotEmpty).toList();
    if (phoneCandidates.isEmpty) {
      return const QuickHelpResult(
        QuickHelpOutcome.noMembers,
        'لا يوجد أفراد بأرقام هواتف في دائرة العائلة. أضف فرداً أو شارك رمز الدعوة.',
      );
    }
    final target = (to != null && to.phone.trim().isNotEmpty)
        ? to
        : phoneCandidates.first;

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
      return buildGoogleMapsUrl(pos.latitude, pos.longitude);
    } catch (e) {
      debugPrint('location failed: $e');
      return null;
    }
  }

  @override
  void dispose() {
    _cleanup();
    _membersSub?.cancel();
    _callService?.dispose();
    _callService = null;
    super.dispose();
  }
}
