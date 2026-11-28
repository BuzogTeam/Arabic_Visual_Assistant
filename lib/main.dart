import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';

import 'config/api_keys.dart';
import 'core/constants/app_constants.dart';
import 'core/services/app_settings.dart';
import 'core/services/edge_vision_service.dart';
import 'core/services/family_help_service.dart';
import 'core/services/tts_haptic_service.dart';
import 'core/theme/app_theme.dart';
import 'features/family/data/family_remote_repository.dart';
import 'features/family/presentation/family_helper_dashboard_screen.dart';
import 'features/family/presentation/incoming_help_request_sheet.dart';
import 'features/home/presentation/home_screen.dart';
import 'firebase_options.dart';

String? _pendingHelpRequestId;

Future<void> _openHelpRequestFromNotification(String? requestId) async {
  final nav = ShiraaApp.navigatorKey.currentState;
  final ctx = ShiraaApp.navigatorKey.currentContext;
  if (nav == null || ctx == null) {
    _pendingHelpRequestId = requestId ?? '';
    return;
  }

  if (requestId != null && requestId.isNotEmpty) {
    try {
      final request = await FamilyRemoteRepository.instance
          .streamHelpRequest(requestId)
          .first;
      if (request != null && ShiraaApp.navigatorKey.currentContext != null) {
        await IncomingHelpRequestSheet.show(
          ShiraaApp.navigatorKey.currentContext!,
          request: request,
        );
        return;
      }
    } catch (e) {
      debugPrint('Failed to load help request from notification: $e');
    }
  }

  await nav.push(
    MaterialPageRoute<void>(
      builder: (_) => const FamilyHelperDashboardScreen(),
    ),
  );
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await SystemChrome.setPreferredOrientations(const [
    DeviceOrientation.portraitUp,
    DeviceOrientation.portraitDown,
  ]);

  // ---------------------------------------------------------------------------
  // Firebase Core
  // ---------------------------------------------------------------------------
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  // ---------------------------------------------------------------------------
  // تسجيل دخول مجهول (Anonymous Auth)
  // ---------------------------------------------------------------------------
  String? uid;
  try {
    final cred = await FirebaseAuth.instance.signInAnonymously();
    uid = cred.user?.uid;
    debugPrint('Firebase Auth: uid=$uid');
  } catch (e) {
    debugPrint('Firebase anonymous auth failed: $e');
  }

  // ---------------------------------------------------------------------------
  // OneSignal — يُتخطى بأمان إذا كان oneSignalAppId فارغاً
  // ---------------------------------------------------------------------------
  try {
    if (ApiKeys.oneSignalAppId.isNotEmpty) {
      OneSignal.initialize(ApiKeys.oneSignalAppId);
      if (uid != null) {
        await OneSignal.login(uid);
      }
      OneSignal.Notifications.addClickListener((event) {
        final data = event.notification.additionalData;
        if (data != null && data['type'] == 'help_request') {
          final requestId = data['requestId']?.toString();
          debugPrint('OneSignal click: requestId=$requestId');
          _openHelpRequestFromNotification(requestId);
        }
      });
    }
  } catch (e) {
    debugPrint('OneSignal init skipped: $e');
  }

  // ---------------------------------------------------------------------------
  // تهيئة الخدمات (ترتيب التهيئة مهم: الإعدادات أولاً)
  // ---------------------------------------------------------------------------
  await AppSettings.instance.load();
  await TtsHapticService.instance.init();
  await FamilyHelpService.instance.load(uid: uid);
  await EdgeVisionService.instance.init();

  runApp(const ShiraaApp());

  if (_pendingHelpRequestId != null) {
    final pendingId = _pendingHelpRequestId;
    _pendingHelpRequestId = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _openHelpRequestFromNotification(pendingId);
    });
  }
}

class ShiraaApp extends StatelessWidget {
  const ShiraaApp({super.key});

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: navigatorKey,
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
