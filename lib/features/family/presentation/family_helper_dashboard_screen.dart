import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';
import 'incoming_help_request_sheet.dart';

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

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tts.speak(
        _service.isAvailable
            ? 'لوحة فرد العائلة. أنت متاح الآن لاستقبال طلبات المساعدة.'
            : 'لوحة فرد العائلة. أنت غير متاح حالياً.',
      );
    });
  }

  Future<void> _toggleAvailability(bool value) async {
    await _service.setAvailability(value);
    _tts.feedback(
      value
          ? 'تم التفعيل: متاح لاستقبال طلبات المساعدة.'
          : 'تم الإيقاف: غير متاح الآن.',
      kind: value ? HapticKind.success : HapticKind.tap,
    );
  }

  Future<void> _joinWithCodeDialog() async {
    final ctrl = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('الانضمام إلى دائرة عائلة'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(fontSize: AppConstants.fontBodyLarge),
          decoration: const InputDecoration(labelText: 'رمز الدعوة'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('انضمام'),
          ),
        ],
      ),
    );
    final code = ctrl.text;
    ctrl.dispose();
    if (go != true) return;

    final ok = await _service.joinWithCode(code);
    if (!mounted) return;
    _tts.feedback(
      ok
          ? 'تم الانضمام إلى دائرة العائلة بنجاح.'
          : 'تعذر الانضمام. تأكد من صحة الرمز.',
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
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final available = _service.isAvailable;
        final familyId = _service.familyId;

        return Scaffold(
          appBar: AppBar(
            title: const Text('لوحة فرد العائلة'),
            leading: Semantics(
              button: true,
              label: 'رجوع',
              hint: 'العودة إلى الشاشة السابقة',
              excludeSemantics: true,
              child: IconButton(
                icon: const Icon(Icons.arrow_forward),
                iconSize: 32,
                onPressed: () {
                  _tts.haptic(HapticKind.tap);
                  Navigator.of(context).pop();
                },
              ),
            ),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(AppConstants.screenPadding),
              children: [
                // بطاقة حالة التوفر في الأعلى
                Semantics(
                  toggled: available,
                  label: available
                      ? 'متاح لاستقبال طلبات المساعدة'
                      : 'غير متاح الآن',
                  hint: 'اضغط لتبديل حالة التوفر لاستقبال طلبات المساعدة',
                  child: Container(
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(AppConstants.radius),
                      border: Border.all(
                        color: available ? AppColors.success : AppColors.border,
                        width: 2.5,
                      ),
                    ),
                    child: SwitchListTile(
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 12,
                      ),
                      value: available,
                      onChanged: _toggleAvailability,
                      activeThumbColor: AppColors.onAccent,
                      activeTrackColor: AppColors.success,
                      title: Text(
                        available
                            ? 'متاح لاستقبال طلبات المساعدة'
                            : 'غير متاح الآن',
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: available
                              ? AppColors.success
                              : AppColors.textSecondary,
                        ),
                      ),
                      subtitle: Text(
                        available
                            ? 'ستصلك إشعارات وطلبات المساعدة المباشرة'
                            : 'لن تصلك تنبيهات المساعدة حتى تفعيل التوفر',
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: AppConstants.spacing),
                if (familyId == null) ...[
                  InfoCard(
                    borderColor: AppColors.yellow,
                    child: Text(
                      'لم تنضم إلى دائرة عائلة سحابية بعد. أدخل رمز الدعوة الذي أرسله لك الكفيف.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                  const SizedBox(height: AppConstants.spacing),
                  BigActionButton(
                    icon: Icons.group_add,
                    label: 'الانضمام برمز الدعوة',
                    hint: 'يفتح نافذة إدخال رمز الدعوة العائلي',
                    background: AppColors.yellow,
                    onPressed: _joinWithCodeDialog,
                  ),
                ] else ...[
                  Semantics(
                    header: true,
                    child: Text(
                      'الطلبات النشطة وآخر الطلبات',
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 12),
                  StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: FirebaseFirestore.instance
                        .collection('help_requests')
                        .where('familyId', isEqualTo: familyId)
                        .limit(20)
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting &&
                          !snapshot.hasData) {
                        return const Padding(
                          padding: EdgeInsets.all(24),
                          child: Center(
                            child: CircularProgressIndicator(
                              color: AppColors.yellow,
                            ),
                          ),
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
                        return InfoCard(
                          child: Text(
                            'لا توجد طلبات مساعدة حالياً.',
                            style: theme.textTheme.bodyLarge,
                          ),
                        );
                      }

                      return Column(
                        children: [
                          for (final req in requests) ...[
                            _RequestCard(
                              request: req,
                              onTap: () => _openRequestSheet(req),
                            ),
                            const SizedBox(height: AppConstants.spacing),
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
        return 'طلب نشط بانتظار الاستجابة';
      case HelpRequestStatus.accepted:
        return 'تم القبول — بانتظار موافقة الكفيف';
      case HelpRequestStatus.blindApproved:
      case HelpRequestStatus.connected:
        return 'جلسة مساعدة جارية';
      case HelpRequestStatus.timeout:
        return 'انتهت المهلة';
      case HelpRequestStatus.ended:
        return 'منتهية';
      case HelpRequestStatus.cancelled:
        return 'ملغاة';
    }
  }

  Color _statusColor(HelpRequestStatus status) {
    switch (status) {
      case HelpRequestStatus.pending:
        return AppColors.yellow;
      case HelpRequestStatus.accepted:
      case HelpRequestStatus.blindApproved:
      case HelpRequestStatus.connected:
        return AppColors.success;
      case HelpRequestStatus.timeout:
      case HelpRequestStatus.cancelled:
        return AppColors.danger;
      case HelpRequestStatus.ended:
        return AppColors.border;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDirect = request.targetMemberId != null;
    final typeText = isDirect ? 'طلب مباشر' : 'طلب عام';
    final statusText = _statusText(request.status);
    final color = _statusColor(request.status);

    return InfoCard(
      borderColor: color,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                request.status == HelpRequestStatus.pending
                    ? Icons.notifications_active
                    : Icons.support_agent,
                color: color,
                size: 32,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '$typeText من أحد أفراد العائلة',
                      style: theme.textTheme.titleMedium,
                    ),
                    const SizedBox(height: 4),
                    Text(
                      statusText,
                      style: theme.textTheme.bodyMedium?.copyWith(color: color),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (request.status == HelpRequestStatus.pending ||
              request.status == HelpRequestStatus.accepted ||
              request.status == HelpRequestStatus.blindApproved ||
              request.status == HelpRequestStatus.connected) ...[
            const SizedBox(height: AppConstants.spacing),
            BigActionButton(
              icon: Icons.open_in_new,
              label: request.status == HelpRequestStatus.pending
                  ? 'عرض الطلب والرد'
                  : 'متابعة الطلب',
              hint: 'يفتح نافذة تفاصيل طلب المساعدة',
              background: color,
              foreground: AppColors.onAccent,
              onPressed: onTap,
            ),
          ],
        ],
      ),
    );
  }
}
