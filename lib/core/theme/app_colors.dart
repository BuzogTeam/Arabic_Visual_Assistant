import 'package:flutter/material.dart';

import '../../theme/app_theme.dart';

/// ألوان الهوية المرجعية لتطبيق "بصيرة" (مفضّل استخدام `Theme.of(context).colorScheme`).
class AppColors {
  AppColors._();

  static const Color deepNightBlue = BasiraBrandColors.deepNightBlue;
  static const Color turquoise = BasiraBrandColors.turquoise;
  static const Color luminousTurquoise = BasiraBrandColors.darkPrimary;
  static const Color pureWhite = BasiraBrandColors.pureWhite;
  static const Color darkScaffold = BasiraBrandColors.darkScaffold;
  static const Color highContrastYellow = BasiraBrandColors.highContrastAccent;

  static const LinearGradient brandGradient = BasiraBrandColors.brandGradient;
}
