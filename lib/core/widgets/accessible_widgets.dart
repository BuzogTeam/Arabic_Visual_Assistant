import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';
import '../constants/app_constants.dart';
import '../services/tts_haptic_service.dart';

/// شعار "بصيرة" الرسمي (العين واليد) بوضوح وتباين عالٍ على جميع السمات (داكن/فاتح/تباين عالٍ).
class BasiraLogoMark extends StatelessWidget {
  const BasiraLogoMark({
    super.key,
    this.size = 56,
    this.circular = false,
  });

  final double size;
  final bool circular;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final radius = BorderRadius.circular(circular ? size / 2 : size * 0.28);

    // على الخلفيات الداكنة نضع الشعار داخل قرص أبيض نقي مع إطار تركوازي/أصفر واضح
    // لضمان بروز النصف الأزرق الليلي من الشعار بتباين كامل دون فقدان تفاصيله.
    final bgColor =
        isDark ? BasiraBrandColors.pureWhite : scheme.surface;
    final borderColor = extras.isHighContrast
        ? scheme.primary
        : isDark
            ? scheme.primary
            : scheme.secondary.withValues(alpha: 0.45);
    final borderWidth = extras.isHighContrast ? 2.5 : 1.75;

    return Container(
      width: size,
      height: size,
      padding: EdgeInsets.all(size * 0.08),
      decoration: BoxDecoration(
        color: bgColor,
        shape: circular ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circular ? null : radius,
        border: Border.all(color: borderColor, width: borderWidth),
        boxShadow: extras.isHighContrast
            ? null
            : [
                BoxShadow(
                  color: (isDark ? scheme.primary : scheme.primary)
                      .withValues(alpha: isDark ? 0.18 : 0.10),
                  blurRadius: 14,
                  offset: const Offset(0, 4),
                ),
              ],
      ),
      child: Image.asset(
        AppConstants.brandLogoAsset,
        fit: BoxFit.contain,
        semanticLabel: AppConstants.appName,
        errorBuilder: (_, __, ___) => Icon(
          Icons.visibility_rounded,
          size: size * 0.52,
          color: BasiraBrandColors.deepNightBlue,
        ),
      ),
    );
  }
}

/// حوار "عن تطبيق بصيرة" بشعار التطبيق وبيانات الهوية وفق نظام السمة الموحّد.
Future<void> showBasiraAboutDialog(BuildContext context) {
  return showDialog<void>(
    context: context,
    useRootNavigator: true,
    builder: (ctx) {
      final theme = Theme.of(ctx);
      final scheme = theme.colorScheme;
      final extras = BasiraThemeExtras.of(ctx);
      final isLight = theme.brightness == Brightness.light;

      return AlertDialog(
        backgroundColor: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConstants.radius),
          side: BorderSide(
            color: extras.isHighContrast ? scheme.primary : scheme.outline,
            width: extras.interactiveBorderWidth,
          ),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const BasiraLogoMark(size: 100, circular: true),
              const SizedBox(height: 16),
              Text(
                AppConstants.appName,
                textAlign: TextAlign.center,
                style: theme.textTheme.headlineMedium?.copyWith(
                  color: scheme.onSurface,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                AppConstants.appTagline,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium?.copyWith(
                  // 20sp عريض: يُسمح بـ #0D9488 على الوضع الفاتح كعنوان بارز ≥ 18pt
                  color: extras.isHighContrast
                      ? scheme.primary
                      : isLight
                          ? scheme.secondary
                          : scheme.primary,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                width: 72,
                height: 4,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  gradient: extras.isHighContrast
                      ? null
                      : BasiraBrandColors.brandGradient,
                  color: extras.isHighContrast ? scheme.primary : null,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'تطبيق عربي مصمّم للمكفوفين وضعاف البصر يجمع بين استكشاف العوائق '
                'فوراً على الهاتف بدون إنترنت، والمساعد البصري الذكي لوصف المشاهد '
                'وقراءة النصوص والأدوية، ودائرة العون العائلي المباشر.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface,
                  fontSize: 16,
                  height: 1.55,
                ),
              ),
            ],
          ),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 54),
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
              ),
              onPressed: () {
                TtsHapticService.instance.haptic(HapticKind.tap);
                Navigator.of(ctx, rootNavigator: true).pop();
              },
              icon: const Icon(Icons.check_rounded, size: 22),
              label: const Text('إغلاق'),
            ),
          ),
        ],
      );
    },
  );
}

/// شعار تطبيق "بصيرة" البصري مع الاسم وزر الإعدادات.
class BaseeraLogoHeader extends StatelessWidget {
  const BaseeraLogoHeader({
    super.key,
    this.onSettingsTap,
    this.onAboutTap,
  });

  final VoidCallback? onSettingsTap;
  final VoidCallback? onAboutTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final isLight = theme.brightness == Brightness.light;

    return Row(
      children: [
        Semantics(
          button: true,
          label: 'عن تطبيق ${AppConstants.appName}',
          hint: 'يعرض معلومات عن تطبيق بصيرة',
          excludeSemantics: true,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () {
              TtsHapticService.instance.haptic(HapticKind.tap);
              if (onAboutTap != null) {
                onAboutTap!();
              } else {
                showBasiraAboutDialog(context);
              }
            },
            child: const BasiraLogoMark(size: 56),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Semantics(
            header: true,
            child: MergeSemantics(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    AppConstants.appName,
                    style: theme.textTheme.headlineMedium?.copyWith(
                      fontSize: 26,
                      fontWeight: FontWeight.w800,
                      color: isLight ? scheme.primary : scheme.onSurface,
                      height: 1.15,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    AppConstants.appTagline,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: 14.5,
                      fontWeight: FontWeight.w600,
                      // على الوضع الفاتح نستخدم #334155 / #0F2942 وليس #0D9488 للنص الصغير.
                      color: extras.subtleText,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (onSettingsTap != null)
          Semantics(
            button: true,
            label: 'الإعدادات',
            hint: 'ضبط المظهر والتباين العالي وسرعة النطق وإعدادات التطبيق',
            excludeSemantics: true,
            child: Material(
              color: scheme.surface,
              borderRadius: BorderRadius.circular(14),
              child: InkWell(
                borderRadius: BorderRadius.circular(14),
                onTap: () {
                  TtsHapticService.instance.haptic(HapticKind.tap);
                  onSettingsTap!();
                },
                child: Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: extras.isHighContrast
                          ? scheme.primary
                          : scheme.outline,
                      width: extras.interactiveBorderWidth,
                    ),
                  ),
                  child: Icon(
                    Icons.settings_rounded,
                    color: scheme.onSurface,
                    size: 26,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// زر ضخم متاح للمكفوفين وضعاف البصر بمساحة لمس ≥ 72dp ويدعم سمات بصيرة الثلاث.
class BigActionButton extends StatelessWidget {
  const BigActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.hint,
    this.subtitle,
    this.background,
    this.foreground,
    this.borderColor,
    this.iconBadgeColor,
    this.iconColor,
    this.speakOnPress,
    this.haptic = HapticKind.tap,
    this.expand = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final String? hint;
  final String? subtitle;
  final Color? background;
  final Color? foreground;
  final Color? borderColor;
  final Color? iconBadgeColor;
  final Color? iconColor;
  final String? speakOnPress;
  final HapticKind haptic;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);

    final bg = background ?? scheme.primary;
    final fg = foreground ?? scheme.onPrimary;
    final effectiveBorder = borderColor ??
        (extras.isHighContrast ? scheme.primary : bg);
    final effectiveBorderWidth =
        extras.isHighContrast ? 2.0 : (borderColor != null ? 1.75 : 1.0);
    final effectiveIconBg = iconBadgeColor ?? fg.withValues(alpha: 0.14);
    final effectiveIconFg = iconColor ?? fg;

    final enabled = onPressed != null;
    final radius = BorderRadius.circular(22);

    final content = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 18,
        vertical: expand ? 8 : 14,
      ),
      child: Row(
        children: [
          Container(
            width: expand ? 52 : 46,
            height: expand ? 52 : 46,
            decoration: BoxDecoration(
              color: effectiveIconBg,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(
              icon,
              size: expand ? 28 : 25,
              color: effectiveIconFg,
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 420),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: fg,
                        fontSize: expand ? 21 : 18.5,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: fg.withValues(alpha: 0.90),
                          fontSize: 14.5,
                          fontWeight: FontWeight.w600,
                          height: 1.28,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          Icon(
            Icons.arrow_forward_ios_rounded,
            size: 18,
            color: fg.withValues(alpha: 0.78),
          ),
        ],
      ),
    );

    final body = expand
        ? SizedBox.expand(
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: content,
            ),
          )
        : ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: 72,
              minWidth: double.infinity,
            ),
            child: content,
          );

    return Semantics(
      button: true,
      enabled: enabled,
      label: label,
      hint: hint,
      excludeSemantics: true,
      onTap: enabled ? _handlePress : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Material(
          color: Colors.transparent,
          child: Ink(
            decoration: BoxDecoration(
              color: bg,
              borderRadius: radius,
              border: Border.all(
                color: effectiveBorder,
                width: effectiveBorderWidth,
              ),
              boxShadow: extras.isHighContrast
                  ? null
                  : [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.10),
                        blurRadius: 10,
                        offset: const Offset(0, 4),
                      ),
                    ],
            ),
            child: InkWell(
              borderRadius: radius,
              onTap: enabled ? _handlePress : null,
              child: body,
            ),
          ),
        ),
      ),
    );
  }

  void _handlePress() {
    final tts = TtsHapticService.instance;
    tts.haptic(haptic);
    final text = speakOnPress ?? label;
    if (text.isNotEmpty) tts.speak(text);
    onPressed?.call();
  }
}

/// شارة حالة ذكية متوافقة مع جميع السمات وتحقق تباين ≥ 4.5:1 للنص الصغير.
class AiBadge extends StatelessWidget {
  const AiBadge({
    super.key,
    required this.text,
    this.icon = Icons.auto_awesome,
    this.isWarning = false,
  });

  final String text;
  final IconData icon;
  final bool isWarning;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final isLight = theme.brightness == Brightness.light;

    final warningAccent = extras.isHighContrast
        ? scheme.error
        : (isLight ? BasiraBrandColors.lightDangerText : scheme.error);
    final bgColor = isWarning
        ? (extras.isHighContrast
            ? scheme.surface
            : scheme.error.withValues(alpha: isLight ? 0.10 : 0.16))
        : extras.badgeBackground;
    final borderColor = isWarning
        ? (extras.isHighContrast
            ? warningAccent
            : warningAccent.withValues(alpha: 0.70))
        : (extras.isHighContrast
            ? extras.badgeBorder
            : extras.badgeBorder.withValues(alpha: 0.55));
    final fgColor = isWarning
        ? (extras.isHighContrast ? scheme.onSurface : warningAccent)
        : extras.badgeForeground;
    final iconColor = isWarning
        ? warningAccent
        : (isLight ? scheme.secondary : extras.badgeForeground);

    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: borderColor,
            width: extras.isHighContrast ? 2 : 1.25,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              // الأيقونة تستخدم لون التحذير عند غياب الإذن، أو التركوازي/الأساسي بالوضع الطبيعي.
              color: iconColor,
              size: 18,
            ),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontSize: 14,
                  fontWeight: FontWeight.w800,
                  // في الوضع الفاتح badgeForeground هو #0F2942 (تباين > 14:1).
                  color: fgColor,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// مؤشر بصري عالي التباين داخل حاوية المعاينة عند رفض إذن الكاميرا مع زر تفعيل مباشر.
///
/// مصمم بدون أي عناصر `Positioned` وبالتوافق الكامل مع السمات الفاتحة والداكنة وعالية التباين.
class PermissionGuardPanel extends StatelessWidget {
  const PermissionGuardPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionLabel,
    required this.onAction,
    this.actionIcon = Icons.settings_rounded,
    this.actionHint,
    this.secondaryHint,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final String actionLabel;
  final VoidCallback? onAction;
  final IconData actionIcon;
  final String? actionHint;
  final String? secondaryHint;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final isLight = theme.brightness == Brightness.light;

    final warningAccent = extras.isHighContrast
        ? scheme.primary
        : (isLight ? BasiraBrandColors.lightDangerText : scheme.error);
    final iconBadgeBg = extras.isHighContrast
        ? extras.surfaceElevated
        : scheme.error.withValues(alpha: isLight ? 0.12 : 0.16);
    final panelBorder = extras.isHighContrast
        ? scheme.primary
        : warningAccent.withValues(alpha: isLight ? 0.45 : 0.55);

    return Container(
      width: double.infinity,
      height: double.infinity,
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(AppConstants.radius),
        border: Border.all(
          color: panelBorder,
          width: extras.interactiveBorderWidth,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final bool compact =
              constraints.maxHeight.isFinite && constraints.maxHeight < 290;
          final double badgeSize = compact ? 46 : 64;
          final double iconSize = compact ? 24 : 34;
          final double titleSize = compact ? 17 : 20;
          final double subtitleSize = compact ? 13.5 : 15.5;
          final double buttonHeight = compact ? 48 : 56;
          final EdgeInsets padding = compact
              ? const EdgeInsets.symmetric(horizontal: 16, vertical: 10)
              : const EdgeInsets.symmetric(horizontal: 20, vertical: 16);

          return Center(
            child: SingleChildScrollView(
              padding: padding,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ExcludeSemantics(
                    child: Container(
                      width: badgeSize,
                      height: badgeSize,
                      decoration: BoxDecoration(
                        color: iconBadgeBg,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: warningAccent,
                          width: extras.interactiveBorderWidth,
                        ),
                      ),
                      child: Icon(icon, size: iconSize, color: warningAccent),
                    ),
                  ),
                  SizedBox(height: compact ? 8 : 14),
                  Text(
                    title,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge?.copyWith(
                      fontSize: titleSize,
                      fontWeight: FontWeight.w800,
                      color: scheme.onSurface,
                    ),
                  ),
                  SizedBox(height: compact ? 4 : 8),
                  Text(
                    subtitle,
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontSize: subtitleSize,
                      fontWeight: FontWeight.w600,
                      color: extras.subtleText,
                      height: compact ? 1.3 : 1.45,
                    ),
                  ),
                  if (!compact &&
                      secondaryHint != null &&
                      secondaryHint!.trim().isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(
                      secondaryHint!,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: warningAccent,
                      ),
                    ),
                  ],
                  SizedBox(height: compact ? 10 : 16),
                  Semantics(
                    button: true,
                    enabled: onAction != null,
                    label: actionLabel,
                    hint: actionHint ?? subtitle,
                    excludeSemantics: true,
                    onTap: onAction,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 320),
                      child: SizedBox(
                        width: double.infinity,
                        child: ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            minimumSize: Size(double.infinity, buttonHeight),
                            backgroundColor: scheme.primary,
                            foregroundColor: scheme.onPrimary,
                            side: extras.isHighContrast
                                ? BorderSide(color: scheme.onSurface, width: 2)
                                : null,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(16),
                            ),
                          ),
                          onPressed: onAction,
                          icon: Icon(actionIcon, size: compact ? 20 : 22),
                          label: Text(
                            actionLabel,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: compact ? 15.5 : 16.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// شريط تنبيه مدمج وعالي التباين لطلب تفعيل الأذونات المرفوضة (الميكروفون / الموقع / الإشعارات).
class PermissionWarningBanner extends StatelessWidget {
  const PermissionWarningBanner({
    super.key,
    required this.icon,
    required this.title,
    required this.actionLabel,
    required this.onAction,
    this.subtitle,
    this.actionHint,
    this.onDismiss,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final String actionLabel;
  final String? actionHint;
  final VoidCallback? onAction;
  final VoidCallback? onDismiss;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final isLight = theme.brightness == Brightness.light;
    final warningAccent = extras.isHighContrast
        ? scheme.primary
        : (isLight ? BasiraBrandColors.lightDangerText : scheme.error);

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: extras.isHighContrast
              ? scheme.primary
              : warningAccent.withValues(alpha: 0.70),
          width: extras.interactiveBorderWidth,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ExcludeSemantics(
                child: Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Icon(icon, color: warningAccent, size: 24),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: scheme.onSurface,
                      ),
                    ),
                    if (subtitle != null && subtitle!.trim().isNotEmpty) ...[
                      const SizedBox(height: 3),
                      Text(
                        subtitle!,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: extras.subtleText,
                          height: 1.35,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (onDismiss != null)
                Semantics(
                  button: true,
                  label: 'إغلاق تنبيه الإذن',
                  excludeSemantics: true,
                  child: IconButton(
                    icon: Icon(Icons.close_rounded, color: scheme.onSurface),
                    constraints: const BoxConstraints(
                      minWidth: 48,
                      minHeight: 48,
                    ),
                    onPressed: onDismiss,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 10),
          Semantics(
            button: true,
            enabled: onAction != null,
            label: actionLabel,
            hint: actionHint ?? subtitle ?? title,
            excludeSemantics: true,
            onTap: onAction,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                minimumSize: const Size(double.infinity, 50),
                backgroundColor: scheme.primary,
                foregroundColor: scheme.onPrimary,
                side: extras.isHighContrast
                    ? BorderSide(color: scheme.onSurface, width: 2)
                    : null,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              onPressed: onAction,
              icon: const Icon(Icons.lock_open_rounded, size: 20),
              label: Text(
                actionLabel,
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// بطاقة معلومات موحّدة متكيفة مع السمة النشطة.
class InfoCard extends StatelessWidget {
  const InfoCard({super.key, required this.child, this.borderColor});

  final Widget child;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final extras = BasiraThemeExtras.of(context);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppConstants.spacing),
      decoration: BoxDecoration(
        color: scheme.surface,
        borderRadius: BorderRadius.circular(AppConstants.radius),
        border: Border.all(
          color: extras.isHighContrast
              ? (borderColor ?? scheme.outline)
              : (borderColor ?? scheme.outline),
          width: extras.interactiveBorderWidth,
        ),
      ),
      child: child,
    );
  }
}
