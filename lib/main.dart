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
import 'features/family/data/family_remote_repository.dart';
import 'features/family/presentation/family_helper_dashboard_screen.dart';
import 'features/family/presentation/incoming_help_request_sheet.dart';
import 'features/home/presentation/home_screen.dart';
import 'features/splash/presentation/splash_screen.dart';
import 'firebase_options.dart';
import 'theme/app_theme.dart';

String? _pendingHelpRequestId;
final Set<String> _activeNotificationRequestIds = <String>{};

Future<void> _openHelpRequestFromNotification(String? requestId) async {
  final nav = ShiraaApp.navigatorKey.currentState;
  final ctx = ShiraaApp.navigatorKey.currentContext;
  if (nav == null || ctx == null) {
    _pendingHelpRequestId = requestId ?? '';
    return;
  }

  // انتظار اكتمال FamilyHelpService.load() وتوفر _uid قبل فتح نافذة الاستلام (Cold Start)
  try {
    await FamilyHelpService.instance
        .ensureLoaded()
        .timeout(const Duration(seconds: 8));
  } catch (_) {}

  if (requestId != null && requestId.isNotEmpty) {
    if (_activeNotificationRequestIds.contains(requestId)) return;
    _activeNotificationRequestIds.add(requestId);
    try {
      final request = await FamilyRemoteRepository.instance
          .streamHelpRequest(requestId)
          .first
          .timeout(const Duration(seconds: 8));
      if (request != null &&
          request.blindUserId != FamilyHelpService.instance.uid &&
          ShiraaApp.navigatorKey.currentContext != null) {
        await IncomingHelpRequestSheet.show(
          ShiraaApp.navigatorKey.currentContext!,
          request: request,
        );
        return;
      }
    } catch (e) {
      debugPrint('Failed to load help request from notification: $e');
    } finally {
      _activeNotificationRequestIds.remove(requestId);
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
  // Firebase Core + تسجيل دخول مجهول (بأمان تام دون إيقاف التطبيق عند غياب الشبكة)
  // ---------------------------------------------------------------------------
  String? uid;
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    final cred = await FirebaseAuth.instance.signInAnonymously();
    uid = cred.user?.uid;
    debugPrint('Firebase Auth: uid=$uid');
  } catch (e) {
    debugPrint('Firebase init / anonymous auth skipped: $e');
  }

  // ---------------------------------------------------------------------------
  // OneSignal — تهيئة وطلب صلاحية الإشعارات بأمان
  // ---------------------------------------------------------------------------
  try {
    if (ApiKeys.oneSignalAppId.isNotEmpty) {
      OneSignal.initialize(ApiKeys.oneSignalAppId);
      OneSignal.Notifications.requestPermission(true);
      if (uid != null) {
        await OneSignal.login(uid);
      }
      OneSignal.Notifications.addForegroundWillDisplayListener((event) {
        final data = event.notification.additionalData;
        if (data != null && data['type'] == 'help_request') {
          final requestId = data['requestId']?.toString();
          debugPrint('OneSignal foreground: requestId=$requestId');
          event.notification.display();
          _openHelpRequestFromNotification(requestId);
        } else {
          event.notification.display();
        }
      });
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
  SystemChrome.setSystemUIOverlayStyle(
    AppTheme.systemUiOverlayStyle(AppSettings.instance.themePreference),
  );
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

class ShiraaApp extends StatefulWidget {
  const ShiraaApp({super.key, this.showSplash = true});

  final bool showSplash;

  static final GlobalKey<NavigatorState> navigatorKey =
      GlobalKey<NavigatorState>();

  @override
  State<ShiraaApp> createState() => _ShiraaAppState();
}

class _ShiraaAppState extends State<ShiraaApp> with WidgetsBindingObserver {
  final AppSettings _settings = AppSettings.instance;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings.addListener(_syncSystemBars);
    _syncSystemBars();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkDeepLink(
          WidgetsBinding.instance.platformDispatcher.defaultRouteName);
    });
  }

  void _syncSystemBars() {
    SystemChrome.setSystemUIOverlayStyle(
      AppTheme.systemUiOverlayStyle(_settings.themePreference),
    );
  }

  @override
  void dispose() {
    _settings.removeListener(_syncSystemBars);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Future<bool> didPushRouteInformation(RouteInformation routeInformation) async {
    final handled = await _checkDeepLink(routeInformation.uri.toString());
    return handled;
  }

  Future<bool> _checkDeepLink(String rawUri) async {
    if (rawUri.isEmpty || rawUri == '/') return false;
    try {
      final uri = Uri.parse(rawUri);
      final code = uri.queryParameters['code'];
      if ((uri.scheme == 'basira' || uri.path.contains('join')) &&
          code != null &&
          code.trim().isNotEmpty) {
        final ok = await FamilyHelpService.instance.joinWithCode(code);
        await TtsHapticService.instance.feedback(
          ok
              ? 'تم انضمامك إلى دائرة العائلة بنجاح.'
              : 'تعذر الانضمام برمز الدعوة.',
          kind: ok ? HapticKind.success : HapticKind.warning,
        );
        ShiraaApp.navigatorKey.currentState?.push(
          MaterialPageRoute<void>(
            builder: (_) => const FamilyHelperDashboardScreen(),
          ),
        );
        return true;
      }
    } catch (e) {
      debugPrint('Deep link check failed: $e');
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _settings,
      builder: (context, _) {
        final pref = _settings.themePreference;
        final activeTheme = AppTheme.forPreference(pref);
        final overlayStyle = AppTheme.systemUiOverlayStyle(pref);

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: overlayStyle,
          child: MaterialApp(
            navigatorKey: ShiraaApp.navigatorKey,
            title: AppConstants.appName,
            debugShowCheckedModeBanner: false,
            theme: activeTheme,
            darkTheme: activeTheme,
            themeMode: pref == AppThemePreference.light
                ? ThemeMode.light
                : ThemeMode.dark,
            // واجهة عربية RTL بالكامل.
            locale: const Locale('ar'),
            supportedLocales: const [Locale('ar'), Locale('en')],
            localizationsDelegates: const [
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            home: widget.showSplash ? const SplashScreen() : const HomeScreen(),
          ),
        );
      },
    );
  }
}
