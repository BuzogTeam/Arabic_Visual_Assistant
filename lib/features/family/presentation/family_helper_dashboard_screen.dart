import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../theme/app_theme.dart';
import 'incoming_help_request_sheet.dart';
import 'widgets/family_ui_components.dart';

/// شاشة الانضمام والاستقبال لفرد العائلة / المتطوع.
class FamilyHelperDashboardScreen extends StatefulWidget {
  const FamilyHelperDashboardScreen({super.key});

  @override
  State<FamilyHelperDashboardScreen> createState() =>
      _FamilyHelperDashboardScreenState();
}

class _FamilyHelperDashboardScreenState
    extends State<FamilyHelperDashboardScreen> {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  final Set<String> _autoOpenedRequestIds = <String>{};
  String? _streamFamilyId;
  bool _useOrderedQuery = true;
  bool _isSheetOpen = false;
  Stream<QuerySnapshot<Map<String, dynamic>>>? _requestsStream;

  @override
  void initState() {
    super.initState();
    _syncStream(_service.familyId);
    _service.addListener(_onServiceChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tts.speak(
        _service.isAvailable
            ? 'لوحة فرد العائلة. أنت متاح الآن لاستقبال طلبات المساعدة.'
            : 'لوحة فرد العائلة. أنت غير متاح حالياً.',
      );
    });
  }

  void _onServiceChanged() {
    if (!mounted) return;
    if (_streamFamilyId != _service.familyId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _streamFamilyId == _service.familyId) return;
        setState(() {
          _useOrderedQuery = true;
          _syncStream(_service.familyId, force: true);
        });
      });
    }
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChanged);
    super.dispose();
  }

  void _syncStream(String? familyId, {bool force = false}) {
    if (!force && _streamFamilyId == familyId && _requestsStream != null) {
      return;
    }
    _streamFamilyId = familyId;
    if (familyId == null) {
      _requestsStream = null;
      return;
    }
    Query<Map<String, dynamic>> query = FirebaseFirestore.instance
        .collection('help_requests')
        .where('familyId', isEqualTo: familyId);
    if (_useOrderedQuery) {
      query = query.orderBy('createdAt', descending: true);
    }
    _requestsStream = query.limit(20).snapshots();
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
        _useOrderedQuery = true;
        _syncStream(_service.familyId, force: true);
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

  Future<void> _openRequestSheet(HelpRequestModel request) async {
    if (_isSheetOpen || !mounted) return;
    _isSheetOpen = true;
    try {
      await IncomingHelpRequestSheet.show(
        context,
        request: request,
        blindUserName: 'أحد أفراد العائلة',
      );
    } finally {
      _isSheetOpen = false;
    }
  }

  HelpRequestModel _fromDoc(DocumentSnapshot<Map<String, dynamic>> doc) {
    final data = doc.data() ?? <String, dynamic>{};
    DateTime parseDate(dynamic v) {
      if (v is Timestamp) return v.toDate();
      if (v is int) return DateTime.fromMillisecondsSinceEpoch(v);
      return DateTime.now();
    }

    return HelpRequestModel(
      requestId: doc.id,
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
      createdAt: parseDate(data['createdAt']),
      expiresAt: parseDate(data['expiresAt']),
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
        final familyId = _service.familyId;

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

                if (familyId == null) ...[
                  FamilyEmptyCard(
                    icon: Icons.group_add_outlined,
                    title: 'لم تنضم إلى دائرة عائلة بعد',
                    subtitle:
                        'أدخل رمز الدعوة الذي أرسله لك الكفيف لتبدأ باستقبال طلبات المساعدة.',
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
                  const FamilySectionHeader(title: 'طلبات المساعدة'),
                  const SizedBox(height: FamilyDesign.itemGap),
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: _requestsStream,
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        final errStr = snapshot.error.toString().toLowerCase();
                        // في حال عدم إنشاء الفهرس المركب بعد في Firestore، ننتقل تلقائياً للاستعلام البديل مع الترتيب محلياً.
                        if (_useOrderedQuery &&
                            (errStr.contains('failed-precondition') ||
                                errStr.contains('index'))) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted) return;
                            setState(() {
                              _useOrderedQuery = false;
                              _syncStream(familyId, force: true);
                            });
                          });
                          return const FamilyLoadingCard(
                            message: 'جارٍ تحميل طلبات المساعدة…',
                          );
                        }
                        return FamilyErrorCard(
                          message:
                              'تعذر تحميل طلبات المساعدة. تحقق من الاتصال بالإنترنت وحاول مرة أخرى.',
                          onRetry: () {
                            setState(() => _syncStream(familyId, force: true));
                          },
                        );
                      }

                      if (snapshot.connectionState == ConnectionState.waiting &&
                          !snapshot.hasData) {
                        return const FamilyLoadingCard(
                          message: 'جارٍ تحميل طلبات المساعدة…',
                        );
                      }

                      final docs = snapshot.data?.docs ?? const [];
                      final requests = docs.map(_fromDoc).toList()
                        ..sort((a, b) => b.createdAt.compareTo(a.createdAt));

                      // فتح حوار الاستلام تلقائياً عند وجود طلب جديد قيد الانتظار وغير منتهي المهلة
                      if (available && !_isSheetOpen) {
                        final now = DateTime.now();
                        for (final r in requests) {
                          if (r.status == HelpRequestStatus.pending &&
                              !now.isAfter(r.expiresAt) &&
                              r.blindUserId != _service.uid &&
                              !_autoOpenedRequestIds.contains(r.requestId)) {
                            _autoOpenedRequestIds.add(r.requestId);
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (mounted) _openRequestSheet(r);
                            });
                            break;
                          }
                        }
                      }

                      if (requests.isEmpty) {
                        return const FamilyEmptyCard(
                          icon: Icons.notifications_none_rounded,
                          title: 'لا توجد طلبات مساعدة حالياً',
                          subtitle:
                              'عند إرسال طلب جديد من العائلة سيظهر هنا فوراً.',
                        );
                      }

                      return Column(
                        children: [
                          for (final req in requests) ...[
                            _RequestCard(
                              key: ValueKey<String>(req.requestId),
                              request: req,
                              onTap: () => _openRequestSheet(req),
                            ),
                            const SizedBox(height: FamilyDesign.itemGap),
                          ],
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

class _RequestCard extends StatelessWidget {
  const _RequestCard({
    super.key,
    required this.request,
    required this.onTap,
  });

  final HelpRequestModel request;
  final VoidCallback onTap;

  String _statusText(HelpRequestStatus status) {
    switch (status) {
      case HelpRequestStatus.pending:
        return 'بانتظار الاستجابة';
      case HelpRequestStatus.accepted:
        return 'بانتظار الموافقة';
      case HelpRequestStatus.blindApproved:
      case HelpRequestStatus.connected:
        return 'جلسة جارية';
      case HelpRequestStatus.timeout:
        return 'انتهت المهلة';
      case HelpRequestStatus.ended:
        return 'منتهية';
      case HelpRequestStatus.cancelled:
        return 'ملغاة';
    }
  }

  Color _statusColor(BuildContext context, HelpRequestStatus status) {
    final scheme = Theme.of(context).colorScheme;
    final extras = BasiraThemeExtras.of(context);
    switch (status) {
      case HelpRequestStatus.pending:
        return scheme.primary;
      case HelpRequestStatus.accepted:
      case HelpRequestStatus.blindApproved:
      case HelpRequestStatus.connected:
        return extras.success;
      case HelpRequestStatus.timeout:
      case HelpRequestStatus.cancelled:
        return scheme.error;
      case HelpRequestStatus.ended:
        return extras.subtleText;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDirect = request.targetMemberId != null;
    final typeText = isDirect ? 'طلب مساعدة مباشر' : 'طلب مساعدة عام';
    final effectiveStatus = (request.status == HelpRequestStatus.pending &&
            DateTime.now().isAfter(request.expiresAt))
        ? HelpRequestStatus.timeout
        : request.status;
    final statusText = _statusText(effectiveStatus);
    final statusColor = _statusColor(context, effectiveStatus);
    final isActionable = effectiveStatus == HelpRequestStatus.pending ||
        effectiveStatus == HelpRequestStatus.accepted ||
        effectiveStatus == HelpRequestStatus.blindApproved ||
        effectiveStatus == HelpRequestStatus.connected;

    return FamilyCard(
      borderColor: effectiveStatus == HelpRequestStatus.pending
          ? statusColor.withValues(alpha: 0.5)
          : FamilyDesign.subtleBorder(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(
                    color: BasiraThemeExtras.of(context).surfaceElevated,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Icon(
                    effectiveStatus == HelpRequestStatus.pending
                        ? Icons.notifications_active_outlined
                        : Icons.support_agent_outlined,
                    color: statusColor,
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
                        typeText,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      FamilyStatusBadge(
                        label: statusText,
                        color: statusColor,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (isActionable) ...[
            const SizedBox(height: 14),
            FamilyActionButton(
              icon: Icons.open_in_new_rounded,
              label: effectiveStatus == HelpRequestStatus.pending
                  ? 'عرض الطلب والرد'
                  : 'متابعة الجلسة',
              hint: 'يفتح نافذة تفاصيل طلب المساعدة',
              tone: effectiveStatus == HelpRequestStatus.pending
                  ? FamilyButtonTone.primary
                  : FamilyButtonTone.secondary,
              minHeight: FamilyDesign.secondaryButtonHeight,
              onPressed: onTap,
            ),
          ],
        ],
      ),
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
