import 'package:flutter/material.dart';

import '../../../../core/app_contracts.dart';
import '../../../../core/services/tts_haptic_service.dart';
import '../../../../theme/app_theme.dart';
import '../../data/family_formatters.dart';
import 'family_ui_components.dart';

/// حوار تأكيد عربي واضح ومتوافق مع السمات الثلاث قبل حذف سجل واحد أو مسح السجل بالكامل.
Future<bool> showDeleteHelpHistoryConfirmDialog(
  BuildContext context, {
  required bool isBulk,
  bool hasProtectedActiveCalls = false,
}) async {
  final title = isBulk ? 'مسح السجل بالكامل' : 'حذف السجل';
  final body = isBulk
      ? (hasProtectedActiveCalls
          ? 'هل أنت متأكد من مسح جميع سجلات مكالمات العون؟\n'
              'لن يتم حذف المكالمات الجارية أو قيد الانتظار.'
          : 'هل أنت متأكد من مسح جميع سجلات مكالمات العون؟')
      : 'هل أنت متأكد من حذف هذا السجل؟';

  TtsHapticService.instance.feedback(body, kind: HapticKind.warning);

  final confirmed = await showDialog<bool>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final scheme = theme.colorScheme;
      final extras = BasiraThemeExtras.of(ctx);
      final isLight = theme.brightness == Brightness.light;
      final dangerColor =
          isLight ? BasiraBrandColors.lightDangerText : scheme.error;

      return AlertDialog(
        backgroundColor: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
          side: BorderSide(
            color: FamilyDesign.subtleBorder(ctx),
            width: extras.interactiveBorderWidth,
          ),
        ),
        title: Text(
          title,
          style: theme.textTheme.titleLarge?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          body,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontSize: 16,
            height: 1.45,
          ),
        ),
        actions: [
          Semantics(
            button: true,
            label: 'إلغاء',
            excludeSemantics: true,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor:
                    extras.isHighContrast ? scheme.onSurface : extras.subtleText,
                minimumSize: const Size(64, FamilyDesign.minTapTarget),
              ),
              onPressed: () =>
                  Navigator.of(ctx, rootNavigator: true).pop(false),
              child: const Text(
                'إلغاء',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
              ),
            ),
          ),
          Semantics(
            button: true,
            label: 'حذف',
            excludeSemantics: true,
            child: TextButton(
              style: TextButton.styleFrom(
                foregroundColor: dangerColor,
                minimumSize: const Size(64, FamilyDesign.minTapTarget),
              ),
              onPressed: () =>
                  Navigator.of(ctx, rootNavigator: true).pop(true),
              child: const Text(
                'حذف',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      );
    },
  );
  return confirmed == true;
}

/// زر وصول واضح وعالي التباين لمسح جميع سجلات مكالمات العون المنتهية.
class ClearHistoryHeaderButton extends StatelessWidget {
  const ClearHistoryHeaderButton({
    super.key,
    required this.onPressed,
    this.isBusy = false,
  });

  final VoidCallback? onPressed;
  final bool isBusy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final isLight = theme.brightness == Brightness.light;
    final fg = isLight ? BasiraBrandColors.lightDangerText : scheme.error;
    final bg = extras.isHighContrast
        ? scheme.surface
        : scheme.error.withValues(alpha: isLight ? 0.08 : 0.14);
    final borderColor =
        extras.isHighContrast ? scheme.error : fg.withValues(alpha: 0.65);
    final enabled = onPressed != null && !isBusy;

    return Semantics(
      container: true,
      button: true,
      enabled: enabled,
      label: 'مسح السجل بالكامل',
      hint: 'يمسح جميع سجلات مكالمات العون المنتهية بعد التأكيد',
      excludeSemantics: true,
      onTap: enabled ? onPressed : null,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.55,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
            side: BorderSide(
              color: borderColor,
              width: extras.interactiveBorderWidth,
            ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
            onTap: enabled ? onPressed : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: FamilyDesign.minTapTarget,
                minWidth: double.infinity,
              ),
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (isBusy)
                      SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: fg,
                        ),
                      )
                    else
                      Icon(Icons.delete_sweep_rounded, size: 22, color: fg),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        'مسح السجل بالكامل',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          color: fg,
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// بطاقة موحّدة وعالية التباين لعرض عنصر واحد في «سجل مكالمات العون».
///
/// تعرض دائماً:
/// 1. اسم الشخص (مع بديل عربي واضح عند غياب الاسم).
/// 2. اليوم والتاريخ والوقت بالعربية (مثال: `السبت، 5 ديسمبر 2026 - 04:30 م`).
/// 3. شارة حالة عربية واضحة بلون وأيقونة مميّزين ووسوم وصول (Semantics) كاملة.
/// 4. زر حذف وصول واضح («حذف السجل») للسجلات غير النشطة فقط (محظور على المكالمات الجارية/قيد الانتظار).
class HelpCallHistoryCard extends StatelessWidget {
  const HelpCallHistoryCard({
    super.key,
    required this.request,
    required this.personName,
    this.secondarySubtitle,
    this.isActionable = false,
    this.onActionTap,
    this.onDeleteTap,
    this.isDeleting = false,
    this.nowOverride,
  });

  final HelpRequestModel request;
  final String personName;
  final String? secondarySubtitle;
  final bool isActionable;
  final VoidCallback? onActionTap;
  final VoidCallback? onDeleteTap;
  final bool isDeleting;
  final DateTime? nowOverride;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final isLight = theme.brightness == Brightness.light;
    final presentation = resolveHelpCallStatus(request, now: nowOverride);
    final statusColor = presentation.resolveColor(context);
    final formattedDate = formatArabicDateTime(request.createdAt);
    final cleanName = personName.trim().isNotEmpty
        ? personName.trim()
        : kDefaultFamilyPersonName;

    final typeLabel = request.targetMemberId != null
        ? 'طلب مساعدة مباشر'
        : 'طلب مساعدة عام';
    final detailLine = (secondarySubtitle != null &&
            secondarySubtitle!.trim().isNotEmpty)
        ? '$typeLabel · ${secondarySubtitle!.trim()}'
        : typeLabel;

    final semanticSummary =
        '$cleanName، حالة المكالمة: ${presentation.label}، $detailLine، التاريخ: $formattedDate';

    // لا يُعرض زر الحذف مطلقاً للمكالمات الجارية أو قيد الانتظار/الرنين.
    final canDelete =
        canDeleteHelpCallHistoryEntry(request, now: nowOverride) &&
            onDeleteTap != null;
    final deleteColor =
        isLight ? BasiraBrandColors.lightDangerText : scheme.error;

    return FamilyCard(
      borderColor: isActionable
          ? statusColor.withValues(alpha: 0.7)
          : FamilyDesign.subtleBorder(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Semantics(
                  container: true,
                  label: semanticSummary,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExcludeSemantics(
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: extras.isHighContrast
                                ? extras.surfaceElevated
                                : statusColor.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: statusColor.withValues(
                                alpha: extras.isHighContrast ? 1.0 : 0.45,
                              ),
                              width: extras.isHighContrast ? 2 : 1.25,
                            ),
                          ),
                          child: Icon(
                            presentation.icon,
                            color: statusColor,
                            size: 24,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // اسم الشخص + شارة الحالة العربية الواضحة
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  cleanName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Semantics(
                                  label: 'حالة المكالمة: ${presentation.label}',
                                  child: FamilyStatusBadge(
                                    label: presentation.label,
                                    icon: presentation.icon,
                                    color: statusColor,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              detailLine,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontSize: 14,
                                color: extras.subtleText,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                ExcludeSemantics(
                                  child: Icon(
                                    Icons.schedule_rounded,
                                    size: 16,
                                    color: extras.subtleText,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    formattedDate,
                                    style:
                                        theme.textTheme.bodyMedium?.copyWith(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (canDelete) ...[
                const SizedBox(width: 8),
                Semantics(
                  container: true,
                  button: true,
                  enabled: !isDeleting,
                  label: 'حذف السجل',
                  hint: 'يحذف سجل المكالمة مع $cleanName بعد التأكيد',
                  excludeSemantics: true,
                  onTap: isDeleting ? null : onDeleteTap,
                  child: Material(
                    color: extras.isHighContrast
                        ? scheme.surface
                        : scheme.error.withValues(alpha: isLight ? 0.08 : 0.14),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(
                        color: extras.isHighContrast
                            ? scheme.error
                            : deleteColor.withValues(alpha: 0.45),
                        width: extras.interactiveBorderWidth,
                      ),
                    ),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(12),
                      onTap: isDeleting ? null : onDeleteTap,
                      child: SizedBox(
                        width: FamilyDesign.minTapTarget,
                        height: FamilyDesign.minTapTarget,
                        child: Center(
                          child: isDeleting
                              ? SizedBox(
                                  width: 20,
                                  height: 20,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: deleteColor,
                                  ),
                                )
                              : Icon(
                                  Icons.delete_outline_rounded,
                                  color: deleteColor,
                                  size: 24,
                                ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (isActionable && onActionTap != null) ...[
            const SizedBox(height: 14),
            FamilyActionButton(
              icon: Icons.open_in_new_rounded,
              label: presentation.effectiveStatus == HelpRequestStatus.pending
                  ? 'عرض الطلب والرد'
                  : 'متابعة الجلسة',
              hint: 'يفتح نافذة تفاصيل طلب المساعدة من $cleanName',
              tone: presentation.effectiveStatus == HelpRequestStatus.pending
                  ? FamilyButtonTone.primary
                  : FamilyButtonTone.secondary,
              minHeight: FamilyDesign.secondaryButtonHeight,
              onPressed: onActionTap,
            ),
          ],
        ],
      ),
    );
  }
}
