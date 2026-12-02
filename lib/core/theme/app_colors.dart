import 'package:flutter/material.dart';

/// نظام ألوان "بصيرة" الهادئ وعالي التباين (أبيض + أزرق ليلي هادئ + تركواز هادئ).
class AppColors {
  AppColors._();

  // الألوان الأساسية المعتمدة
  static const Color white = Color(0xFFFFFFFF);
  static const Color background = Color(0xFFF8FAFC); // أبيض ثلجي مريح للعين
  static const Color surface = Color(0xFFFFFFFF); // بطاقات بيضاء نقية
  static const Color surfaceHigh =
      Color(0xFFF1F5F9); // رمادي فاتح جداً للبطاقات الثانوية

  // اللون الأول: أزرق ليلي هادئ ووقور (تباين 14:1 مع الأبيض)
  static const Color navy = Color(0xFF0F2942);
  // اللون الثاني: تركواز طبي هادئ ومريح للأعصاب (تباين عالٍ مع الأبيض)
  static const Color teal = Color(0xFF0D9488);
  static const Color tealSoft = Color(0xFFE6F4F1);

  // نصوص وحدود واضحة
  static const Color textPrimary = Color(0xFF0F2942);
  static const Color textSecondary = Color(0xFF475569);
  static const Color border = Color(0xFFCBD5E1);
  static const Color onAccent = Color(0xFFFFFFFF);

  // التوافق مع أسماء الألوان في باقي الشاشات دون كسر الترجمة
  static const Color yellow = navy;
  static const Color sky = teal;
  static const Color danger = Color(0xFFB91C1C);
  static const Color success = teal;

  static const LinearGradient cardGradient = LinearGradient(
    begin: Alignment.topLeft,
    end: Alignment.bottomRight,
    colors: [Color(0xFFFFFFFF), Color(0xFFF1F5F9)],
  );
}
