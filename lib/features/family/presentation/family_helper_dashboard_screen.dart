import 'dart:async';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../theme/app_theme.dart';
import '../data/family_formatters.dart';
import '../data/family_remote_repository.dart';
import '../data/services/fcm_call_notification_service.dart';
import '../data/services/incoming_call_bridge.dart';
import 'incoming_help_request_sheet.dart';
import 'widgets/family_ui_components.dart';
import 'widgets/help_call_history_card.dart';
import 'widgets/shared_location_card.dart';

/// شاشة الانضمام والاستقبال لفرد العائلة / المتطوع (المواقع المُشاركة الحيّة + سجل مكالمات العون الكامل).
class FamilyHelperDashboardScreen extends StatefulWidget {
  const FamilyHelperDashboardScreen({
    super.key,
    this.familyIdOverride,
    this.helpHistoryStreamOverride,
    this.sharedLocationsStreamOverride,
    this.memberNamesStreamOverride,
    this.onNewLocationArrival,
    this.onOpenMapsOverride,
    this.nowOverride,
    this.notificationPermissionChecker,
    this.onEnableNotificationsOverride,
    this.fullScreenIntentPermissionChecker,
    this.onOpenFullScreenIntentSettingsOverride,
  });

  final String? familyIdOverride;
  final Stream<List<HelpRequestModel>>? helpHistoryStreamOverride;
  final Stream<List<SharedLocationModel>>? sharedLocationsStreamOverride;
  final Stream<Map<String, String>>? memberNamesStreamOverride;
  final Future<void> Function(SharedLocationModel location)?
      onNewLocationArrival;
  final Future<bool> Function(Uri uri)? onOpenMapsOverride;
  final DateTime? nowOverride;
  final Future<NotificationPermissionState> Function()?
      notificationPermissionChecker;
  final Future<bool> Function()? onEnableNotificationsOverride;
  final Future<bool> Function()? fullScreenIntentPermissionChecker;
  final Future<bool> Function()? onOpenFullScreenIntentSettingsOverride;

  @override
  State<FamilyHelperDashboardScreen> createState() =>
      _FamilyHelperDashboardScreenState();
}

class _FamilyHelperDashboardScreenState
    extends State<FamilyHelperDashboardScreen> with WidgetsBindingObserver {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  static const String _kDismissedLocationsPrefix =
      'helper_dismissed_location_ids_';

  final Set<String> _seenLocationIds = <String>{};
  final Set<String> _dismissedLocationIds = <String>{};
  final Set<String> _deletingHistoryIds = <String>{};
  bool _clearingHistory = false;
  bool _locationsSeeded = false;
  NotificationPermissionState _notificationPermissionState =
      NotificationPermissionState.granted;
  bool _requestingNotificationPermission = false;
  bool _canUseFullScreenIntent = true;
  bool _openingFullScreenIntentSettings = false;
  String? _streamFamilyId;
  Timer? _locationFreshnessTimer;
  Stream<List<HelpRequestModel>>? _requestsStream;
  Stream<List<SharedLocationModel>>? _locationsStream;
  StreamSubscription<Map<String, String>>? _memberNamesSub;
  Map<String, String> _memberNames = const <String, String>{};

  String? get _effectiveFamilyId =>
      widget.familyIdOverride ?? _service.familyId;

  Future<void> _confirmAndDeleteHistoryEntry(HelpRequestModel request) async {
    if (_clearingHistory || _deletingHistoryIds.contains(request.requestId)) {
      return;
    }
    if (isHelpRequestActiveOrRinging(request, now: widget.nowOverride)) {
      _tts.feedback(
        'لا يمكن حذف مكالمة جارية أو قيد الانتظار.',
        kind: HapticKind.warning,
      );
      return;
    }

    final confirmed = await showDeleteHelpHistoryConfirmDialog(
      context,
      isBulk: false,
    );
    if (!mounted || !confirmed) return;

    setState(() => _deletingHistoryIds.add(request.requestId));
    final result = await _service.deleteHelpCallHistoryEntry(
      request,
      nowOverride: widget.nowOverride,
    );
    if (!mounted) return;

    setState(() => _deletingHistoryIds.remove(request.requestId));
    _tts.feedback(
      result.message,
      kind: result.isSuccess ? HapticKind.success : HapticKind.warning,
    );
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(result.message)),
    );
  }

  Future<void> _confirmAndClearHistory(List<HelpRequestModel> records) async {
    if (_clearingHistory || records.isEmpty) return;
    final hasActive = records.any(
      (r) => isHelpRequestActiveOrRinging(r, now: widget.nowOverride),
    );
    final hasDeletable = records.any(
      (r) => canDeleteHelpCallHistoryEntry(r, now: widget.nowOverride),
    );
    if (!hasDeletable) {
      _tts.feedback(
        'لا يمكن مسح المكالمات الجارية أو قيد الانتظار.',
        kind: HapticKind.warning,
      );
      return;
    }

    final confirmed = await showDeleteHelpHistoryConfirmDialog(
      context,
      isBulk: true,
      hasProtectedActiveCalls: hasActive,
    );
    if (!mounted || !confirmed) return;

    setState(() => _clearingHistory = true);
    final result = await _service.clearHelpCallHistory(
      records,
      familyIdOverride: _effectiveFamilyId,
      uidOverride: _service.uid,
      nowOverride: widget.nowOverride,
    );
    if (!mounted) return;

    setState(() => _clearingHistory = false);
    _tts.feedback(
      result.message,
      kind: result.isSuccess ? HapticKind.success : HapticKind.warning,
    );
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(result.message)),
    );
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _syncStreams(_effectiveFamilyId, force: true);
    _service.addListener(_onServiceChanged);
    unawaited(FamilyRemoteRepository.instance.warmUpPushServer());
    unawaited(_refreshNotificationPermissionState());
    if (widget.nowOverride == null) {
      _locationFreshnessTimer = Timer.periodic(
        const Duration(minutes: 1),
        (_) {
          if (mounted) setState(() {});
        },
      );
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tts.speak(
        _service.isAvailable
            ? 'لوحة فرد العائلة. أنت متاح الآن لاستقبال طلبات المساعدة والمواقع الجغرافية.'
            : 'لوحة فرد العائلة. أنت غير متاح حالياً.',
      );
    });
  }

  Future<void> _loadDismissedLocations(String? familyId) async {
    if (widget.sharedLocationsStreamOverride != null) return;
    final cleanId = familyId?.trim() ?? '';
    if (cleanId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList('$_kDismissedLocationsPrefix$cleanId');
      if (!mounted || saved == null) return;
      setState(() {
        _dismissedLocationIds
          ..clear()
          ..addAll(saved);
      });
    } catch (e) {
      debugPrint('Failed loading dismissed location IDs: $e');
    }
  }

  Future<void> _persistDismissedLocations(String? familyId) async {
    if (widget.sharedLocationsStreamOverride != null) return;
    final cleanId = familyId?.trim() ?? '';
    if (cleanId.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final list = _dismissedLocationIds.toList();
      final capped = list.length > 50 ? list.sublist(list.length - 50) : list;
      await prefs.setStringList('$_kDismissedLocationsPrefix$cleanId', capped);
    } catch (e) {
      debugPrint('Failed saving dismissed location IDs: $e');
    }
  }

  void _dismissLocationCard(SharedLocationModel location) {
    final id = location.locationId.trim();
    if (id.isEmpty) return;
    setState(() => _dismissedLocationIds.add(id));
    unawaited(_persistDismissedLocations(_effectiveFamilyId));
    _tts.feedback('تم إخفاء بطاقة الموقع.', kind: HapticKind.tap);
  }

  void _restoreDismissedLocations() {
    if (_dismissedLocationIds.isEmpty) return;
    setState(() => _dismissedLocationIds.clear());
    unawaited(_persistDismissedLocations(_effectiveFamilyId));
    _tts.feedback('تم إظهار آخر موقع معروف.', kind: HapticKind.tap);
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final nextFamilyId = _effectiveFamilyId;
    if (_streamFamilyId != nextFamilyId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _streamFamilyId == _effectiveFamilyId) return;
        setState(() {
          _syncStreams(_effectiveFamilyId, force: true);
        });
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_refreshNotificationPermissionState());
    }
  }

  Future<void> _refreshNotificationPermissionState() async {
    unawaited(_refreshFullScreenIntentPermissionState());
    final nextState = widget.notificationPermissionChecker != null
        ? await widget.notificationPermissionChecker!()
        : await FcmCallNotificationService.instance
            .checkNotificationPermissionState();
    if (!mounted) return;
    if (_notificationPermissionState != nextState) {
      setState(() => _notificationPermissionState = nextState);
    }
    if (nextState == NotificationPermissionState.granted &&
        _service.uid != null) {
      unawaited(
        FcmCallNotificationService.instance.syncFcmTokenForUser(
          _service.uid!,
          familyId: _effectiveFamilyId,
          force: true,
        ),
      );
    }
  }

  Future<void> _refreshFullScreenIntentPermissionState() async {
    final nextFullScreenAllowed = widget.fullScreenIntentPermissionChecker !=
            null
        ? await widget.fullScreenIntentPermissionChecker!()
        : await IncomingCallBridge.instance.canUseFullScreenIntent();
    if (!mounted) return;
    if (_canUseFullScreenIntent != nextFullScreenAllowed) {
      setState(() => _canUseFullScreenIntent = nextFullScreenAllowed);
    }
  }

  Future<void> _openFullScreenIntentSettings() async {
    if (_openingFullScreenIntentSettings) return;
    setState(() => _openingFullScreenIntentSettings = true);
    try {
      final opened = widget.onOpenFullScreenIntentSettingsOverride != null
          ? await widget.onOpenFullScreenIntentSettingsOverride!()
          : await IncomingCallBridge.instance.openFullScreenIntentSettings();
      if (!mounted) return;
      if (opened) {
        const msg =
            'فعّل خيار السماح بإشعارات ملء الشاشة ثم عد إلى التطبيق لتصلك المكالمات فوق شاشة القفل فوراً.';
        _tts.feedback(msg, kind: HapticKind.tap);
      } else {
        const msg =
            'يرجى تفعيل إذن الإشعارات بملء الشاشة من إعدادات التطبيق في الجهاز.';
        _tts.feedback(msg, kind: HapticKind.warning);
      }
      await _refreshFullScreenIntentPermissionState();
    } finally {
      if (mounted) {
        setState(() => _openingFullScreenIntentSettings = false);
      }
    }
  }

  Future<void> _enableNotifications() async {
    if (_requestingNotificationPermission) return;
    setState(() => _requestingNotificationPermission = true);
    try {
      final granted = widget.onEnableNotificationsOverride != null
          ? await widget.onEnableNotificationsOverride!()
          : await FcmCallNotificationService.instance
              .requestNotificationPermissionOrOpenSettings(uid: _service.uid);
      if (!mounted) return;
      if (granted) {
        setState(() {
          _notificationPermissionState = NotificationPermissionState.granted;
        });
        const msg =
            'تم تفعيل الإشعارات بنجاح. ستصلك نداءات العون والمواقع فوراً.';
        _tts.feedback(msg, kind: HapticKind.success);
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(content: Text(msg)),
        );
      } else {
        await _refreshNotificationPermissionState();
        if (!mounted) return;
        const msg =
            'يرجى تفعيل إذن الإشعارات لتصلك تنبيهات المكالمات العاجلة عند إغلاق التطبيق.';
        _tts.feedback(msg, kind: HapticKind.warning);
      }
    } finally {
      if (mounted) {
        setState(() => _requestingNotificationPermission = false);
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _locationFreshnessTimer?.cancel();
    _locationFreshnessTimer = null;
    _service.removeListener(_onServiceChanged);
    _memberNamesSub?.cancel();
    super.dispose();
  }

  void _syncStreams(String? familyId, {bool force = false}) {
    final cleanId = familyId?.trim();
    if (!force &&
        _streamFamilyId == cleanId &&
        _requestsStream != null &&
        _locationsStream != null) {
      return;
    }
    _streamFamilyId = cleanId;
    _locationsSeeded = false;
    _seenLocationIds.clear();
    _dismissedLocationIds.clear();
    _memberNamesSub?.cancel();
    unawaited(_loadDismissedLocations(cleanId));

    if (cleanId == null || cleanId.isEmpty) {
      _requestsStream = widget.helpHistoryStreamOverride;
      _locationsStream = widget.sharedLocationsStreamOverride;
      return;
    }

    _requestsStream = widget.helpHistoryStreamOverride ??
        FamilyRemoteRepository.instance.streamFamilyHelpCallHistory(cleanId);
    _locationsStream = widget.sharedLocationsStreamOverride ??
        FamilyRemoteRepository.instance.streamFamilySharedLocations(cleanId);

    final namesStream = widget.memberNamesStreamOverride ??
        FamilyRemoteRepository.instance.streamFamilyMemberNameMap(cleanId);
    _memberNamesSub = namesStream.listen(
      (names) {
        if (!mounted) return;
        setState(() => _memberNames = names);
      },
      onError: (Object e) {
        debugPrint('FamilyHelperDashboard memberNames error: $e');
      },
    );
  }

  Map<String, String> _combinedMemberNames() {
    final combined = <String, String>{..._memberNames};
    for (final m in _service.members) {
      if (m.id.trim().isNotEmpty && m.name.trim().isNotEmpty) {
        combined.putIfAbsent(m.id.trim(), () => m.name.trim());
      }
    }
    return combined;
  }

  void _handleLocationSnapshot(List<SharedLocationModel> locations) {
    if (locations.isEmpty) {
      _locationsSeeded = true;
      return;
    }
    final now = widget.nowOverride ?? DateTime.now();

    if (!_locationsSeeded) {
      _locationsSeeded = true;
      for (final loc in locations) {
        _seenLocationIds.add(loc.locationId);
      }
      final latest = locations.first;
      final ageSeconds = now.difference(latest.sentAt).inSeconds.abs();
      if (ageSeconds <= 90) {
        _triggerLocationNotification(latest);
      }
      return;
    }

    for (final loc in locations) {
      if (_seenLocationIds.add(loc.locationId)) {
        _triggerLocationNotification(loc);
      }
    }
  }

  void _triggerLocationNotification(SharedLocationModel loc) {
    if (widget.onNewLocationArrival != null) {
      unawaited(widget.onNewLocationArrival!(loc));
      return;
    }
    unawaited(
      FcmCallNotificationService.instance.showSharedLocationNotification(
        locationId: loc.locationId,
        senderName: loc.senderName,
        latitude: loc.latitude,
        longitude: loc.longitude,
        mapsUrl: loc.mapsUrl,
        sentAt: loc.sentAt,
        familyId: loc.familyId,
      ),
    );
  }

  Future<void> _toggleAvailability(bool value) async {
    await _service.setAvailability(value);
    if (!mounted) return;
    if (value) {
      unawaited(_refreshNotificationPermissionState());
    }
    _tts.feedback(
      value
          ? 'تم التفعيل: متاح لاستقبال طلبات المساعدة.'
          : 'تم الإيقاف: غير متاح الآن.',
      kind: value ? HapticKind.success : HapticKind.tap,
    );
  }

  Future<void> _editHelperNameDialog() async {
    final name = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (_) => _EditHelperNameDialog(initialName: _service.helperName),
    );

    if (!mounted || name == null || name.isEmpty) return;
    await _service.setHelperName(name);
    if (!mounted) return;
    _tts.feedback('تم حفظ اسمك: $name', kind: HapticKind.success);
  }

  Future<void> _joinWithCodeDialog() async {
    final code = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (_) => const _JoinFamilyCodeDialog(),
    );

    if (!mounted || code == null) return;

    final result = await _service.joinWithCodeDetailed(code);
    if (!mounted) return;
    if (result.familyId != null && result.familyId!.isNotEmpty) {
      setState(() {
        _syncStreams(_effectiveFamilyId, force: true);
      });
    }
    final name = (result.memberName?.trim().isNotEmpty ?? false)
        ? result.memberName!.trim()
        : 'فرد العائلة';
    final msg = result.isSuccess
        ? 'تمت إضافة $name إلى دائرة العون بنجاح'
        : (result.errorMessage ??
            _service.lastError ??
            'تعذر الانضمام. تأكد من صحة الرمز.');
    _tts.feedback(
      msg,
      kind: result.isSuccess ? HapticKind.success : HapticKind.warning,
    );
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(msg)),
    );
  }

  Future<void> _openRequestSheet(
    HelpRequestModel request, {
    required String callerDisplayName,
  }) async {
    if (!mounted || _service.isIncomingSheetOpen) return;
    await IncomingHelpRequestSheet.show(
      context,
      request: request,
      blindUserName: callerDisplayName,
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final available = _service.isAvailable;
        final familyId = _effectiveFamilyId;
        final hasFamily = (familyId != null && familyId.trim().isNotEmpty) ||
            widget.helpHistoryStreamOverride != null ||
            widget.sharedLocationsStreamOverride != null;
        final nameMap = _combinedMemberNames();

        return Scaffold(
          appBar: AppBar(
            title: const Text('لوحة فرد العائلة'),
            leading: FamilyBackButton(
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(FamilyDesign.pagePadding),
              children: [
                // بطاقة حالة التوفر (MergeSemantics لمنع تكرار نطق قارئ الشاشة)
                MergeSemantics(
                  child: FamilyCard(
                    padding: EdgeInsets.zero,
                    borderColor: available
                        ? extras.success.withValues(alpha: 0.65)
                        : FamilyDesign.subtleBorder(context),
                    child: SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      value: available,
                      onChanged: _toggleAvailability,
                      activeThumbColor: extras.onSuccess,
                      activeTrackColor: extras.success,
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(
                              available ? 'متاح للمساعدة' : 'غير متاح حالياً',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          FamilyStatusBadge(
                            label: available ? 'نشط' : 'متوقف',
                            color: available
                                ? extras.success
                                : extras.subtleText,
                          ),
                        ],
                      ),
                      subtitle: Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: Text(
                          available
                              ? 'ستصلك تنبيهات طلبات المساعدة المباشرة فوراً.'
                              : 'لن تصلك تنبيهات حتى تفعيل حالة التوفر.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 15,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),

                if (_notificationPermissionState !=
                    NotificationPermissionState.granted)
                  Padding(
                    padding: const EdgeInsets.only(top: FamilyDesign.itemGap),
                    child: PermissionWarningBanner(
                      icon: Icons.notifications_off_rounded,
                      title: 'إذن الإشعارات غير مفعّل',
                      subtitle:
                          'لن تصلك تنبيهات مكالمات العون العاجلة أو المواقع المُشاركة عند إغلاق التطبيق حتى تفعيل الإشعارات.',
                      actionLabel: 'تفعيل الإشعارات',
                      actionHint: _notificationPermissionState ==
                              NotificationPermissionState.permanentlyDenied
                          ? 'يفتح إعدادات التطبيق لتفعيل الإشعارات'
                          : 'يطلب منح إذن الإشعارات لاستقبال مكالمات العون العاجلة',
                      onAction: _requestingNotificationPermission
                          ? null
                          : _enableNotifications,
                    ),
                  )
                else
                  const SizedBox.shrink(),

                if (!_canUseFullScreenIntent)
                  Padding(
                    padding: const EdgeInsets.only(top: FamilyDesign.itemGap),
                    child: PermissionWarningBanner(
                      icon: Icons.screen_lock_portrait_rounded,
                      title: 'ظهور المكالمات فوق شاشة القفل غير مفعّل',
                      subtitle:
                          'على أندرويد 14 فأحدث، فعّل إذن إشعارات ملء الشاشة لتوقظ مكالمات العون الشاشة المقفلة وتعرض أزرار الرد والرفض فوراً.',
                      actionLabel: 'تفعيل ظهور المكالمات فوق شاشة القفل',
                      actionHint:
                          'يفتح إعدادات أندرويد لتفعيل ظهور مكالمات العون فوق شاشة القفل بنقرة واحدة',
                      onAction: _openingFullScreenIntentSettings
                          ? null
                          : _openFullScreenIntentSettings,
                    ),
                  )
                else
                  const SizedBox.shrink(),

                const SizedBox(height: FamilyDesign.itemGap),

                // بطاقة الاسم الظاهر
                FamilyCard(
                  child: Row(
                    children: [
                      ExcludeSemantics(
                        child: Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: extras.surfaceElevated,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Icon(
                            Icons.badge_outlined,
                            color: scheme.primary,
                            size: 24,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: MergeSemantics(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'اسمك الظاهر عند المساعدة',
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontSize: 14,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                _service.helperName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.titleMedium?.copyWith(
                                  fontSize: 18,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      Semantics(
                        button: true,
                        label: 'تعديل اسمك الظاهر عند المساعدة',
                        excludeSemantics: true,
                        child: TextButton(
                          style: TextButton.styleFrom(
                            foregroundColor: scheme.primary,
                            minimumSize:
                                const Size(48, FamilyDesign.minTapTarget),
                          ),
                          onPressed: _editHelperNameDialog,
                          child: const Text('تعديل'),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: FamilyDesign.sectionGap),

                if (!hasFamily) ...[
                  FamilyEmptyCard(
                    icon: Icons.group_add_outlined,
                    title: 'لم تنضم إلى دائرة عائلة بعد',
                    subtitle:
                        'أدخل رمز الدعوة الذي أرسله لك الكفيف لتبدأ باستقبال طلبات المساعدة والمواقع الجغرافية.',
                    action: FamilyActionButton(
                      icon: Icons.group_add_outlined,
                      label: 'الانضمام برمز الدعوة',
                      hint: 'يفتح نافذة إدخال رمز الدعوة العائلي',
                      tone: FamilyButtonTone.primary,
                      minHeight: FamilyDesign.secondaryButtonHeight,
                      onPressed: _joinWithCodeDialog,
                    ),
                  ),
                ] else ...[
                  // ----------------------------------------------------------
                  // 1) قسم الموقع الجغرافي المُشارك الحيّ (Live Proof)
                  // ----------------------------------------------------------
                  const FamilySectionHeader(title: 'الموقع الجغرافي المُشارك'),
                  const SizedBox(height: FamilyDesign.itemGap),
                  StreamBuilder<List<SharedLocationModel>>(
                    key: const ValueKey<String>('helper_locations_stream'),
                    stream: _locationsStream,
                    builder: (context, locSnapshot) {
                      if (locSnapshot.hasError) {
                        return FamilyErrorCard(
                          message:
                              'تعذر تحميل الموقع الجغرافي المُشارك حالياً. تحقق من الاتصال بالإنترنت.',
                          onRetry: () {
                            setState(
                              () => _syncStreams(familyId, force: true),
                            );
                          },
                        );
                      }

                      if (locSnapshot.connectionState ==
                              ConnectionState.waiting &&
                          !locSnapshot.hasData) {
                        return const FamilyLoadingCard(
                          message: 'جارٍ متابعة الموقع الجغرافي المُشارك…',
                        );
                      }

                      final locations = List<SharedLocationModel>.from(
                        locSnapshot.data ?? const <SharedLocationModel>[],
                      )..sort((a, b) => b.sentAt.compareTo(a.sentAt));

                      _handleLocationSnapshot(locations);

                      final visibleLocations = locations
                          .where(
                            (l) => !_dismissedLocationIds.contains(l.locationId),
                          )
                          .toList();

                      if (locations.isEmpty) {
                        return const FamilyEmptyCard(
                          icon: Icons.location_off_outlined,
                          title: 'لم تتم مشاركة موقع جغرافي بعد',
                          subtitle:
                              'عندما يرسل أحد أفراد العائلة موقعه الجغرافي سيظهر هنا فوراً مع زر فتحه في خرائط جوجل.',
                        );
                      }

                      if (visibleLocations.isEmpty) {
                        return FamilyEmptyCard(
                          icon: Icons.visibility_off_outlined,
                          title: 'تم إخفاء بطاقة الموقع السابقة',
                          subtitle:
                              'سيظهر أي موقع جغرافي جديد يُشارك من عائلتك هنا تلقائياً.',
                          action: FamilyActionButton(
                            icon: Icons.history_rounded,
                            label: 'إظهار آخر موقع معروف',
                            hint: 'يعيد عرض بطاقات المواقع التي تم إخفاؤها',
                            tone: FamilyButtonTone.secondary,
                            minHeight: FamilyDesign.secondaryButtonHeight,
                            onPressed: _restoreDismissedLocations,
                          ),
                        );
                      }

                      final latest = visibleLocations.first;
                      final recentOlder =
                          visibleLocations.skip(1).take(2).toList();
                      return Column(
                        children: [
                          SharedLocationCard(
                            key: ValueKey<String>(latest.locationId),
                            location: latest,
                            isLatest: true,
                            nowOverride: widget.nowOverride,
                            onOpenMaps: widget.onOpenMapsOverride,
                            onDismiss: () => _dismissLocationCard(latest),
                          ),
                          for (final older in recentOlder) ...[
                            const SizedBox(height: FamilyDesign.itemGap),
                            SharedLocationCard(
                              key: ValueKey<String>(older.locationId),
                              location: older,
                              isLatest: false,
                              nowOverride: widget.nowOverride,
                              onOpenMaps: widget.onOpenMapsOverride,
                              onDismiss: () => _dismissLocationCard(older),
                            ),
                          ],
                        ],
                      );
                    },
                  ),

                  const SizedBox(height: FamilyDesign.sectionGap),

                  // ----------------------------------------------------------
                  // 2) قسم سجل مكالمات العون الكامل (الأحدث أولاً، جميع الحالات)
                  // ----------------------------------------------------------
                  StreamBuilder<List<HelpRequestModel>>(
                    key: const ValueKey<String>('helper_requests_stream'),
                    stream: _requestsStream,
                    builder: (context, snapshot) {
                      final requests = List<HelpRequestModel>.from(
                        snapshot.data ?? const <HelpRequestModel>[],
                      )..sort((a, b) => b.createdAt.compareTo(a.createdAt));

                      // عند استخدام بث مُحقون (مثل الاختبارات) أو كبديل متزامن مع المستمع العالمي:
                      // نستخدم نفس آلية منع التكرار المركزية في FamilyHelpService حتى لا تُفتح النافذة مرتين أبداً.
                      if (available && !_service.isIncomingSheetOpen) {
                        final now = widget.nowOverride ?? DateTime.now();
                        for (final r in requests) {
                          final targetId = r.targetMemberId?.trim() ?? '';
                          final isForMe = targetId.isEmpty ||
                              targetId == (_service.uid?.trim() ?? '');
                          if (r.status == HelpRequestStatus.pending &&
                              !now.isAfter(r.expiresAt) &&
                              r.blindUserId != _service.uid &&
                              isForMe &&
                              _service.tryMarkIncomingRequestAutoHandled(
                                r.requestId,
                              )) {
                            final callerDisplayName = resolveCallPersonName(
                              r,
                              currentUid: _service.uid,
                              memberNames: nameMap,
                            );
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted && !_service.isIncomingSheetOpen) {
                                _openRequestSheet(
                                  r,
                                  callerDisplayName: callerDisplayName,
                                );
                              }
                            });
                            break;
                          }
                        }
                      }

                      final hasDeletable = requests.any(
                        (r) => canDeleteHelpCallHistoryEntry(
                          r,
                          now: widget.nowOverride,
                        ),
                      );

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          FamilySectionHeader(
                            title: requests.isEmpty
                                ? 'سجل مكالمات العون'
                                : 'سجل مكالمات العون (${requests.length})',
                          ),
                          if (hasDeletable) ...[
                            const SizedBox(height: FamilyDesign.itemGap),
                            ClearHistoryHeaderButton(
                              isBusy: _clearingHistory,
                              onPressed: _clearingHistory
                                  ? null
                                  : () => _confirmAndClearHistory(requests),
                            ),
                          ],
                          const SizedBox(height: FamilyDesign.itemGap),
                          if (snapshot.hasError)
                            FamilyErrorCard(
                              message:
                                  'تعذر تحميل سجل مكالمات العون. تحقق من الاتصال بالإنترنت وحاول مرة أخرى.',
                              onRetry: () {
                                setState(
                                  () => _syncStreams(familyId, force: true),
                                );
                              },
                            )
                          else if (snapshot.connectionState ==
                                  ConnectionState.waiting &&
                              !snapshot.hasData)
                            const FamilyLoadingCard(
                              message: 'جارٍ تحميل سجل مكالمات العون…',
                            )
                          else if (requests.isEmpty)
                            const FamilyEmptyCard(
                              icon: Icons.notifications_none_rounded,
                              title: 'لا توجد مكالمات مساعدة في السجل حالياً',
                              subtitle:
                                  'عند إرسال أو استقبال طلبات مساعدة ستظهر جميعها هنا مرتّبة من الأحدث إلى الأقدم.',
                            )
                          else
                            Column(
                              children: [
                                for (final req in requests) ...[
                                  Builder(
                                    builder: (context) {
                                      final presentation =
                                          resolveHelpCallStatus(
                                        req,
                                        now: widget.nowOverride,
                                      );
                                      final personName = resolveCallPersonName(
                                        req,
                                        currentUid: _service.uid,
                                        memberNames: nameMap,
                                      );
                                      final responder =
                                          req.acceptedByName?.trim() ?? '';
                                      final secondaryNote =
                                          responder.isNotEmpty &&
                                                  responder != personName
                                              ? 'استجاب: $responder'
                                              : null;
                                      final isActionable =
                                          presentation.effectiveStatus ==
                                                  HelpRequestStatus.pending ||
                                              presentation.effectiveStatus ==
                                                  HelpRequestStatus.accepted ||
                                              presentation.effectiveStatus ==
                                                  HelpRequestStatus
                                                      .blindApproved ||
                                              presentation.effectiveStatus ==
                                                  HelpRequestStatus.connected;
                                      final canDelete =
                                          canDeleteHelpCallHistoryEntry(
                                        req,
                                        now: widget.nowOverride,
                                      );

                                      return HelpCallHistoryCard(
                                        key: ValueKey<String>(req.requestId),
                                        request: req,
                                        personName: personName,
                                        secondarySubtitle: secondaryNote,
                                        isActionable: isActionable,
                                        isDeleting: _deletingHistoryIds
                                            .contains(req.requestId),
                                        onDeleteTap:
                                            canDelete && !_clearingHistory
                                                ? () =>
                                                    _confirmAndDeleteHistoryEntry(
                                                      req,
                                                    )
                                                : null,
                                        nowOverride: widget.nowOverride,
                                        onActionTap: isActionable
                                            ? () => _openRequestSheet(
                                                  req,
                                                  callerDisplayName: personName,
                                                )
                                            : null,
                                      );
                                    },
                                  ),
                                  const SizedBox(height: FamilyDesign.itemGap),
                                ],
                              ],
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _EditHelperNameDialog extends StatefulWidget {
  const _EditHelperNameDialog({required this.initialName});

  final String initialName;

  @override
  State<_EditHelperNameDialog> createState() => _EditHelperNameDialogState();
}

class _EditHelperNameDialogState extends State<_EditHelperNameDialog> {
  late final TextEditingController _ctrl;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.initialName);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _ctrl.text.trim();
    if (name.isEmpty) {
      const msg = 'يرجى إدخال اسم صحيح.';
      setState(() => _errorText = msg);
      TtsHapticService.instance.feedback(msg, kind: HapticKind.warning);
      return;
    }
    Navigator.of(context, rootNavigator: true).pop<String>(name);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
        side: BorderSide(color: FamilyDesign.subtleBorder(context)),
      ),
      title: const Text('اسمك الظاهر عند المساعدة'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _ctrl,
              autofocus: true,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              style: theme.textTheme.bodyLarge,
              decoration: const InputDecoration(labelText: 'الاسم'),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _errorText!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.error,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: BasiraThemeExtras.of(context).subtleText,
            minimumSize: const Size(64, FamilyDesign.minTapTarget),
          ),
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          child: const Text('إلغاء'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(96, FamilyDesign.minTapTarget),
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
            ),
          ),
          onPressed: _submit,
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}

class _JoinFamilyCodeDialog extends StatefulWidget {
  const _JoinFamilyCodeDialog();

  @override
  State<_JoinFamilyCodeDialog> createState() => _JoinFamilyCodeDialogState();
}

class _JoinFamilyCodeDialogState extends State<_JoinFamilyCodeDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final code = FamilyHelpService.normalizeInviteCode(_ctrl.text);
    if (code.length < 4) {
      const msg = 'يرجى إدخال رمز دعوة صحيح (4 أحرف أو أرقام على الأقل).';
      setState(() {
        _errorText = msg;
      });
      TtsHapticService.instance.feedback(msg, kind: HapticKind.warning);
      return;
    }
    Navigator.of(context, rootNavigator: true).pop<String>(code);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
        side: BorderSide(color: FamilyDesign.subtleBorder(context)),
      ),
      title: const Text('الانضمام إلى دائرة عائلة'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _ctrl,
              autofocus: true,
              obscureText: false,
              autocorrect: false,
              enableSuggestions: false,
              textDirection: TextDirection.ltr,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              style: theme.textTheme.titleLarge?.copyWith(
                color: scheme.onSurface,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: 3,
              ),
              decoration: const InputDecoration(
                labelText: 'رمز الدعوة',
                hintText: 'مثال: A7K9M2',
                prefixIcon: Icon(Icons.vpn_key_rounded),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _errorText!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.error,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: BasiraThemeExtras.of(context).subtleText,
            minimumSize: const Size(64, FamilyDesign.minTapTarget),
          ),
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          child: const Text('إلغاء'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(96, FamilyDesign.minTapTarget),
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
            ),
          ),
          onPressed: _submit,
          child: const Text('انضمام'),
        ),
      ],
    );
  }
}
