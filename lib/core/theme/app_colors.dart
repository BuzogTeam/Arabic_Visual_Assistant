import 'package:flutter/material.dart';

/// نظام الألوان عالي التباين (WCAG AAA ≥ 7:1 للنصوص).
///
/// نسب التباين المحسوبة فعلياً على الخلفية الداكنة #0A0E14:
///  - الأصفر #FFD60A  ≈ 13.7:1
///  - السماوي #38BDF8 ≈ 9.0:1
///  - الأبيض #FFFFFF  ≈ 19.3:1
///  - الرمادي الفاتح (نص ثانوي) #D1D9E6 ≈ 13.6:1
///  - الأحمر الفاتح (تحذير) #FF8A80 ≈ 8.5:1
///  - الأخضر (نجاح) #4ADE80 ≈ 11.1:1
///  - النص الداكن #0A0E14 على الأصفر ≈ 13.7:1 وعلى السماوي ≈ 9.0:1
class AppColors {
  AppColors._();

  /// الخلفية الأساسية (داكنة جداً).
  static const Color background = Color(0xFF0A0E14);

  /// سطح البطاقات.
  static const Color surface = Color(0xFF121823);

  /// سطح أعلى قليلاً (حقول الإدخال، أزرار ثانوية).
  static const Color surfaceHigh = Color(0xFF1B2433);

  /// اللون الأساسي: أصفر تحذيري عالي الوضوح.
  static const Color yellow = Color(0xFFFFD60A);

  /// اللون الثانوي: أزرق سماوي واضح.
  static const Color sky = Color(0xFF38BDF8);

  static const Color textPrimary = Color(0xFFFFFFFF);
  static const Color textSecondary = Color(0xFFD1D9E6);

  /// لون النص/الأيقونة فوق الأصفر أو السماوي.
  static const Color onAccent = Color(0xFF0A0E14);

  static const Color danger = Color(0xFFFF8A80);
  static const Color success = Color(0xFF4ADE80);

  /// حدود العناصر (تباين ≥ 3:1 للعناصر غير النصية).
  static const Color border = Color(0xFF5B6B80);
}
