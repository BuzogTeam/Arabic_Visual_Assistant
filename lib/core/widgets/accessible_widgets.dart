import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import '../services/tts_haptic_service.dart';
import '../theme/app_colors.dart';

/// شعار تطبيق "بصيرة" البصري مع الاسم.
class BaseeraLogoHeader extends StatelessWidget {
  const BaseeraLogoHeader({super.key, this.onSettingsTap});

  final VoidCallback? onSettingsTap;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        // أيقونة الشعار (عين داخل إطار دائري هادئ)
        Container(
          width: 52,
          height: 52,
          decoration: BoxDecoration(
            color: AppColors.navy,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                color: AppColors.navy.withValues(alpha: 0.15),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Stack(
            alignment: Alignment.center,
            children: [
              Icon(Icons.visibility_rounded, color: AppColors.white, size: 28),
              Positioned(
                top: 9,
                right: 9,
                child: CircleAvatar(
                  radius: 3.5,
                  backgroundColor: AppColors.teal,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 14),
        const Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'بصيرة',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w800,
                  color: AppColors.navy,
                  height: 1.1,
                ),
              ),
              SizedBox(height: 2),
              Text(
                'مساعدك البصري الذكي',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        if (onSettingsTap != null)
          Semantics(
            button: true,
            label: 'الإعدادات',
            hint: 'ضبط سرعة النطق وإعدادات التطبيق',
            child: Material(
              color: AppColors.white,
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
                    border: Border.all(color: AppColors.border, width: 1.5),
                  ),
                  child: const Icon(
                    Icons.settings_rounded,
                    color: AppColors.navy,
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

/// زر ضخم متاح للمكفوفين بدون أي Overflow وبألوان هادئة.
class BigActionButton extends StatelessWidget {
  const BigActionButton({
    super.key,
    required this.label,
    required this.icon,
    required this.onPressed,
    this.hint,
    this.subtitle,
    this.background = AppColors.navy,
    this.foreground = AppColors.white,
    this.borderColor,
    this.speakOnPress,
    this.haptic = HapticKind.tap,
    this.expand = false,
  });

  final String label;
  final IconData icon;
  final VoidCallback? onPressed;
  final String? hint;
  final String? subtitle;
  final Color background;
  final Color foreground;
  final Color? borderColor;
  final String? speakOnPress;
  final HapticKind haptic;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final radius = BorderRadius.circular(22);

    final content = Padding(
      padding: EdgeInsets.symmetric(
        horizontal: 20,
        vertical: expand ? 14 : 16,
      ),
      child: Row(
        children: [
          Container(
            width: expand ? 58 : 48,
            height: expand ? 58 : 48,
            decoration: BoxDecoration(
              color: foreground.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Icon(icon, size: expand ? 32 : 26, color: foreground),
          ),
          const SizedBox(width: 16),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: foreground,
                    fontSize: expand ? 21 : 19,
                    fontWeight: FontWeight.w800,
                    height: 1.2,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: foreground.withValues(alpha: 0.85),
                      fontSize: 14,
                      fontWeight: FontWeight.w500,
                      height: 1.25,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Icon(
            Icons.arrow_forward_ios_rounded,
            size: 18,
            color: foreground.withValues(alpha: 0.7),
          ),
        ],
      ),
    );

    final body = expand
        ? SizedBox.expand(
            child: Align(alignment: Alignment.centerRight, child: content))
        : ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: 76,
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
              color: background,
              borderRadius: radius,
              border: Border.all(
                color: borderColor ?? background,
                width: borderColor != null ? 2 : 1,
              ),
              boxShadow: [
                BoxShadow(
                  color: AppColors.navy.withValues(alpha: 0.08),
                  blurRadius: 12,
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

/// شارة هادئة.
class AiBadge extends StatelessWidget {
  const AiBadge(
      {super.key, required this.text, this.icon = Icons.auto_awesome});

  final String text;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: text,
      excludeSemantics: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: AppColors.tealSoft,
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: AppColors.teal.withValues(alpha: 0.3)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: AppColors.teal, size: 18),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.teal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// بطاقة معلومات بيضاء هادئة بحدود ناعمة.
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
        color: AppColors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: borderColor ?? AppColors.border, width: 1.5),
      ),
      child: child,
    );
  }
}
