import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/constants/app_constants.dart';
import 'core/services/app_settings.dart';
import 'core/services/edge_vision_service.dart';
import 'core/services/family_help_service.dart';
import 'core/services/tts_haptic_service.dart';
import 'core/theme/app_theme.dart';
import 'features/home/presentation/home_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // ترتيب التهيئة مهم: الإعدادات أولاً لأن بقية الخدمات تقرأ منها.
  await AppSettings.instance.load();
  await TtsHapticService.instance.init();
  await FamilyHelpService.instance.load();
  await EdgeVisionService.instance.init();

  runApp(const ShiraaApp());
}

class ShiraaApp extends StatelessWidget {
  const ShiraaApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: AppConstants.appName,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      darkTheme: AppTheme.dark,
      themeMode: ThemeMode.dark,
      // واجهة عربية RTL بالكامل.
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar'), Locale('en')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: const HomeScreen(),
    );
  }
}
