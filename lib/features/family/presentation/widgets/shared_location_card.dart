import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/app_contracts.dart';
import '../../../../core/services/tts_haptic_service.dart';
import '../../../../theme/app_theme.dart';
import '../../data/family_formatters.dart';
import 'family_ui_components.dart';

/// بطاقة الإثبات الحيّ للموقع الجغرافي المُشارك على شاشة فرد العائلة.
///
/// تعرض اسم المُرسل، اليوم والتاريخ والوقت بالعربية، الإحداثيات/العنوان،
/// وزر وصول واضح «فتح في خرائط جوجل».
class SharedLocationCard extends StatelessWidget {
  const SharedLocationCard({
    super.key,
    required this.location,
    this.isLatest = true,
    this.onOpenMaps,
  });

  final SharedLocationModel location;
  final bool isLatest;
  final Future<bool> Function(Uri uri)? onOpenMaps;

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
      'موقع جغرافي مُشارك من $senderName، وقت الإرسال: $formattedDate، الإحداثيات: $coordsText',
    );
    if (addressText != null) {
      semanticDescription.write('، العنوان: $addressText');
    }

    return FamilyCard(
      borderColor: isLatest
          ? scheme.primary.withValues(alpha: extras.isHighContrast ? 1.0 : 0.7)
          : FamilyDesign.subtleBorder(context),
      backgroundColor: isLatest ? extras.surfaceElevated : scheme.surface,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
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
                          : scheme.primary.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: scheme.primary.withValues(
                          alpha: extras.isHighContrast ? 1.0 : 0.5,
                        ),
                        width: extras.isHighContrast ? 2 : 1.25,
                      ),
                    ),
                    child: Icon(
                      Icons.location_on_rounded,
                      color: scheme.primary,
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
                          if (isLatest)
                            FamilyStatusBadge(
                              label: 'أحدث موقع حيّ',
                              icon: Icons.my_location_rounded,
                              color: extras.success,
                            ),
                        ],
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
                                style: theme.textTheme.bodyMedium?.copyWith(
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
