import 'package:flutter/material.dart';

import '../../../../core/app_contracts.dart';
import '../../../../theme/app_theme.dart';
import '../../data/family_formatters.dart';
import 'family_ui_components.dart';

/// بطاقة موحّدة وعالية التباين لعرض عنصر واحد في «سجل مكالمات العون».
///
/// تعرض دائماً:
/// 1. اسم الشخص (مع بديل عربي واضح عند غياب الاسم).
/// 2. اليوم والتاريخ والوقت بالعربية (مثال: `السبت، 5 ديسمبر 2026 - 04:30 م`).
/// 3. شارة حالة عربية واضحة بلون وأيقونة مميّزين ووسوم وصول (Semantics) كاملة.
class HelpCallHistoryCard extends StatelessWidget {
  const HelpCallHistoryCard({
    super.key,
    required this.request,
    required this.personName,
    this.secondarySubtitle,
    this.isActionable = false,
    this.onActionTap,
    this.nowOverride,
  });

  final HelpRequestModel request;
  final String personName;
  final String? secondarySubtitle;
  final bool isActionable;
  final VoidCallback? onActionTap;
  final DateTime? nowOverride;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final extras = BasiraThemeExtras.of(context);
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

    return FamilyCard(
      borderColor: isActionable
          ? statusColor.withValues(alpha: 0.7)
          : FamilyDesign.subtleBorder(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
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
                              style: theme.textTheme.bodyMedium?.copyWith(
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
