import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../theme/app_theme.dart';
import '../data/family_formatters.dart';
import '../data/family_remote_repository.dart';
import '../data/services/fcm_call_notification_service.dart';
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
  });

  final String? familyIdOverride;
  final Stream<List<HelpRequestModel>>? helpHistoryStreamOverride;
  final Stream<List<SharedLocationModel>>? sharedLocationsStreamOverride;
  final Stream<Map<String, String>>? memberNamesStreamOverride;
  final Future<void> Function(SharedLocationModel location)?
      onNewLocationArrival;
  final Future<bool> Function(Uri uri)? onOpenMapsOverride;
  final DateTime? nowOverride;

  @override
  State<FamilyHelperDashboardScreen> createState() =>
      _FamilyHelperDashboardScreenState();
}

class _FamilyHelperDashboardScreenState
    extends State<FamilyHelperDashboardScreen> {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  final Set<String> _autoOpenedRequestIds = <String>{};
  final Set<String> _seenLocationIds = <String>{};
  final Set<String> _deletingHistoryIds = <String>{};
  bool _clearingHistory = false;
  bool _locationsSeeded = false;
  String? _streamFamilyId;
  bool _isSheetOpen = false;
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
    _syncStreams(_effectiveFamilyId, force: true);
    _service.addListener(_onServiceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tts.speak(
        _service.isAvailable
            ? 'لوحة فرد العائلة. أنت متاح الآن لاستقبال طلبات المساعدة والمواقع الجغرافية.'
            : 'لوحة فرد العائلة. أنت غير متاح حالياً.',
      );
    });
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
  void dispose() {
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
    _memberNamesSub?.cancel();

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
    if (_isSheetOpen || !mounted) return;
    _isSheetOpen = true;
    try {
      await IncomingHelpRequestSheet.show(
        context,
        request: request,
        blindUserName: callerDisplayName,
      );
    } finally {
      _isSheetOpen = false;
    }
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

                      if (locations.isEmpty) {
                        return const FamilyEmptyCard(
                          icon: Icons.location_off_outlined,
                          title: 'لم تتم مشاركة موقع جغرافي بعد',
                          subtitle:
                              'عندما يرسل أحد أفراد العائلة موقعه الجغرافي سيظهر هنا فوراً مع زر فتحه في خرائط جوجل.',
                        );
                      }

                      final latest = locations.first;
                      final recentOlder = locations.skip(1).take(2).toList();
                      return Column(
                        children: [
                          SharedLocationCard(
                            key: ValueKey<String>(latest.locationId),
                            location: latest,
                            isLatest: true,
                            onOpenMaps: widget.onOpenMapsOverride,
                          ),
                          for (final older in recentOlder) ...[
                            const SizedBox(height: FamilyDesign.itemGap),
                            SharedLocationCard(
                              key: ValueKey<String>(older.locationId),
                              location: older,
                              isLatest: false,
                              onOpenMaps: widget.onOpenMapsOverride,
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
                    stream: _requestsStream,
                    builder: (context, snapshot) {
                      final requests = List<HelpRequestModel>.from(
                        snapshot.data ?? const <HelpRequestModel>[],
                      )..sort((a, b) => b.createdAt.compareTo(a.createdAt));

                      // فتح حوار الاستلام تلقائياً عند وجود طلب جديد قيد الانتظار وغير منتهي المهلة
                      if (available && !_isSheetOpen) {
                        final now = widget.nowOverride ?? DateTime.now();
                        for (final r in requests) {
                          if (r.status == HelpRequestStatus.pending &&
                              !now.isAfter(r.expiresAt) &&
                              r.blindUserId != _service.uid &&
                              !_autoOpenedRequestIds.contains(r.requestId)) {
                            _autoOpenedRequestIds.add(r.requestId);
                            final callerDisplayName = resolveCallPersonName(
                              r,
                              currentUid: _service.uid,
                              memberNames: nameMap,
                            );
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) {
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
