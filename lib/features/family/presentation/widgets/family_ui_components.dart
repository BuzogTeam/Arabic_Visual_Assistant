import 'package:flutter/material.dart';

import '../../../../core/services/tts_haptic_service.dart';
import '../../../../theme/app_theme.dart';

/// ثوابت التصميم الموحّد لقسم العائلة.
class FamilyDesign {
  FamilyDesign._();

  static const double cardRadius = 16;
  static const double buttonRadius = 14;
  static const double pagePadding = 16;
  static const double cardPadding = 16;
  static const double itemGap = 12;
  static const double sectionGap = 24;
  static const double minTapTarget = 56;
  static const double primaryButtonHeight = 80;
  static const double secondaryButtonHeight = 72;

  static Color subtleBorder(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final extras = BasiraThemeExtras.of(context);
    return extras.isHighContrast ? scheme.outline : scheme.outline;
  }
}

/// زر رجوع متوافق تماماً مع العربية (RTL) وبمساحة لمس لا تقل عن 48×48.
class FamilyBackButton extends StatelessWidget {
  const FamilyBackButton({
    super.key,
    required this.onPressed,
    this.label = 'رجوع',
    this.hint = 'العودة إلى الشاشة السابقة',
  });

  final VoidCallback onPressed;
  final String label;
  final String hint;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      label: label,
      hint: hint,
      excludeSemantics: true,
      child: IconButton(
        constraints: const BoxConstraints(
          minWidth: FamilyDesign.minTapTarget,
          minHeight: FamilyDesign.minTapTarget,
        ),
        icon: Icon(Icons.arrow_back, color: scheme.onSurface, size: 26),
        tooltip: label,
        onPressed: () {
          TtsHapticService.instance.haptic(HapticKind.tap);
          onPressed();
        },
      ),
    );
  }
}

/// عنوان قسم موحّد بتسلسل بصري واضح.
class FamilySectionHeader extends StatelessWidget {
  const FamilySectionHeader({
    super.key,
    required this.title,
    this.trailing,
  });

  final String title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      header: true,
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleMedium?.copyWith(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: theme.colorScheme.onSurface,
              ),
            ),
          ),
          if (trailing != null) trailing!,
        ],
      ),
    );
  }
}

/// بطاقة موحّدة بسطح محايد وحدود هادئة وزوايا دائرية متناسقة.
class FamilyCard extends StatelessWidget {
  const FamilyCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(FamilyDesign.cardPadding),
    this.borderColor,
    this.backgroundColor,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? borderColor;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final extras = BasiraThemeExtras.of(context);
    return Container(
      width: double.infinity,
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor ?? scheme.surface,
        borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
        border: Border.all(
          color: borderColor ?? FamilyDesign.subtleBorder(context),
          width: extras.interactiveBorderWidth,
        ),
      ),
      child: child,
    );
  }
}

/// شارة حالة هادئة (متصل/متاح، تنبيه/خطأ، محايد).
class FamilyStatusBadge extends StatelessWidget {
  const FamilyStatusBadge({
    super.key,
    required this.label,
    required this.color,
    this.icon,
  });

  final String label;
  final Color color;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final isLight = theme.brightness == Brightness.light;
    // في الوضع الفاتح نضمن تبايناً ≥ 4.5:1 للنصوص الصغيرة في الشارات (التركوازي والخطر).
    final Color textColor;
    if (isLight && color == scheme.secondary) {
      textColor = scheme.onSurface;
    } else if (isLight && color == scheme.error) {
      textColor = BasiraBrandColors.lightDangerText;
    } else {
      textColor = color;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: extras.isHighContrast
            ? extras.surfaceElevated
            : color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(
          color: extras.isHighContrast ? color : color.withValues(alpha: 0.55),
          width: extras.isHighContrast ? 2 : 1.25,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 16, color: textColor),
            const SizedBox(width: 6),
          ] else ...[
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle),
            ),
            const SizedBox(width: 6),
          ],
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodyMedium?.copyWith(
                color: textColor,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// نمط الزر الموحّد لقسم العائلة.
enum FamilyButtonTone { primary, secondary, danger, success }

/// زر موحّد عالي التباين بمساحة لمس مريحة (≥ 52px) ودعم كامل لقارئ الشاشة.
class FamilyActionButton extends StatelessWidget {
  const FamilyActionButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.subtitle,
    this.icon,
    this.hint,
    this.tone = FamilyButtonTone.primary,
    this.isLoading = false,
    this.speakOnPress,
    this.haptic = HapticKind.tap,
    this.minHeight,
  });

  final String label;
  final String? subtitle;
  final IconData? icon;
  final String? hint;
  final VoidCallback? onPressed;
  final FamilyButtonTone tone;
  final bool isLoading;
  final String? speakOnPress;
  final HapticKind haptic;
  final double? minHeight;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final enabled = onPressed != null && !isLoading;

    final Color bg;
    final Color fg;
    final Color? border;

    switch (tone) {
      case FamilyButtonTone.primary:
        bg = scheme.primary;
        fg = scheme.onPrimary;
        border = extras.isHighContrast ? scheme.onSurface : null;
        break;
      case FamilyButtonTone.secondary:
        bg = extras.surfaceElevated;
        fg = scheme.onSurface;
        border = extras.isHighContrast
            ? scheme.primary
            : FamilyDesign.subtleBorder(context);
        break;
      case FamilyButtonTone.danger:
        final isLight = theme.brightness == Brightness.light;
        bg = extras.isHighContrast
            ? scheme.surface
            : scheme.error.withValues(alpha: isLight ? 0.10 : 0.14);
        fg = isLight ? BasiraBrandColors.lightDangerText : scheme.error;
        border = extras.isHighContrast
            ? scheme.error
            : fg.withValues(alpha: 0.65);
        break;
      case FamilyButtonTone.success:
        bg = extras.success;
        fg = extras.onSuccess;
        border = extras.isHighContrast ? scheme.onSurface : null;
        break;
    }

    final effectiveHeight = minHeight ??
        (subtitle != null
            ? FamilyDesign.primaryButtonHeight + 12
            : FamilyDesign.primaryButtonHeight);

    final effectiveLabel =
        subtitle != null && (hint == null || hint!.isEmpty)
            ? '$label. $subtitle'
            : label;

    return Semantics(
      button: true,
      enabled: enabled,
      label: effectiveLabel,
      hint: hint,
      excludeSemantics: true,
      onTap: enabled ? _handleTap : null,
      child: Opacity(
        opacity: enabled ? 1.0 : 0.55,
        child: Material(
          color: bg,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
            side: border == null
                ? BorderSide.none
                : BorderSide(
                    color: border,
                    width: extras.interactiveBorderWidth,
                  ),
          ),
          child: InkWell(
            borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
            onTap: enabled ? _handleTap : null,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                minHeight: effectiveHeight,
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
                    if (isLoading)
                      SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: fg,
                        ),
                      )
                    else if (icon != null)
                      Icon(icon, size: 24, color: fg),
                    if (isLoading || icon != null) const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            label,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleMedium?.copyWith(
                              color: fg,
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          if (subtitle != null) ...[
                            const SizedBox(height: 2),
                            Text(
                              subtitle!,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: fg.withValues(alpha: 0.85),
                                fontSize: 14,
                                height: 1.35,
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
          ),
        ),
      ),
    );
  }

  void _handleTap() {
    final tts = TtsHapticService.instance;
    tts.haptic(haptic);
    final text = speakOnPress ?? label;
    if (text.isNotEmpty) tts.speak(text);
    onPressed?.call();
  }
}

/// حالة التحميل الموحّدة.
class FamilyLoadingCard extends StatelessWidget {
  const FamilyLoadingCard({
    super.key,
    this.message = 'جارٍ التحميل…',
  });

  final String message;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Semantics(
      liveRegion: true,
      label: message,
      excludeSemantics: true,
      child: FamilyCard(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 36,
              height: 36,
              child: CircularProgressIndicator(
                strokeWidth: 3.5,
                color: theme.colorScheme.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              message,
              textAlign: TextAlign.center,
              style: theme.textTheme.bodyLarge,
            ),
          ],
        ),
      ),
    );
  }
}

/// الحالة الفارغة الموحّدة.
class FamilyEmptyCard extends StatelessWidget {
  const FamilyEmptyCard({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final extras = BasiraThemeExtras.of(context);
    return FamilyCard(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          MergeSemantics(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                ExcludeSemantics(
                  child: Container(
                    width: 56,
                    height: 56,
                    decoration: BoxDecoration(
                      color: extras.surfaceElevated,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Icon(icon, size: 28, color: extras.subtleText),
                  ),
                ),
                const SizedBox(height: 14),
                Text(
                  title,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleMedium,
                ),
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
          if (action != null) ...[
            const SizedBox(height: 16),
            action!,
          ],
        ],
      ),
    );
  }
}

/// حالة الخطأ الموحّدة مع زر إعادة المحاولة.
class FamilyErrorCard extends StatelessWidget {
  const FamilyErrorCard({
    super.key,
    required this.message,
    this.onRetry,
    this.retryLabel = 'إعادة المحاولة',
    this.retryHint,
    this.isRetrying = false,
  });

  final String message;
  final VoidCallback? onRetry;
  final String retryLabel;
  final String? retryHint;
  final bool isRetrying;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final errorColor = theme.colorScheme.error;
    return Semantics(
      liveRegion: true,
      child: FamilyCard(
        borderColor: errorColor.withValues(alpha: 0.55),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MergeSemantics(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      Icons.error_outline,
                      color: errorColor,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      message,
                      style: theme.textTheme.bodyLarge?.copyWith(
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              FamilyActionButton(
                label: retryLabel,
                hint: retryHint ?? 'يعيد المحاولة الآن',
                icon: Icons.refresh_rounded,
                tone: FamilyButtonTone.primary,
                minHeight: FamilyDesign.secondaryButtonHeight,
                isLoading: isRetrying,
                onPressed: isRetrying ? null : onRetry,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
