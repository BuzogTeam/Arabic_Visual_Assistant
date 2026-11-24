import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../services/tts_haptic_service.dart';
import '../theme/app_colors.dart';

/// زر ضخم متاح للمكفوفين: ارتفاع ≥ 72px، Semantics كامل، اهتزاز + نطق عند الضغط.
class BigActionButton extends StatelessWidget {
  const BigActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.hint,
    this.subtitle,
    this.background = AppColors.yellow,
    this.foreground = AppColors.onAccent,
    this.borderColor,
    this.speakOnPress,
    this.haptic = HapticKind.tap,
    this.expand = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;

  /// تلميح يقرؤه قارئ الشاشة (TalkBack/VoiceOver) بعد اسم الزر.
  final String? hint;
  final String? subtitle;
  final Color background;
  final Color foreground;
  final Color? borderColor;

  /// نص النطق عند الضغط. null = اسم الزر، ''(فارغ) = بدون نطق (الشاشة تنطق بنفسها).
  final String? speakOnPress;
  final HapticKind haptic;

  /// true: يملأ الارتفاع المتاح (للشاشة الرئيسية).
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(AppConstants.radius);

    final content = Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: expand ? 48 : 36, color: foreground),
          const SizedBox(width: AppConstants.spacing),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  style: theme.textTheme.titleLarge?.copyWith(
                    color: foreground,
                    fontSize: expand
                        ? AppConstants.fontTitleLarge
                        : AppConstants.fontBodyLarge + 2,
                  ),
                ),
                if (subtitle != null)
                  Text(
                    subtitle!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: foreground,
                      fontSize: AppConstants.fontBody,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    final sized = expand
        ? SizedBox.expand(child: Center(child: content))
        : ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: AppConstants.minButtonHeight,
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
      onTap: enabled ? () => _handlePress() : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.5,
        child: Material(
          color: background,
          shape: RoundedRectangleBorder(
            borderRadius: radius,
            side: borderColor == null
                ? BorderSide.none
                : BorderSide(color: borderColor!, width: 3),
          ),
          child: InkWell(
            borderRadius: radius,
            onTap: enabled ? _handlePress : null,
            focusColor: Colors.white24,
            child: sized,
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

/// شارة صغيرة توضّح دور الذكاء الاصطناعي في التجربة (مطلب شراع 2026).
class AiBadge extends StatelessWidget {
  const AiBadge({super.key, required this.text, this.icon = Icons.auto_awesome});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.sky, width: 2),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: AppColors.sky, size: 24),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                style: const TextStyle(
                  fontSize: AppConstants.fontBody,
                  fontWeight: FontWeight.w700,
                  color: AppColors.sky,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// بطاقة معلومات بسطح داكن وحدود واضحة.
class InfoCard extends StatelessWidget {
  const InfoCard({super.key, required this.child, this.borderColor});

  final Widget child;
  final Color? borderColor;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(AppConstants.spacing),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppConstants.radius),
        border: Border.all(color: borderColor ?? AppColors.border, width: 2),
      ),
      child: child,
    );
  }
}
