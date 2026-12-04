import 'package:arabic_visual_assistant/core/services/app_settings.dart';
import 'package:arabic_visual_assistant/core/widgets/voice_guide_sheet.dart';
import 'package:arabic_visual_assistant/main.dart';
import 'package:arabic_visual_assistant/services/voice_command_router.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('normalizeArabic', () {
    test('normalizes hamza forms, taa marbuta, alif maqsura, diacritics, and spaces', () {
      expect(normalizeArabic('  أَإِآلَةٌ   عَلَى  '), 'اااله علي');
      expect(normalizeArabic('العَائِلَة'), 'العائله');
      expect(normalizeArabic('مُسَاعَدَةُ   العَائِلَةِ'), 'مساعده العائله');
      expect(normalizeArabic('الإعدادات'), 'الاعدادات');
      expect(normalizeArabic('كِفَايَة'), 'كفايه');
      expect(normalizeArabic('اِقْرَأ النَّصّ'), 'اقرا النص');
      expect(normalizeArabic('أَرسِل   مَوقِعي'), 'ارسل موقعي');
      expect(normalizeArabic('إلى   المستشفى'), 'الي المستشفي');
      expect(normalizeArabic('تَوَقَّـفْ'), 'توقف');
      expect(normalizeArabic('   '), '');
    });
  });

  group('VoiceCommandRouter parsing across Arabic dialects', () {
    late VoiceCommandRouter router;

    setUp(() {
      router = VoiceCommandRouter(
        onStopTts: () async {},
        onSpeak: (_) async {},
        onHaptic: (_) async {},
        onRepeatLast: () async {},
        onThemeChange: (_) async {},
      );
    });

    test('parses priority interrupt commands with highest priority', () {
      for (final phrase in <String>[
        'توقف',
        'تَوَقَّفْ',
        'اسكت',
        'كفايه',
        'كفاية',
        'كفى',
        'وقف',
        'يا مساعد اسكت',
        'كفاية وصف المشهد',
      ]) {
        expect(
          router.parse(phrase),
          VoiceCommandIntent.interrupt,
          reason: 'Expected interrupt for "$phrase"',
        );
      }
    });

    test('parses global navigation commands', () {
      for (final phrase in <String>[
        'استكشاف',
        'استكشاف المحيط',
        'الطريق',
        'العوائق',
      ]) {
        expect(
          router.parse(phrase),
          VoiceCommandIntent.navigateExplore,
          reason: 'Expected navigateExplore for "$phrase"',
        );
      }

      for (final phrase in <String>[
        'المساعد',
        'المساعد الذكي',
        'اسال المساعد',
        'اسأل المساعد',
        'وصف',
      ]) {
        expect(
          router.parse(phrase),
          VoiceCommandIntent.navigateAiAssistant,
          reason: 'Expected navigateAiAssistant for "$phrase"',
        );
      }

      for (final phrase in <String>[
        'العائله',
        'العائلة',
        'العايلة',
        'مساعده العائله',
        'مساعدة العائلة',
        'طوارئ',
        'طواري',
        'نجده',
        'نجدة',
      ]) {
        expect(
          router.parse(phrase),
          VoiceCommandIntent.navigateFamily,
          reason: 'Expected navigateFamily for "$phrase"',
        );
      }

      for (final phrase in <String>['الاعدادات', 'الإعدادات', 'الضبط']) {
        expect(
          router.parse(phrase),
          VoiceCommandIntent.navigateSettings,
          reason: 'Expected navigateSettings for "$phrase"',
        );
      }

      expect(router.parse('رجوع'), VoiceCommandIntent.navigateBack);
      expect(router.parse('ارجع'), VoiceCommandIntent.navigateBack);
      expect(router.parse('الرئيسيه'), VoiceCommandIntent.navigateHome);
      expect(router.parse('الرئيسية'), VoiceCommandIntent.navigateHome);
    });

    test('parses Explore screen contextual actions accurately without collisions', () {
      expect(router.parse('شغل الفلاش'), VoiceCommandIntent.exploreFlashOn);
      expect(router.parse('طف الفلاش'), VoiceCommandIntent.exploreFlashOff);
      expect(router.parse('طفي الفلاش'), VoiceCommandIntent.exploreFlashOff);
      expect(router.parse('اطفئ الفلاش'), VoiceCommandIntent.exploreFlashOff);
      expect(router.parse('اوقف الفلاش'), VoiceCommandIntent.exploreFlashOff);
      expect(router.parse('ابدا'), VoiceCommandIntent.exploreStart);
      expect(router.parse('ابدأ'), VoiceCommandIntent.exploreStart);
      expect(router.parse('اوقف'), VoiceCommandIntent.exploreStop);
      expect(router.parse('أوقف'), VoiceCommandIntent.exploreStop);
      expect(router.parse('وقف الفحص'), VoiceCommandIntent.exploreStop);
      expect(router.parse('كتم'), VoiceCommandIntent.exploreMute);
      expect(router.parse('كتم الصوت'), VoiceCommandIntent.exploreMute);
      expect(router.parse('شغل الصوت'), VoiceCommandIntent.exploreUnmute);
    });

    test('parses AI Assistant contextual actions accurately', () {
      expect(router.parse('صف المشهد'), VoiceCommandIntent.aiDescribeScene);
      expect(router.parse('صِف المشهد'), VoiceCommandIntent.aiDescribeScene);
      expect(router.parse('اقرا النص'), VoiceCommandIntent.aiReadText);
      expect(router.parse('اقرأ النص'), VoiceCommandIntent.aiReadText);
      expect(router.parse('اعد'), VoiceCommandIntent.aiRepeat);
      expect(router.parse('أعد'), VoiceCommandIntent.aiRepeat);
      expect(router.parse('كرر'), VoiceCommandIntent.aiRepeat);
    });

    test('parses Family Circle contextual actions accurately', () {
      expect(router.parse('مساعده عامه'), VoiceCommandIntent.familyGeneralSos);
      expect(router.parse('مساعدة عامة'), VoiceCommandIntent.familyGeneralSos);
      expect(router.parse('استغاثه'), VoiceCommandIntent.familyGeneralSos);
      expect(router.parse('استغاثة'), VoiceCommandIntent.familyGeneralSos);
      // كلمة «مساعدة» المفردة لا تطلق SOS تلقائياً منعاً للإنذارات الكاذبة
      expect(router.parse('مساعدة'), VoiceCommandIntent.navigateFamily);
      expect(router.parse('ارسل موقعي'), VoiceCommandIntent.familySendLocation);
      expect(router.parse('أرسل موقعي'), VoiceCommandIntent.familySendLocation);
      expect(router.parse('اتصل بالعائله'), VoiceCommandIntent.familyCall);
      expect(router.parse('اتصل بالعائلة'), VoiceCommandIntent.familyCall);
    });

    test('parses global theme and accessibility commands accurately', () {
      expect(router.parse('تباين عالي'), VoiceCommandIntent.themeHighContrast);
      expect(
        router.parse('التباين العالي'),
        VoiceCommandIntent.themeHighContrast,
      );
      expect(router.parse('وضع ليلي'), VoiceCommandIntent.themeDark);
      expect(router.parse('الوضع الليلي'), VoiceCommandIntent.themeDark);
      expect(router.parse('وضع نهاري'), VoiceCommandIntent.themeLight);
      expect(router.parse('الوضع النهاري'), VoiceCommandIntent.themeLight);
    });
  });

  group('VoiceCommandRouter execution, priority interrupt, and screen scoping', () {
    test('interrupt stops TTS immediately from any screen without follow-up speech', () async {
      var stopCalls = 0;
      final spoken = <String>[];
      var screenInterruptCalled = false;

      final router = VoiceCommandRouter(
        onStopTts: () async => stopCalls++,
        onSpeak: (text) async => spoken.add(text),
        onHaptic: (_) async {},
        onRepeatLast: () async {},
        onThemeChange: (_) async {},
      );

      final owner = Object();
      router.registerScreen(
        owner: owner,
        screenId: VoiceScreenId.explore,
        screenTitle: 'استكشاف المحيط',
        handlers: const {},
        onInterrupt: () => screenInterruptCalled = true,
      );

      final result = await router.handleVoiceInput('توقف');
      expect(result.handled, isTrue);
      expect(result.intent, VoiceCommandIntent.interrupt);
      expect(stopCalls, greaterThanOrEqualTo(1));
      expect(screenInterruptCalled, isTrue);
      expect(spoken, isEmpty);
    });

    test('routes contextual screen callbacks and restores previous screen on unregister', () async {
      final events = <String>[];
      final spoken = <String>[];

      final router = VoiceCommandRouter(
        onStopTts: () async => events.add('stopTts'),
        onSpeak: (t) async => spoken.add(t),
        onHaptic: (_) async {},
        onRepeatLast: () async => events.add('repeatLast'),
        onThemeChange: (pref) async => events.add('theme:${pref.name}'),
        onNavigate: (req) async {
          events.add('nav:${req.destination.name}');
          return true;
        },
        onBack: ({required bool toHome}) async {
          events.add(toHome ? 'home' : 'back');
          return true;
        },
      );

      final homeOwner = Object();
      router.registerScreen(
        owner: homeOwner,
        screenId: VoiceScreenId.home,
        screenTitle: 'الشاشة الرئيسية',
        handlers: const {},
      );

      final exploreOwner = Object();
      router.registerScreen(
        owner: exploreOwner,
        screenId: VoiceScreenId.explore,
        screenTitle: 'استكشاف المحيط',
        handlers: <VoiceCommandIntent, VoiceCommandCallback>{
          VoiceCommandIntent.exploreFlashOn: () => events.add('flash:on'),
          VoiceCommandIntent.exploreFlashOff: () => events.add('flash:off'),
          VoiceCommandIntent.exploreStart: () => events.add('scan:start'),
          VoiceCommandIntent.exploreStop: () => events.add('scan:stop'),
          VoiceCommandIntent.exploreMute: () => events.add('audio:mute'),
          VoiceCommandIntent.exploreUnmute: () => events.add('audio:unmute'),
        },
        onBeforeLeave: () => events.add('explore:cleanup'),
      );

      await router.handleVoiceInput('شغل الفلاش');
      await router.handleVoiceInput('طف الفلاش');
      await router.handleVoiceInput('ابدأ');
      await router.handleVoiceInput('أوقف');
      await router.handleVoiceInput('كتم');
      await router.handleVoiceInput('شغل الصوت');
      await router.handleVoiceInput('تباين عالي');
      await router.handleVoiceInput('وضع ليلي');
      await router.handleVoiceInput('وضع نهاري');
      await router.handleVoiceInput('الإعدادات');

      expect(events, <String>[
        'flash:on',
        'flash:off',
        'scan:start',
        'scan:stop',
        'audio:mute',
        'audio:unmute',
        'theme:highContrast',
        'theme:dark',
        'theme:light',
        'explore:cleanup',
        'nav:settings',
      ]);

      // Unregister Explore -> Home becomes active again
      router.unregisterScreen(exploreOwner);
      expect(router.activeScreenId, VoiceScreenId.home);
      final guide = router.getContextualGuide();
      expect(guide.screenId, VoiceScreenId.home);
      expect(guide.navigationItems, isNotEmpty);
      expect(guide.accessibilityItems, isNotEmpty);
      expect(guide.interruptItems, isNotEmpty);
    });

    test('routes AI Assistant and Family Circle contextual callbacks', () async {
      final events = <String>[];
      final router = VoiceCommandRouter(
        onStopTts: () async {},
        onSpeak: (_) async {},
        onHaptic: (_) async {},
        onRepeatLast: () async {},
        onThemeChange: (_) async {},
      );

      final aiOwner = Object();
      router.registerScreen(
        owner: aiOwner,
        screenId: VoiceScreenId.aiAssistant,
        screenTitle: 'المساعد الذكي',
        handlers: <VoiceCommandIntent, VoiceCommandCallback>{
          VoiceCommandIntent.aiDescribeScene: () => events.add('ai:describe'),
          VoiceCommandIntent.aiReadText: () => events.add('ai:readText'),
          VoiceCommandIntent.aiRepeat: () => events.add('ai:repeat'),
        },
      );

      await router.handleVoiceInput('صف المشهد');
      await router.handleVoiceInput('اقرأ النص');
      await router.handleVoiceInput('أعد');
      await router.handleVoiceInput('كرر');
      router.unregisterScreen(aiOwner);

      final familyOwner = Object();
      router.registerScreen(
        owner: familyOwner,
        screenId: VoiceScreenId.familyCircle,
        screenTitle: 'دائرة العون العائلي',
        handlers: <VoiceCommandIntent, VoiceCommandCallback>{
          VoiceCommandIntent.familyGeneralSos: () => events.add('family:sos'),
          VoiceCommandIntent.familySendLocation: () =>
              events.add('family:location'),
          VoiceCommandIntent.familyCall: () => events.add('family:call'),
        },
      );

      await router.handleVoiceInput('مساعدة عامة');
      await router.handleVoiceInput('استغاثة');
      await router.handleVoiceInput('أرسل موقعي');
      await router.handleVoiceInput('اتصل بالعائلة');

      expect(events, <String>[
        'ai:describe',
        'ai:readText',
        'ai:repeat',
        'ai:repeat',
        'family:sos',
        'family:sos',
        'family:location',
        'family:call',
      ]);
    });
  });

  group('Widget integration: global voice routing, themes & contextual guide UI', () {
    setUp(() async {
      await AppSettings.instance.setThemePreference(AppThemePreference.dark);
    });

    testWidgets(
      'ShiraaApp routes Settings, Theme switching, Back, and Contextual Voice Guide live',
      (WidgetTester tester) async {
        await tester.pumpWidget(const ShiraaApp(showSplash: false));
        await tester.pump();

        expect(VoiceCommandRouter.instance.activeScreenId, VoiceScreenId.home);

        // Global theme switching via voice command
        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('تباين عالي'),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(AppSettings.instance.isHighContrast, isTrue);

        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('وضع نهاري'),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(AppSettings.instance.isLightTheme, isTrue);

        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('وضع ليلي'),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(AppSettings.instance.isDarkTheme, isTrue);

        // Global navigation to Settings screen via voice command
        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('الإعدادات'),
        );
        await tester.pumpAndSettle();
        expect(
          VoiceCommandRouter.instance.activeScreenId,
          VoiceScreenId.settings,
        );
        expect(find.text('الإعدادات'), findsWidgets);
        // بطاقة دليل الأوامر الصوتية متاحة داخل الإعدادات
        await tester.scrollUntilVisible(
          find.text('دليل الأوامر الصوتية'),
          200,
          scrollable: find.byType(Scrollable).first,
        );
        expect(find.text('دليل الأوامر الصوتية'), findsOneWidget);

        // Back command returns to Home screen
        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('رجوع'),
        );
        await tester.pumpAndSettle();
        expect(VoiceCommandRouter.instance.activeScreenId, VoiceScreenId.home);

        // Open Contextual Voice Guide sheet from the bottom bar button
        expect(find.text('الدليل'), findsOneWidget);
        await tester.tap(find.text('الدليل'));
        await tester.pumpAndSettle();

        expect(find.text('دليل الأوامر الصوتية'), findsOneWidget);
        expect(find.text('الشاشة الحالية: الشاشة الرئيسية'), findsOneWidget);
        expect(find.text('استمع للدليل'), findsOneWidget);

        // Close sheet, navigate across Explore -> AI Assistant -> Home
        await tester.tap(find.byIcon(Icons.close_rounded));
        await tester.pumpAndSettle();

        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('استكشاف المحيط'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(
          VoiceCommandRouter.instance.activeScreenId,
          VoiceScreenId.explore,
        );
        // Verify Explore contextual mute/unmute & stop commands live
        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('كتم'),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byIcon(Icons.volume_off_rounded), findsOneWidget);

        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('شغل الصوت'),
        );
        await tester.pump(const Duration(milliseconds: 200));
        expect(find.byIcon(Icons.volume_up_rounded), findsOneWidget);

        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('أوقف'),
        );
        await tester.pump(const Duration(milliseconds: 200));

        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('المساعد الذكي'),
        );
        await tester.pumpAndSettle();
        expect(
          VoiceCommandRouter.instance.activeScreenId,
          VoiceScreenId.aiAssistant,
        );
        expect(find.text('الأوامر'), findsOneWidget);

        await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('الرئيسية'),
        );
        await tester.pumpAndSettle();
        expect(VoiceCommandRouter.instance.activeScreenId, VoiceScreenId.home);
      },
    );

    testWidgets(
      'VoiceGuideSheet dynamically inherits Light, Dark, and High Contrast themes',
      (WidgetTester tester) async {
        final router = VoiceCommandRouter(
          onStopTts: () async {},
          onSpeak: (_) async {},
          onHaptic: (_) async {},
          onRepeatLast: () async {},
          onThemeChange: (_) async {},
        );
        final owner = Object();
        router.registerScreen(
          owner: owner,
          screenId: VoiceScreenId.explore,
          screenTitle: 'استكشاف المحيط',
          handlers: const {},
          guideItems: const <VoiceGuideItem>[
            VoiceGuideItem(
              phrase: 'شغل الفلاش',
              description: 'تشغيل فلاش الكاميرا',
              intent: VoiceCommandIntent.exploreFlashOn,
            ),
          ],
        );

        for (final pref in AppThemePreference.values) {
          final activeTheme = AppTheme.forPreference(pref);
          await tester.pumpWidget(
            MaterialApp(
              theme: activeTheme,
              home: Scaffold(
                body: VoiceGuideSheet(router: router),
              ),
            ),
          );
          await tester.pump();

          expect(find.text('دليل الأوامر الصوتية'), findsOneWidget);
          expect(find.text('الشاشة الحالية: استكشاف المحيط'), findsOneWidget);
          expect(find.text('«شغل الفلاش»'), findsOneWidget);
        }
      },
    );
  });
}
