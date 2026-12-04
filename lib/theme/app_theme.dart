import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/constants/app_constants.dart';

/// أوضاع المظهر المدعومة في تطبيق "بصيرة".
enum AppThemePreference {
  /// الوضع الداكن الافتراضي (هادئ، منخفض التوهج، تباين WCAG AAA).
  dark,

  /// الوضع الفاتح المطابق لهوية بصيرة الرسمية.
  light,

  /// وضع التباين العالي المخصص لضعاف البصر (#121212 + #FFD600 + #FFFFFF).
  highContrast,
}

/// ثوابت الألوان الرسمية لهوية "بصيرة".
class BasiraBrandColors {
  BasiraBrandColors._();

  // ألوان الهوية المعتمدة
  static const Color deepNightBlue = Color(0xFF0F2942);
  static const Color turquoise = Color(0xFF0D9488);
  static const Color pureWhite = Color(0xFFFFFFFF);

  // الوضع الداكن (الافتراضي)
  static const Color darkScaffold = Color(0xFF091929);
  static const Color darkSurface = Color(0xFF0F2942);
  static const Color darkSurfaceElevated = Color(0xFF153554);
  static const Color darkPrimary = Color(0xFF2DD4BF);
  static const Color darkOnSurface = Color(0xFFF8FAFC);
  static const Color darkOnSurfaceVariant = Color(0xFFCBD5E1);
  static const Color darkOutline = Color(0xFF1E3A5F);
  static const Color darkError = Color(0xFFF87171);

  // الوضع الفاتح (المطابق لدليل الهوية)
  static const Color lightScaffold = Color(0xFFFFFFFF);
  static const Color lightSurface = Color(0xFFF4F7FA);
  static const Color lightSurfaceElevated = Color(0xFFE7EEF6);
  static const Color lightOnSurfaceVariant = Color(0xFF334155);
  static const Color lightOutline = Color(0xFFCBD5E1);
  static const Color lightError = Color(0xFFDC2626);
  static const Color lightSuccess = Color(0xFF0F766E);
  static const Color lightDangerText = Color(0xFFB91C1C);

  // وضع التباين العالي لضعاف البصر
  static const Color highContrastBackground = Color(0xFF121212);
  static const Color highContrastSurface = Color(0xFF1C1C1C);
  static const Color highContrastSurfaceElevated = Color(0xFF262626);
  static const Color highContrastAccent = Color(0xFFFFD600);
  static const Color highContrastError = Color(0xFFFF6B6B);

  static const LinearGradient brandGradient = LinearGradient(
    begin: AlignmentDirectional.centerStart,
    end: AlignmentDirectional.centerEnd,
    colors: [deepNightBlue, turquoise],
  );
}

/// امتداد سمة "بصيرة" لتوفير ألوان التغذية الراجعة والحدود الإضافية دون ألوان ثابتة.
@immutable
class BasiraThemeExtras extends ThemeExtension<BasiraThemeExtras> {
  const BasiraThemeExtras({
    required this.isHighContrast,
    required this.success,
    required this.onSuccess,
    required this.surfaceElevated,
    required this.subtleText,
    required this.interactiveBorderWidth,
    required this.detectionPrimary,
    required this.detectionSecondary,
    required this.onDetectionLabel,
    required this.badgeBackground,
    required this.badgeForeground,
    required this.badgeBorder,
  });

  final bool isHighContrast;
  final Color success;
  final Color onSuccess;
  final Color surfaceElevated;
  final Color subtleText;
  final double interactiveBorderWidth;
  final Color detectionPrimary;
  final Color detectionSecondary;
  final Color onDetectionLabel;
  final Color badgeBackground;
  final Color badgeForeground;
  final Color badgeBorder;

  static BasiraThemeExtras of(BuildContext context) {
    return Theme.of(context).extension<BasiraThemeExtras>() ??
        AppTheme.darkExtras;
  }

  @override
  BasiraThemeExtras copyWith({
    bool? isHighContrast,
    Color? success,
    Color? onSuccess,
    Color? surfaceElevated,
    Color? subtleText,
    double? interactiveBorderWidth,
    Color? detectionPrimary,
    Color? detectionSecondary,
    Color? onDetectionLabel,
    Color? badgeBackground,
    Color? badgeForeground,
    Color? badgeBorder,
  }) {
    return BasiraThemeExtras(
      isHighContrast: isHighContrast ?? this.isHighContrast,
      success: success ?? this.success,
      onSuccess: onSuccess ?? this.onSuccess,
      surfaceElevated: surfaceElevated ?? this.surfaceElevated,
      subtleText: subtleText ?? this.subtleText,
      interactiveBorderWidth:
          interactiveBorderWidth ?? this.interactiveBorderWidth,
      detectionPrimary: detectionPrimary ?? this.detectionPrimary,
      detectionSecondary: detectionSecondary ?? this.detectionSecondary,
      onDetectionLabel: onDetectionLabel ?? this.onDetectionLabel,
      badgeBackground: badgeBackground ?? this.badgeBackground,
      badgeForeground: badgeForeground ?? this.badgeForeground,
      badgeBorder: badgeBorder ?? this.badgeBorder,
    );
  }

  @override
  BasiraThemeExtras lerp(ThemeExtension<BasiraThemeExtras>? other, double t) {
    if (other is! BasiraThemeExtras) return this;
    return BasiraThemeExtras(
      isHighContrast: t < 0.5 ? isHighContrast : other.isHighContrast,
      success: Color.lerp(success, other.success, t) ?? success,
      onSuccess: Color.lerp(onSuccess, other.onSuccess, t) ?? onSuccess,
      surfaceElevated:
          Color.lerp(surfaceElevated, other.surfaceElevated, t) ??
              surfaceElevated,
      subtleText: Color.lerp(subtleText, other.subtleText, t) ?? subtleText,
      interactiveBorderWidth: t < 0.5
          ? interactiveBorderWidth
          : other.interactiveBorderWidth,
      detectionPrimary: Color.lerp(detectionPrimary, other.detectionPrimary, t) ??
          detectionPrimary,
      detectionSecondary:
          Color.lerp(detectionSecondary, other.detectionSecondary, t) ??
              detectionSecondary,
      onDetectionLabel:
          Color.lerp(onDetectionLabel, other.onDetectionLabel, t) ??
              onDetectionLabel,
      badgeBackground:
          Color.lerp(badgeBackground, other.badgeBackground, t) ??
              badgeBackground,
      badgeForeground:
          Color.lerp(badgeForeground, other.badgeForeground, t) ??
              badgeForeground,
      badgeBorder: Color.lerp(badgeBorder, other.badgeBorder, t) ?? badgeBorder,
    );
  }
}

/// السمة المركزية الموحّدة لتطبيق "بصيرة" (Material 3 + RTL + وصول WCAG AAA).
class AppTheme {
  AppTheme._();

  static const String primaryFontFamily = 'Cairo';
  static const List<String> fontFallback = <String>[
    'Tajawal',
    'Noto Sans Arabic',
    'sans-serif',
  ];

  static const BasiraThemeExtras darkExtras = BasiraThemeExtras(
    isHighContrast: false,
    success: BasiraBrandColors.darkPrimary,
    onSuccess: BasiraBrandColors.darkScaffold,
    surfaceElevated: BasiraBrandColors.darkSurfaceElevated,
    subtleText: BasiraBrandColors.darkOnSurfaceVariant,
    interactiveBorderWidth: 1.5,
    detectionPrimary: BasiraBrandColors.darkPrimary,
    detectionSecondary: BasiraBrandColors.pureWhite,
    onDetectionLabel: BasiraBrandColors.darkScaffold,
    badgeBackground: BasiraBrandColors.darkSurface,
    badgeForeground: BasiraBrandColors.darkPrimary,
    badgeBorder: BasiraBrandColors.darkPrimary,
  );

  static const BasiraThemeExtras lightExtras = BasiraThemeExtras(
    isHighContrast: false,
    // نستخدم درجة تركوازي داكنة (#0F766E) تحقق تباين ≥ 5.4:1 مع الأبيض في أزرار النجاح.
    success: BasiraBrandColors.lightSuccess,
    onSuccess: BasiraBrandColors.pureWhite,
    surfaceElevated: BasiraBrandColors.lightSurfaceElevated,
    subtleText: BasiraBrandColors.lightOnSurfaceVariant,
    interactiveBorderWidth: 1.5,
    detectionPrimary: BasiraBrandColors.deepNightBlue,
    detectionSecondary: BasiraBrandColors.turquoise,
    onDetectionLabel: BasiraBrandColors.pureWhite,
    badgeBackground: BasiraBrandColors.lightSurface,
    // نستخدم #0F2942 للنص الصغير داخل الشارات على الخلفية الفاتحة (تباين > 14:1).
    badgeForeground: BasiraBrandColors.deepNightBlue,
    badgeBorder: BasiraBrandColors.turquoise,
  );

  static const BasiraThemeExtras highContrastExtras = BasiraThemeExtras(
    isHighContrast: true,
    success: BasiraBrandColors.highContrastAccent,
    onSuccess: BasiraBrandColors.highContrastBackground,
    surfaceElevated: BasiraBrandColors.highContrastSurfaceElevated,
    subtleText: BasiraBrandColors.pureWhite,
    interactiveBorderWidth: 2.0,
    detectionPrimary: BasiraBrandColors.highContrastAccent,
    detectionSecondary: BasiraBrandColors.pureWhite,
    onDetectionLabel: BasiraBrandColors.highContrastBackground,
    badgeBackground: BasiraBrandColors.highContrastSurface,
    badgeForeground: BasiraBrandColors.highContrastAccent,
    badgeBorder: BasiraBrandColors.highContrastAccent,
  );

  /// السمة الداكنة الافتراضية (هادئة، منخفضة التوهج، تباين WCAG AAA).
  static ThemeData get dark {
    const scheme = ColorScheme.dark(
      primary: BasiraBrandColors.darkPrimary,
      onPrimary: BasiraBrandColors.darkScaffold,
      secondary: BasiraBrandColors.turquoise,
      onSecondary: BasiraBrandColors.pureWhite,
      surface: BasiraBrandColors.darkSurface,
      onSurface: BasiraBrandColors.darkOnSurface,
      onSurfaceVariant: BasiraBrandColors.darkOnSurfaceVariant,
      surfaceContainerHighest: BasiraBrandColors.darkSurfaceElevated,
      outline: BasiraBrandColors.darkOutline,
      error: BasiraBrandColors.darkError,
      onError: BasiraBrandColors.darkScaffold,
    );

    return _buildTheme(
      brightness: Brightness.dark,
      scheme: scheme,
      scaffoldBg: BasiraBrandColors.darkScaffold,
      extras: darkExtras,
      overlayStyle: systemUiOverlayStyle(AppThemePreference.dark),
    );
  }

  /// السمة الفاتحة المطابقة لدليل هوية "بصيرة".
  static ThemeData get light {
    const scheme = ColorScheme.light(
      primary: BasiraBrandColors.deepNightBlue,
      onPrimary: BasiraBrandColors.pureWhite,
      secondary: BasiraBrandColors.turquoise,
      onSecondary: BasiraBrandColors.pureWhite,
      surface: BasiraBrandColors.lightSurface,
      onSurface: BasiraBrandColors.deepNightBlue,
      onSurfaceVariant: BasiraBrandColors.lightOnSurfaceVariant,
      surfaceContainerHighest: BasiraBrandColors.lightSurfaceElevated,
      outline: BasiraBrandColors.lightOutline,
      error: BasiraBrandColors.lightError,
      onError: BasiraBrandColors.pureWhite,
    );

    return _buildTheme(
      brightness: Brightness.light,
      scheme: scheme,
      scaffoldBg: BasiraBrandColors.lightScaffold,
      extras: lightExtras,
      overlayStyle: systemUiOverlayStyle(AppThemePreference.light),
    );
  }

  /// سمة التباين العالي الاختيارية لضعاف البصر (#121212 + #FFD600 + #FFFFFF + حدود 2px).
  static ThemeData get highContrast {
    const scheme = ColorScheme.dark(
      primary: BasiraBrandColors.highContrastAccent,
      onPrimary: BasiraBrandColors.highContrastBackground,
      secondary: BasiraBrandColors.highContrastAccent,
      onSecondary: BasiraBrandColors.highContrastBackground,
      surface: BasiraBrandColors.highContrastSurface,
      onSurface: BasiraBrandColors.pureWhite,
      onSurfaceVariant: BasiraBrandColors.pureWhite,
      surfaceContainerHighest: BasiraBrandColors.highContrastSurfaceElevated,
      outline: BasiraBrandColors.pureWhite,
      error: BasiraBrandColors.highContrastError,
      onError: BasiraBrandColors.highContrastBackground,
    );

    return _buildTheme(
      brightness: Brightness.dark,
      scheme: scheme,
      scaffoldBg: BasiraBrandColors.highContrastBackground,
      extras: highContrastExtras,
      overlayStyle: systemUiOverlayStyle(AppThemePreference.highContrast),
    );
  }

  static ThemeData forPreference(AppThemePreference preference) {
    switch (preference) {
      case AppThemePreference.dark:
        return dark;
      case AppThemePreference.light:
        return light;
      case AppThemePreference.highContrast:
        return highContrast;
    }
  }

  static SystemUiOverlayStyle systemUiOverlayStyle(
    AppThemePreference preference,
  ) {
    switch (preference) {
      case AppThemePreference.light:
        return const SystemUiOverlayStyle(
          statusBarColor: BasiraBrandColors.lightScaffold,
          statusBarIconBrightness: Brightness.dark,
          statusBarBrightness: Brightness.light,
          systemNavigationBarColor: BasiraBrandColors.lightScaffold,
          systemNavigationBarIconBrightness: Brightness.dark,
          systemNavigationBarDividerColor: BasiraBrandColors.lightOutline,
        );
      case AppThemePreference.highContrast:
        return const SystemUiOverlayStyle(
          statusBarColor: BasiraBrandColors.highContrastBackground,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: BasiraBrandColors.highContrastBackground,
          systemNavigationBarIconBrightness: Brightness.light,
          systemNavigationBarDividerColor: BasiraBrandColors.pureWhite,
        );
      case AppThemePreference.dark:
        return const SystemUiOverlayStyle(
          statusBarColor: BasiraBrandColors.darkScaffold,
          statusBarIconBrightness: Brightness.light,
          statusBarBrightness: Brightness.dark,
          systemNavigationBarColor: BasiraBrandColors.darkScaffold,
          systemNavigationBarIconBrightness: Brightness.light,
          systemNavigationBarDividerColor: BasiraBrandColors.darkOutline,
        );
    }
  }

  static ThemeData _buildTheme({
    required Brightness brightness,
    required ColorScheme scheme,
    required Color scaffoldBg,
    required BasiraThemeExtras extras,
    required SystemUiOverlayStyle overlayStyle,
  }) {
    final base = ThemeData(
      useMaterial3: true,
      brightness: brightness,
      colorScheme: scheme,
      fontFamily: primaryFontFamily,
      fontFamilyFallback: fontFallback,
    );

    TextStyle applyFont(TextStyle style) => style.copyWith(
          fontFamily: primaryFontFamily,
          fontFamilyFallback: fontFallback,
        );

    final textTheme = base.textTheme
        .apply(
          fontFamily: primaryFontFamily,
          fontFamilyFallback: fontFallback,
          bodyColor: scheme.onSurface,
          displayColor: scheme.onSurface,
        )
        .copyWith(
          headlineMedium: applyFont(
            TextStyle(
              fontSize: AppConstants.fontTitleLarge,
              fontWeight: FontWeight.w800,
              height: 1.3,
              color: scheme.onSurface,
            ),
          ),
          titleLarge: applyFont(
            TextStyle(
              fontSize: AppConstants.fontTitle,
              fontWeight: FontWeight.w800,
              height: 1.3,
              color: scheme.onSurface,
            ),
          ),
          titleMedium: applyFont(
            TextStyle(
              fontSize: AppConstants.fontBodyLarge,
              fontWeight: FontWeight.w700,
              height: 1.4,
              color: scheme.onSurface,
            ),
          ),
          bodyLarge: applyFont(
            TextStyle(
              fontSize: AppConstants.fontBodyLarge,
              height: 1.5,
              color: scheme.onSurface,
            ),
          ),
          bodyMedium: applyFont(
            TextStyle(
              fontSize: AppConstants.fontBody,
              height: 1.5,
              color: extras.subtleText,
            ),
          ),
          labelLarge: applyFont(
            TextStyle(
              fontSize: AppConstants.fontBodyLarge,
              fontWeight: FontWeight.w800,
              color: scheme.onSurface,
            ),
          ),
        );

    final borderWidth = extras.interactiveBorderWidth;
    final buttonBorderSide = extras.isHighContrast
        ? BorderSide(color: scheme.primary, width: 2)
        : BorderSide.none;

    return base.copyWith(
      scaffoldBackgroundColor: scaffoldBg,
      textTheme: textTheme,
      extensions: <ThemeExtension<dynamic>>[extras],
      appBarTheme: AppBarTheme(
        backgroundColor: scaffoldBg,
        foregroundColor: scheme.onSurface,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: overlayStyle,
        elevation: 0,
        centerTitle: true,
        toolbarHeight: 64,
        titleTextStyle: applyFont(
          TextStyle(
            fontSize: AppConstants.fontTitle,
            fontWeight: FontWeight.w800,
            color: scheme.onSurface,
          ),
        ),
        iconTheme: IconThemeData(size: 28, color: scheme.onSurface),
      ),
      cardTheme: CardThemeData(
        color: scheme.surface,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConstants.radius),
          side: BorderSide(color: scheme.outline, width: borderWidth),
        ),
      ),
      dialogTheme: DialogThemeData(
        backgroundColor: scheme.surface,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppConstants.radius),
          side: BorderSide(color: scheme.outline, width: borderWidth),
        ),
        titleTextStyle: applyFont(
          TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w800,
            color: scheme.onSurface,
          ),
        ),
        contentTextStyle: applyFont(
          TextStyle(
            fontSize: 17,
            height: 1.45,
            color: scheme.onSurface,
          ),
        ),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize: const Size(48, 56),
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          elevation: 0,
          side: buttonBorderSide,
          textStyle: applyFont(
            const TextStyle(
              fontSize: AppConstants.fontBody,
              fontWeight: FontWeight.w800,
            ),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          minimumSize: const Size(48, 56),
          backgroundColor: scheme.primary,
          foregroundColor: scheme.onPrimary,
          side: buttonBorderSide,
          textStyle: applyFont(
            const TextStyle(
              fontSize: AppConstants.fontBody,
              fontWeight: FontWeight.w800,
            ),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
          ),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          minimumSize: const Size(48, 54),
          // في الوضع الفاتح نستخدم #0F2942 للنص (تباين ≥ 4.5:1) وليس التركوازي الصغير.
          foregroundColor:
              brightness == Brightness.light ? scheme.onSurface : scheme.primary,
          side: BorderSide(
            color: extras.isHighContrast ? scheme.primary : scheme.secondary,
            width: extras.isHighContrast ? 2 : 1.5,
          ),
          textStyle: applyFont(
            const TextStyle(
              fontSize: AppConstants.fontBody,
              fontWeight: FontWeight.w800,
            ),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor:
              brightness == Brightness.light ? scheme.primary : scheme.primary,
          textStyle: applyFont(
            const TextStyle(
              fontSize: AppConstants.fontBody,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
      iconButtonTheme: IconButtonThemeData(
        style: IconButton.styleFrom(
          minimumSize: const Size(48, 48),
          foregroundColor: scheme.onSurface,
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: extras.surfaceElevated,
        labelStyle: applyFont(
          TextStyle(
            fontSize: AppConstants.fontBody,
            color: extras.subtleText,
          ),
        ),
        hintStyle: applyFont(
          TextStyle(
            fontSize: 16,
            color: extras.subtleText.withValues(alpha: 0.8),
          ),
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outline, width: borderWidth),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.outline, width: borderWidth),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: BorderSide(color: scheme.primary, width: 2.5),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.onPrimary
              : extras.subtleText,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? scheme.primary
              : extras.surfaceElevated,
        ),
        trackOutlineColor: WidgetStateProperty.all(scheme.outline),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: scheme.surface,
        contentTextStyle: applyFont(
          TextStyle(
            fontSize: AppConstants.fontBody,
            fontWeight: FontWeight.w700,
            color: scheme.onSurface,
          ),
        ),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: scheme.outline, width: borderWidth),
        ),
        behavior: SnackBarBehavior.floating,
      ),
      dividerTheme: DividerThemeData(
        color: scheme.outline,
        thickness: 1,
      ),
    );
  }
}
