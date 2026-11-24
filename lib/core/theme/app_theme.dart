import 'package:flutter/material.dart';

import '../constants/app_constants.dart';
import 'app_colors.dart';

/// السمة العامة للتطبيق وفق قواعد HCI للمكفوفين وضعاف البصر:
///  - تباين عالٍ، أزرار ≥ 72px، عناوين 24–28sp، نص أساسي 18–20sp.
class AppTheme {
  AppTheme._();

  static ThemeData get dark {
    const scheme = ColorScheme.dark(
      primary: AppColors.yellow,
      onPrimary: AppColors.onAccent,
      secondary: AppColors.sky,
      onSecondary: AppColors.onAccent,
      surface: AppColors.surface,
      onSurface: AppColors.textPrimary,
      error: AppColors.danger,
      onError: AppColors.onAccent,
    );

    final base = ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      colorScheme: scheme,
    );

    final textTheme = base.textTheme
        .apply(
          bodyColor: AppColors.textPrimary,
          displayColor: AppColors.textPrimary,
        )
        .copyWith(
          headlineMedium: const TextStyle(
            fontSize: AppConstants.fontTitleLarge,
            fontWeight: FontWeight.w800,
            height: 1.3,
            color: AppColors.textPrimary,
          ),
          titleLarge: const TextStyle(
            fontSize: AppConstants.fontTitle,
            fontWeight: FontWeight.w800,
            height: 1.3,
            color: AppColors.textPrimary,
          ),
          titleMedium: const TextStyle(
            fontSize: AppConstants.fontBodyLarge,
            fontWeight: FontWeight.w700,
            height: 1.4,
            color: AppColors.textPrimary,
          ),
          bodyLarge: const TextStyle(
            fontSize: AppConstants.fontBodyLarge,
            height: 1.5,
            color: AppColors.textPrimary,
          ),
          bodyMedium: const TextStyle(
            fontSize: AppConstants.fontBody,
            height: 1.5,
            color: AppColors.textSecondary,
          ),
          labelLarge: const TextStyle(
            fontSize: AppConstants.fontBodyLarge,
            fontWeight: FontWeight.w800,
          ),
        );

    return base.copyWith(
      scaffoldBackgroundColor: AppColors.background,
      textTheme: textTheme,
      appBarTheme: const AppBarTheme(
        backgroundColor: AppColors.background,
        foregroundColor: AppColors.textPrimary,
        elevation: 0,
        centerTitle: true,
        toolbarHeight: 64,
        titleTextStyle: TextStyle(
          fontSize: AppConstants.fontTitle,
          fontWeight: FontWeight.w800,
          color: AppColors.textPrimary,
        ),
        iconTheme: IconThemeData(size: 32, color: AppColors.yellow),
      ),
      elevatedButtonTheme: ElevatedButtonThemeData(
        style: ElevatedButton.styleFrom(
          minimumSize:
              const Size(double.infinity, AppConstants.minButtonHeight),
          backgroundColor: AppColors.yellow,
          foregroundColor: AppColors.onAccent,
          textStyle: const TextStyle(
            fontSize: AppConstants.fontBodyLarge,
            fontWeight: FontWeight.w800,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppConstants.radius),
          ),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          minimumSize: const Size(72, AppConstants.minButtonHeight),
          foregroundColor: AppColors.sky,
          textStyle: const TextStyle(
            fontSize: AppConstants.fontBodyLarge,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: AppColors.surfaceHigh,
        labelStyle: const TextStyle(
          fontSize: AppConstants.fontBody,
          color: AppColors.textSecondary,
        ),
        contentPadding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.border, width: 2),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.border, width: 2),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(16),
          borderSide: const BorderSide(color: AppColors.sky, width: 3),
        ),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AppColors.onAccent
              : AppColors.textSecondary,
        ),
        trackColor: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? AppColors.yellow
              : AppColors.surfaceHigh,
        ),
        trackOutlineColor: WidgetStateProperty.all(AppColors.border),
      ),
      snackBarTheme: const SnackBarThemeData(
        backgroundColor: AppColors.surfaceHigh,
        contentTextStyle: TextStyle(
          fontSize: AppConstants.fontBodyLarge,
          color: AppColors.textPrimary,
        ),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}
