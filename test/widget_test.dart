import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:speech_to_text/speech_to_text.dart';
import 'package:arabic_visual_assistant/core/services/arabic_locale_resolver.dart';
import 'package:arabic_visual_assistant/core/services/camera_helper.dart';
import 'package:arabic_visual_assistant/core/services/family_help_service.dart';
import 'package:arabic_visual_assistant/features/cloud_ai/presentation/cloud_ask_screen.dart';
import 'package:arabic_visual_assistant/main.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';

void main() {
  testWidgets('Basira SplashScreen shows brand identity and transitions home', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ShiraaApp(showSplash: true));
    await tester.pump();

    expect(find.text('بصيرة'), findsOneWidget);
    expect(find.text('مساعدك البصري الذكي'), findsOneWidget);

    await tester.pump(const Duration(milliseconds: 1600));
    await tester.pumpAndSettle();

    expect(find.text('بصيرة'), findsOneWidget);
    expect(find.text('استكشاف المحيط'), findsOneWidget);
    expect(find.text('اسأل المساعد الذكي'), findsOneWidget);
    expect(find.text('اطلب مساعدة العائلة'), findsOneWidget);
  });

  testWidgets('Basira HomeScreen renders primary accessible actions', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(const ShiraaApp(showSplash: false));
    await tester.pump();

    expect(find.text('بصيرة'), findsOneWidget);
    expect(find.text('استكشاف المحيط'), findsOneWidget);
    expect(find.text('اسأل المساعد الذكي'), findsOneWidget);
    expect(find.text('اطلب مساعدة العائلة'), findsOneWidget);
  });

  testWidgets('CloudAskScreen renders wired cloud vision controls', (
    WidgetTester tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const CloudAskScreen(),
      ),
    );
    await tester.pump();

    expect(find.text('اسأل بصوتك'), findsOneWidget);
    expect(find.text('صِف المشهد'), findsOneWidget);
    expect(find.text('اقرأ النص'), findsOneWidget);
    expect(find.text('قراءة دواء'), findsOneWidget);
    expect(find.text('قراءة فاتورة'), findsOneWidget);
  });

  test('AutoTorchController applies hysteresis, debounce, and manual override',
      () {
    final controller = AutoTorchController();

    // Requires 3 consecutive dark frames (< 42) to turn ON
    expect(controller.evaluateLuminance(30), isNull);
    expect(controller.evaluateLuminance(35), isNull);
    // Single bright frame resets dark streak
    expect(controller.evaluateLuminance(60), isNull);
    expect(controller.evaluateLuminance(20), isNull);
    expect(controller.evaluateLuminance(25), isNull);
    expect(controller.evaluateLuminance(40), FlashMode.torch);
    controller.markTorchState(true);

    // Mid-brightness (42..170) caused by torch lighting scene must NOT strobe OFF
    for (var i = 0; i < 10; i++) {
      expect(controller.evaluateLuminance(120), isNull);
    }

    // Requires 5 consecutive bright frames (> 170) to turn OFF
    for (var i = 0; i < 4; i++) {
      expect(controller.evaluateLuminance(185), isNull);
    }
    expect(controller.evaluateLuminance(190), FlashMode.off);
    controller.markTorchState(false);

    // Manual override suppresses auto changes for the session
    controller.markTorchState(true, manualOverride: true);
    for (var i = 0; i < 8; i++) {
      expect(controller.evaluateLuminance(220), isNull);
    }
  });

  test('ArabicLocaleResolver prefers system Arabic or installed ar* locale', () {
    final locales = <LocaleName>[
      LocaleName('en_US', 'English (US)'),
      LocaleName('ar_EG', 'Arabic (Egypt)'),
      LocaleName('ar_SA', 'Arabic (Saudi Arabia)'),
    ];

    // Prefers system Arabic locale when installed
    expect(
      ArabicLocaleResolver.selectBestArabicLocale(
        availableLocales: locales,
        systemLocale: LocaleName('ar_EG', 'Arabic (Egypt)'),
        isWeb: false,
      ),
      'ar_EG',
    );

    // Falls back to installed ar_SA when system is non-Arabic
    expect(
      ArabicLocaleResolver.selectBestArabicLocale(
        availableLocales: locales,
        systemLocale: LocaleName('en_US', 'English'),
        isWeb: false,
      ),
      'ar_SA',
    );

    // Picks any available ar* locale when ar_SA is missing
    expect(
      ArabicLocaleResolver.selectBestArabicLocale(
        availableLocales: <LocaleName>[
          LocaleName('en_US', 'English'),
          LocaleName('ar_AE', 'Arabic (UAE)'),
        ],
        systemLocale: LocaleName('en_US', 'English'),
        isWeb: false,
      ),
      'ar_AE',
    );

    // Returns null on Android (device default) vs 'ar-SA' on Web when empty
    expect(
      ArabicLocaleResolver.selectBestArabicLocale(
        availableLocales: const <LocaleName>[],
        systemLocale: LocaleName('en_US', 'English'),
        isWeb: false,
      ),
      isNull,
    );
    expect(
      ArabicLocaleResolver.selectBestArabicLocale(
        availableLocales: const <LocaleName>[],
        systemLocale: null,
        isWeb: true,
      ),
      'ar-SA',
    );
  });

  test('FamilyHelpService.normalizeInviteCode converts Arabic-Indic digits', () {
    expect(FamilyHelpService.normalizeInviteCode(' a٧k-٩m٢ '), 'A7K9M2');
    expect(FamilyHelpService.normalizeInviteCode('  ٠١٢٣٤٥٦٧٨٩  '), '0123456789');
    expect(FamilyHelpService.normalizeInviteCode('ab–۳۴۵'), 'AB345');
  });
}
