import 'package:flutter/material.dart';

/// نظام ألوان «بصيرة» الهادئ وعالي التباين (لونان رئيسيان فقط + تدرجات مريحة).
///
/// مصمم خصيصاً لراحة ضعاف البصر والمكفوفين دون إزعاج بصري أو تشتيت:
///  - اللون الأول (الأساسي الداكن): كحلي أرجواني هادئ (#120E24 / #1C1636 / #261F47)
///  - اللون الثاني (التمييز الدافئ): ذهبي ناعم عالي الوضوح (#F2B84B)
class AppColors {
  AppColors._();

  /// الخلفية الأساسية (كحلي أرجواني هادئ ومريح للعين).
  static const Color background = Color(0xFF120E24);

  /// سطح البطاقات.
  static const Color surface = Color(0xFF1C1636);

  /// سطح أعلى قليلاً (حقول الإدخال، أزرار ثانوية).
  static const Color surfaceHigh = Color(0xFF261F47);

  /// اللون التمييزي الأساسي: ذهبي دافئ هادئ وعالي التباين.
  static const Color yellow = Color(0xFFF2B84B);

  /// اللون التكميلي الهادئ: أبيض لافندري ناعم متناغم مع الهوية.
  static const Color sky = Color(0xFFD8CFF2);

  static const Color textPrimary = Color(0xFFF8F7FC);
  static const Color textSecondary = Color(0xFFC9C2DE);

  /// لون النص/الأيقونة فوق الأزرار الفاتحة (الذهبي أو اللافندري).
  static const Color onAccent = Color(0xFF120E24);

  /// ألوان حالات هادئة ومتناغمة غير صارخة.
  static const Color danger = Color(0xFFE58A8A);
  static const Color success = Color(0xFF8FD6B5);

  /// حدود العناصر بوضوح هادئ ومتوازن.
  static const Color border = Color(0xFF4A3F78);
}
