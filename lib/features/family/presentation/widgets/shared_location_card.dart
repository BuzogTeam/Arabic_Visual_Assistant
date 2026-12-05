import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/app_contracts.dart';
import '../../../../core/services/tts_haptic_service.dart';
import '../../../../theme/app_theme.dart';
import '../../data/family_formatters.dart';
import 'family_ui_components.dart';

/// بطاقة الإثبات الحيّ للموقع الجغرافي المُشارك على شاشة فرد العائلة.
///
/// تعرض اسم المُرسل، شارة زمنية ذكية («موقع حديث» خلال 60 دقيقة ثم «آخر موقع معروف»)،
/// اليوم والتاريخ والوقت والعمر النسبي بالعربية، الإحداثيات/العنوان،
/// زر إخفاء متاح لإمكانية الوصول، وزر «فتح في خرائط جوجل».
class SharedLocationCard extends StatelessWidget {
  const SharedLocationCard({
    super.key,
    required this.location,
    this.isLatest = true,
    this.onOpenMaps,
    this.onDismiss,
    this.nowOverride,
  });

  final SharedLocationModel location;
  final bool isLatest;
  final Future<bool> Function(Uri uri)? onOpenMaps;
  final VoidCallback? onDismiss;
  final DateTime? nowOverride;

  Future<void> _openInGoogleMaps(BuildContext context) async {
    final mapsUrl = location.mapsUrl.trim().isNotEmpty
        ? location.mapsUrl.trim()
        : buildGoogleMapsUrl(location.latitude, location.longitude);
    final uri = Uri.tryParse(mapsUrl);
    if (uri == null) {
      TtsHapticService.instance.feedback(
        'تعذر فتح رابط الموقع في خرائط جوجل.',
        kind: HapticKind.warning,
      );
      return;
    }

    var opened = false;
    try {
      if (onOpenMaps != null) {
        opened = await onOpenMaps!(uri);
      } else {
        opened = await launchUrl(
          uri,
          mode: LaunchMode.externalApplication,
        );
      }
    } catch (_) {
      opened = false;
    }

    if (!opened) {
      TtsHapticService.instance.feedback(
        'تعذر فتح خرائط جوجل حالياً. تأكد من تثبيت تطبيق الخرائط أو المتصفح.',
        kind: HapticKind.warning,
      );
      if (context.mounted) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          const SnackBar(
            content: Text('تعذر فتح خرائط جوجل حالياً.'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    final senderName = location.senderName.trim().isNotEmpty
        ? location.senderName.trim()
        : kDefaultFamilyPersonName;
    final formattedDate = formatArabicDateTime(location.sentAt);
    final isRecent = isSharedLocationRecent(location.sentAt, now: nowOverride);
    final relativeAge = formatArabicRelativeAge(
      location.sentAt,
      now: nowOverride,
    );
    final statusBadgeLabel = isRecent ? 'موقع حديث' : 'آخر موقع معروف';
    final statusBadgeColor = isRecent
        ? extras.success
        : (extras.isHighContrast ? scheme.onSurface : extras.subtleText);
    final statusBadgeIcon =
        isRecent ? Icons.my_location_rounded : Icons.history_rounded;
    final highlightAsLive = isLatest && isRecent;

    final coordsText =
        formatCoordinatesText(location.latitude, location.longitude);
    final accuracyText = location.accuracy != null
        ? 'دقة التحديد: ±${location.accuracy!.round()} متر'
        : null;
    final addressText =
        (location.address != null && location.address!.trim().isNotEmpty)
            ? location.address!.trim()
            : null;

    final semanticDescription = StringBuffer(
      '$statusBadgeLabel، موقع جغرافي مُشارك من $senderName، '
      'وقت الإرسال: $formattedDate ($relativeAge)، الإحداثيات: $coordsText',
    );
    if (addressText != null) {
      semanticDescription.write('، العنوان: $addressText');
    }

    return FamilyCard(
      borderColor: highlightAsLive
          ? extras.success.withValues(alpha: extras.isHighContrast ? 1.0 : 0.7)
          : FamilyDesign.subtleBorder(context),
      backgroundColor: highlightAsLive ? extras.surfaceElevated : scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Semantics(
                  container: true,
                  label: semanticDescription.toString(),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ExcludeSemantics(
                        child: Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: extras.isHighContrast
                                ? scheme.surface
                                : (isRecent
                                        ? extras.success
                                        : extras.subtleText)
                                    .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: (isRecent
                                      ? extras.success
                                      : extras.subtleText)
                                  .withValues(
                                alpha: extras.isHighContrast ? 1.0 : 0.5,
                              ),
                              width: extras.isHighContrast ? 2 : 1.25,
                            ),
                          ),
                          child: Icon(
                            Icons.location_on_rounded,
                            color: isRecent ? extras.success : extras.subtleText,
                            size: 26,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                Text(
                                  senderName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.titleMedium?.copyWith(
                                    fontSize: 18,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                FamilyStatusBadge(
                                  label: statusBadgeLabel,
                                  icon: statusBadgeIcon,
                                  color: statusBadgeColor,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                ExcludeSemantics(
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 2),
                                    child: Icon(
                                      Icons.schedule_rounded,
                                      size: 16,
                                      color: extras.subtleText,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        formattedDate,
                                        style:
                                            theme.textTheme.bodyMedium?.copyWith(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        relativeAge,
                                        style:
                                            theme.textTheme.bodyMedium?.copyWith(
                                          fontSize: 13,
                                          color: extras.subtleText,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            if (addressText != null) ...[
                              const SizedBox(height: 6),
                              Text(
                                addressText,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontSize: 14,
                                ),
                              ),
                            ],
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                ExcludeSemantics(
                                  child: Icon(
                                    Icons.explore_outlined,
                                    size: 16,
                                    color: extras.subtleText,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Directionality(
                                    textDirection: TextDirection.ltr,
                                    child: Text(
                                      coordsText,
                                      style:
                                          theme.textTheme.bodyMedium?.copyWith(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (accuracyText != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                accuracyText,
                                style: theme.textTheme.bodyMedium?.copyWith(
                                  fontSize: 13,
                                  color: extras.subtleText,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              if (onDismiss != null) ...[
                const SizedBox(width: 4),
                Semantics(
                  button: true,
                  label: 'إخفاء بطاقة الموقع',
                  hint: 'يخفي بطاقة الموقع الجغرافي هذه من لوحة فرد العائلة',
                  excludeSemantics: true,
                  child: IconButton(
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    icon: Icon(
                      Icons.close_rounded,
                      color: extras.subtleText,
                      size: 22,
                    ),
                    tooltip: 'إخفاء بطاقة الموقع',
                    onPressed: () {
                      TtsHapticService.instance.haptic(HapticKind.tap);
                      onDismiss!();
                    },
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 14),
          FamilyActionButton(
            icon: Icons.map_rounded,
            label: 'فتح في خرائط جوجل',
            hint: 'يفتح موقع $senderName الجغرافي في تطبيق خرائط جوجل',
            tone: FamilyButtonTone.primary,
            minHeight: FamilyDesign.secondaryButtonHeight,
            speakOnPress: 'جارٍ فتح الموقع في خرائط جوجل',
            onPressed: () => _openInGoogleMaps(context),
          ),
        ],
      ),
    );
  }
}
