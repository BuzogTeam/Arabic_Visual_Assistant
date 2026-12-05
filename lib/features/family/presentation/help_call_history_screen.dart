import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../data/family_formatters.dart';
import '../data/family_remote_repository.dart';
import 'widgets/family_ui_components.dart';
import 'widgets/help_call_history_card.dart';

/// شاشة «سجل مكالمات العون» الكاملة (للكفيف أو أفراد العائلة).
///
/// تعرض جميع المكالمات التاريخية الأحدث أولاً بدون تصفية للحالات
/// (منتهية، ملغية، فائتة، مرفوضة، جارية / قيد الانتظار) وبدون الحاجة لفهرس مركب.
class HelpCallHistoryScreen extends StatefulWidget {
  const HelpCallHistoryScreen({
    super.key,
    this.historyStreamOverride,
    this.memberNamesStreamOverride,
    this.currentUidOverride,
    this.familyIdOverride,
    this.nowOverride,
  });

  final Stream<List<HelpRequestModel>>? historyStreamOverride;
  final Stream<Map<String, String>>? memberNamesStreamOverride;
  final String? currentUidOverride;
  final String? familyIdOverride;
  final DateTime? nowOverride;

  @override
  State<HelpCallHistoryScreen> createState() => _HelpCallHistoryScreenState();
}

class _HelpCallHistoryScreenState extends State<HelpCallHistoryScreen> {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  Stream<List<HelpRequestModel>>? _historyStream;
  StreamSubscription<Map<String, String>>? _memberNamesSub;
  Map<String, String> _memberNames = const <String, String>{};
  String? _streamKey;
  final Set<String> _deletingIds = <String>{};
  bool _clearingAll = false;

  String? get _effectiveUid => widget.currentUidOverride ?? _service.uid;
  String? get _effectiveFamilyId =>
      widget.familyIdOverride ?? _service.familyId;

  Future<void> _confirmAndDeleteEntry(HelpRequestModel request) async {
    if (_clearingAll || _deletingIds.contains(request.requestId)) return;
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

    setState(() => _deletingIds.add(request.requestId));
    final result = await _service.deleteHelpCallHistoryEntry(
      request,
      nowOverride: widget.nowOverride,
    );
    if (!mounted) return;

    setState(() => _deletingIds.remove(request.requestId));
    _tts.feedback(
      result.message,
      kind: result.isSuccess ? HapticKind.success : HapticKind.warning,
    );
    ScaffoldMessenger.maybeOf(context)?.showSnackBar(
      SnackBar(content: Text(result.message)),
    );
  }

  Future<void> _confirmAndClearAll(List<HelpRequestModel> records) async {
    if (_clearingAll || records.isEmpty) return;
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

    setState(() => _clearingAll = true);
    final result = await _service.clearHelpCallHistory(
      records,
      familyIdOverride: _effectiveFamilyId,
      uidOverride: _effectiveUid,
      nowOverride: widget.nowOverride,
    );
    if (!mounted) return;

    setState(() => _clearingAll = false);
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
    _syncStreams(force: true);
    _service.addListener(_onServiceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tts.speak('سجل مكالمات العون.');
    });
  }

  @override
  void didUpdateWidget(covariant HelpCallHistoryScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.historyStreamOverride != widget.historyStreamOverride ||
        oldWidget.memberNamesStreamOverride !=
            widget.memberNamesStreamOverride ||
        oldWidget.currentUidOverride != widget.currentUidOverride ||
        oldWidget.familyIdOverride != widget.familyIdOverride) {
      _syncStreams(force: true);
    }
  }

  void _onServiceChanged() {
    if (!mounted) return;
    final nextKey = '${_effectiveUid ?? ''}|${_effectiveFamilyId ?? ''}';
    if (nextKey != _streamKey) {
      setState(() => _syncStreams(force: true));
    }
  }

  void _syncStreams({bool force = false}) {
    final uid = _effectiveUid?.trim() ?? '';
    final familyId = _effectiveFamilyId?.trim() ?? '';
    final key = '$uid|$familyId';
    if (!force && key == _streamKey && _historyStream != null) return;
    _streamKey = key;

    if (widget.historyStreamOverride != null) {
      _historyStream = widget.historyStreamOverride;
    } else if (uid.isNotEmpty || familyId.isNotEmpty) {
      _historyStream = FamilyRemoteRepository.instance.streamUserHelpCallHistory(
        uid: uid,
        familyId: familyId.isNotEmpty ? familyId : null,
      );
    } else {
      _historyStream = null;
    }

    _memberNamesSub?.cancel();
    final namesStream = widget.memberNamesStreamOverride ??
        (familyId.isNotEmpty
            ? FamilyRemoteRepository.instance.streamFamilyMemberNameMap(familyId)
            : null);
    if (namesStream != null) {
      _memberNamesSub = namesStream.listen(
        (names) {
          if (!mounted) return;
          setState(() => _memberNames = names);
        },
        onError: (Object e) {
          debugPrint('HelpCallHistoryScreen memberNames error: $e');
        },
      );
    }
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

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    _memberNamesSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final uid = _effectiveUid?.trim() ?? '';
    final familyId = _effectiveFamilyId?.trim() ?? '';
    final hasIdentity =
        widget.historyStreamOverride != null || uid.isNotEmpty || familyId.isNotEmpty;

    return Scaffold(
      appBar: AppBar(
        title: const Text('سجل مكالمات العون'),
        leading: FamilyBackButton(
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: SafeArea(
        child: !hasIdentity
            ? const Padding(
                padding: EdgeInsets.all(FamilyDesign.pagePadding),
                child: FamilyEmptyCard(
                  icon: Icons.history_rounded,
                  title: 'لا توجد مكالمات عون مسجّلة بعد',
                  subtitle:
                      'عند إرسال أو استقبال طلبات المساعدة السحابية ستظهر جميعها هنا مرتّبة من الأحدث إلى الأقدم.',
                ),
              )
            : StreamBuilder<List<HelpRequestModel>>(
                stream: _historyStream,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return Padding(
                      padding: const EdgeInsets.all(FamilyDesign.pagePadding),
                      child: FamilyErrorCard(
                        message:
                            'تعذر تحميل سجل مكالمات العون. تحقق من الاتصال بالإنترنت وحاول مرة أخرى.',
                        onRetry: () {
                          setState(() => _syncStreams(force: true));
                        },
                      ),
                    );
                  }

                  if (snapshot.connectionState == ConnectionState.waiting &&
                      !snapshot.hasData) {
                    return const Padding(
                      padding: EdgeInsets.all(FamilyDesign.pagePadding),
                      child: FamilyLoadingCard(
                        message: 'جارٍ تحميل سجل مكالمات العون…',
                      ),
                    );
                  }

                  final requests = List<HelpRequestModel>.from(
                    snapshot.data ?? const <HelpRequestModel>[],
                  )..sort((a, b) => b.createdAt.compareTo(a.createdAt));

                  if (requests.isEmpty) {
                    return const Padding(
                      padding: EdgeInsets.all(FamilyDesign.pagePadding),
                      child: FamilyEmptyCard(
                        icon: Icons.history_rounded,
                        title: 'لا توجد مكالمات عون في السجل بعد',
                        subtitle:
                            'ستظهر هنا جميع المكالمات المنتهية والملغية والفائتة والمرفوضة والجارية تلقائياً.',
                      ),
                    );
                  }

                  final nameMap = _combinedMemberNames();
                  final hasDeletable = requests.any(
                    (r) => canDeleteHelpCallHistoryEntry(
                      r,
                      now: widget.nowOverride,
                    ),
                  );
                  return ListView.separated(
                    padding: const EdgeInsets.all(FamilyDesign.pagePadding),
                    itemCount: requests.length + 1,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: FamilyDesign.itemGap),
                    itemBuilder: (context, index) {
                      if (index == 0) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            FamilySectionHeader(
                              title: 'جميع المكالمات (${requests.length})',
                            ),
                            if (hasDeletable) ...[
                              const SizedBox(height: FamilyDesign.itemGap),
                              ClearHistoryHeaderButton(
                                isBusy: _clearingAll,
                                onPressed: _clearingAll
                                    ? null
                                    : () => _confirmAndClearAll(requests),
                              ),
                            ],
                          ],
                        );
                      }
                      final req = requests[index - 1];
                      final personName = resolveCallPersonName(
                        req,
                        currentUid: uid.isNotEmpty ? uid : null,
                        memberNames: nameMap,
                      );
                      final canDelete = canDeleteHelpCallHistoryEntry(
                        req,
                        now: widget.nowOverride,
                      );
                      return HelpCallHistoryCard(
                        key: ValueKey<String>(req.requestId),
                        request: req,
                        personName: personName,
                        isDeleting: _deletingIds.contains(req.requestId),
                        onDeleteTap: canDelete && !_clearingAll
                            ? () => _confirmAndDeleteEntry(req)
                            : null,
                        nowOverride: widget.nowOverride,
                      );
                    },
                  );
                },
              ),
      ),
    );
  }
}
