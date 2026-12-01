import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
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
  Stream<QuerySnapshot<Map<String, dynamic>>>? _requestsStream;

  @override
  void initState() {
    super.initState();
    _syncStream(_service.familyId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tts.speak(
        _service.isAvailable
            ? 'لوحة فرد العائلة. أنت متاح الآن لاستقبال طلبات المساعدة.'
            : 'لوحة فرد العائلة. أنت غير متاح حالياً.',
      );
    });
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
    _requestsStream = FirebaseFirestore.instance
        .collection('help_requests')
        .where('familyId', isEqualTo: familyId)
        .limit(20)
        .snapshots();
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
    final ctrl = TextEditingController(text: _service.helperName);
    String? errorText;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            void submit() {
              if (ctrl.text.trim().isEmpty) {
                setDialogState(() {
                  errorText = 'يرجى إدخال اسم صحيح.';
                });
                return;
              }
              Navigator.of(ctx).pop(true);
            }

            return AlertDialog(
              backgroundColor: scheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
                side: BorderSide(color: FamilyDesign.subtleBorder(ctx)),
              ),
              title: const Text('اسمك الظاهر للكفيف'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: ctrl,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => submit(),
                      style: theme.textTheme.bodyLarge,
                      decoration: const InputDecoration(labelText: 'الاسم'),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        errorText!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.error,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    minimumSize: const Size(64, FamilyDesign.minTapTarget),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('إلغاء'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(96, FamilyDesign.minTapTarget),
                    backgroundColor: scheme.primary,
                    foregroundColor: scheme.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(FamilyDesign.buttonRadius),
                    ),
                  ),
                  onPressed: submit,
                  child: const Text('حفظ'),
                ),
              ],
            );
          },
        );
      },
    );

    final name = ctrl.text.trim();
    ctrl.dispose();
    if (saved != true || name.isEmpty) return;
    await _service.setHelperName(name);
    if (!mounted) return;
    _tts.feedback('تم حفظ اسمك: $name', kind: HapticKind.success);
  }

  Future<void> _joinWithCodeDialog() async {
    final ctrl = TextEditingController();
    String? errorText;

    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            void submit() {
              if (ctrl.text.trim().length < 4) {
                setDialogState(() {
                  errorText = 'يرجى إدخال رمز دعوة صحيح (4 أحرف على الأقل).';
                });
                return;
              }
              Navigator.of(ctx).pop(true);
            }

            return AlertDialog(
              backgroundColor: scheme.surface,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
                side: BorderSide(color: FamilyDesign.subtleBorder(ctx)),
              ),
              title: const Text('الانضمام إلى دائرة عائلة'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    TextField(
                      controller: ctrl,
                      autofocus: true,
                      textDirection: TextDirection.ltr,
                      textCapitalization: TextCapitalization.characters,
                      textInputAction: TextInputAction.done,
                      onSubmitted: (_) => submit(),
                      style: theme.textTheme.bodyLarge,
                      decoration:
                          const InputDecoration(labelText: 'رمز الدعوة'),
                    ),
                    if (errorText != null) ...[
                      const SizedBox(height: 10),
                      Text(
                        errorText!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: scheme.error,
                          fontSize: 15,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.textSecondary,
                    minimumSize: const Size(64, FamilyDesign.minTapTarget),
                  ),
                  onPressed: () => Navigator.of(ctx).pop(false),
                  child: const Text('إلغاء'),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    minimumSize: const Size(96, FamilyDesign.minTapTarget),
                    backgroundColor: scheme.primary,
                    foregroundColor: scheme.onPrimary,
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(FamilyDesign.buttonRadius),
                    ),
                  ),
                  onPressed: submit,
                  child: const Text('انضمام'),
                ),
              ],
            );
          },
        );
      },
    );

    final code = ctrl.text;
    ctrl.dispose();
    if (go != true) return;

    final ok = await _service.joinWithCode(code);
    if (!mounted) return;
    if (ok) {
      setState(() => _syncStream(_service.familyId, force: true));
    }
    _tts.feedback(
      ok
          ? 'تم الانضمام إلى دائرة العائلة بنجاح.'
          : (_service.lastError ?? 'تعذر الانضمام. تأكد من صحة الرمز.'),
      kind: ok ? HapticKind.success : HapticKind.warning,
    );
  }

  void _openRequestSheet(HelpRequestModel request) {
    IncomingHelpRequestSheet.show(
      context,
      request: request,
      blindUserName: 'أحد أفراد العائلة',
    );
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

    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final available = _service.isAvailable;
        final familyId = _service.familyId;
        _syncStream(familyId);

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
                // بطاقة حالة التوفر
                Semantics(
                  toggled: available,
                  label: available
                      ? 'متاح لاستقبال طلبات المساعدة'
                      : 'غير متاح الآن',
                  hint: 'اضغط لتبديل حالة التوفر لاستقبال طلبات المساعدة',
                  child: FamilyCard(
                    padding: EdgeInsets.zero,
                    borderColor: available
                        ? AppColors.success.withValues(alpha: 0.45)
                        : FamilyDesign.subtleBorder(context),
                    child: SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      value: available,
                      onChanged: _toggleAvailability,
                      activeThumbColor: scheme.onPrimary,
                      activeTrackColor: AppColors.success,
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
                                ? AppColors.success
                                : AppColors.textSecondary,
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
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: AppColors.surfaceHigh,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Icon(
                          Icons.badge_outlined,
                          color: scheme.primary,
                          size: 24,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'اسمك الظاهر للكفيف',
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
                      TextButton(
                        style: TextButton.styleFrom(
                          foregroundColor: scheme.primary,
                          minimumSize: const Size(48, FamilyDesign.minTapTarget),
                        ),
                        onPressed: _editHelperNameDialog,
                        child: const Text('تعديل'),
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

                      // فتح حوار الاستلام تلقائياً عند وجود طلب جديد قيد الانتظار
                      if (available) {
                        for (final r in requests) {
                          if (r.status == HelpRequestStatus.pending &&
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
        return 'بانتظار موافقة الكفيف';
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
    switch (status) {
      case HelpRequestStatus.pending:
        return scheme.primary;
      case HelpRequestStatus.accepted:
      case HelpRequestStatus.blindApproved:
      case HelpRequestStatus.connected:
        return AppColors.success;
      case HelpRequestStatus.timeout:
      case HelpRequestStatus.cancelled:
        return scheme.error;
      case HelpRequestStatus.ended:
        return AppColors.textSecondary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDirect = request.targetMemberId != null;
    final typeText = isDirect ? 'طلب مساعدة مباشر' : 'طلب مساعدة عام';
    final statusText = _statusText(request.status);
    final statusColor = _statusColor(context, request.status);
    final isActionable = request.status == HelpRequestStatus.pending ||
        request.status == HelpRequestStatus.accepted ||
        request.status == HelpRequestStatus.blindApproved ||
        request.status == HelpRequestStatus.connected;

    return FamilyCard(
      borderColor: request.status == HelpRequestStatus.pending
          ? statusColor.withValues(alpha: 0.5)
          : FamilyDesign.subtleBorder(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: AppColors.surfaceHigh,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  request.status == HelpRequestStatus.pending
                      ? Icons.notifications_active_outlined
                      : Icons.support_agent_outlined,
                  color: statusColor,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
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
            ],
          ),
          if (isActionable) ...[
            const SizedBox(height: 14),
            FamilyActionButton(
              icon: Icons.open_in_new_rounded,
              label: request.status == HelpRequestStatus.pending
                  ? 'عرض الطلب والرد'
                  : 'متابعة الجلسة',
              hint: 'يفتح نافذة تفاصيل طلب المساعدة',
              tone: request.status == HelpRequestStatus.pending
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
