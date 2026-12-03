import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:onesignal_flutter/onesignal_flutter.dart';

import 'config/api_keys.dart';
import 'core/app_contracts.dart';
import 'core/constants/app_constants.dart';
import 'core/services/app_settings.dart';
import 'core/services/edge_vision_service.dart';
import 'core/services/family_help_service.dart';
import 'core/services/tts_haptic_service.dart';
import 'features/family/data/family_remote_repository.dart';
import 'features/family/data/services/incoming_call_bridge.dart';
import 'features/family/presentation/family_helper_dashboard_screen.dart';
import 'features/family/presentation/helper_live_video_screen.dart';
import 'features/family/presentation/incoming_help_request_sheet.dart';
import 'features/home/presentation/home_screen.dart';
import 'features/splash/presentation/splash_screen.dart';
import 'firebase_options.dart';
import 'theme/app_theme.dart';

String? _pendingHelpRequestId;
final Set<String> _activeNotificationRequestIds = <String>{};

Future<void> _handleNativeIncomingCallEvent(IncomingCallEvent event) async {
  if (event.requestId.isEmpty) return;
  unawaited(IncomingCallBridge.instance.dismissIncomingCall(event.requestId));

  if (event.action == 'decline' || event.action == 'timeout') {
    debugPrint(
      'Incoming call ${event.action} for requestId=${event.requestId}',
    );
    return;
  }

  final nav = ShiraaApp.navigatorKey.currentState;
  if (nav == null) {
    _pendingHelpRequestId = event.requestId;
    return;
  }

  try {
    await FamilyHelpService.instance
        .ensureLoaded()
        .timeout(const Duration(seconds: 8));
  } catch (_) {}

  if (event.action == 'accept') {
    if (_activeNotificationRequestIds.contains(event.requestId)) return;
    _activeNotificationRequestIds.add(event.requestId);
    try {
      final accepted = await FamilyHelpService.instance
          .acceptHelpRequest(event.requestId);
      if (accepted != null) {
        await FamilyHelpService.instance.joinAsHelperLiveCall(accepted);
        await nav.push(
          MaterialPageRoute<void>(
            builder: (_) => HelperLiveVideoScreen(
              request: accepted,
              blindUserName: event.callerName,
            ),
          ),
        );
        return;
      }

      // الطلب قد يكون قُبل من نفس المساعد مسبقاً أو أُغلق/انتهى.
      final current = await FamilyRemoteRepository.instance
          .streamHelpRequest(event.requestId)
          .first
          .timeout(const Duration(seconds: 8));
      if (current != null &&
          current.acceptedByUserId == FamilyHelpService.instance.uid &&
          (current.status == HelpRequestStatus.accepted ||
              current.status == HelpRequestStatus.blindApproved ||
              current.status == HelpRequestStatus.connected)) {
        await FamilyHelpService.instance.joinAsHelperLiveCall(current);
        await nav.push(
          MaterialPageRoute<void>(
            builder: (_) => HelperLiveVideoScreen(
              request: current,
              blindUserName: event.callerName,
            ),
          ),
        );
        return;
      }

      if (current != null && ShiraaApp.navigatorKey.currentContext != null) {
        await IncomingHelpRequestSheet.show(
          ShiraaApp.navigatorKey.currentContext!,
          request: current,
          blindUserName: event.callerName,
        );
        return;
      }

      await TtsHapticService.instance.feedback(
        'لم يعد طلب المساعدة نشطاً أو تقدم فرد آخر للاستجابة.',
        kind: HapticKind.warning,
      );
    } catch (e) {
      debugPrint('Failed to accept incoming call from lock screen: $e');
      await _openHelpRequestFromNotification(event.requestId);
    } finally {
      _activeNotificationRequestIds.remove(event.requestId);
    }
    return;
  }

  await _openHelpRequestFromNotification(event.requestId);
}

Future<void> _syncOneSignalSubscriptionToFirestore(String? uid) async {
  if (kIsWeb || uid == null || uid.trim().isEmpty) return;
  try {
    final sub = OneSignal.User.pushSubscription;
    await FamilyRemoteRepository.instance.savePushSubscription(
      uid: uid,
      subscriptionId: sub.id,
      pushToken: sub.token,
      optedIn: sub.optedIn,
    );
  } catch (e) {
    debugPrint('OneSignal pushSubscription Firestore sync skipped: $e');
  }
}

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
  // OneSignal — تهيئة، مزامنة Subscription/Player ID في Firestore، واستقبال النداءات
  // ---------------------------------------------------------------------------
  try {
    if (!kIsWeb && ApiKeys.oneSignalAppId.isNotEmpty) {
      OneSignal.initialize(ApiKeys.oneSignalAppId);
      OneSignal.Notifications.requestPermission(true);
      if (uid != null) {
        await OneSignal.login(uid);
        await _syncOneSignalSubscriptionToFirestore(uid);
      }
      OneSignal.User.pushSubscription.addObserver((state) {
        final currentUid = FamilyHelpService.instance.uid ?? uid;
        if (currentUid != null && currentUid.isNotEmpty) {
          unawaited(
            FamilyRemoteRepository.instance.savePushSubscription(
              uid: currentUid,
              subscriptionId: state.current.id,
              pushToken: state.current.token,
              optedIn: state.current.optedIn,
            ),
          );
        }
      });
      OneSignal.Notifications.addForegroundWillDisplayListener((event) {
        final data = event.notification.additionalData;
        final type = data?['type']?.toString();
        final requestId = data?['requestId']?.toString();
        if (type == 'call_cancelled' ||
            type == 'help_cancelled' ||
            type == 'help_accepted') {
          unawaited(IncomingCallBridge.instance.dismissIncomingCall(requestId));
          event.preventDefault();
          return;
        }
        if (type == 'help_request' || type == 'incoming_call') {
          debugPrint('OneSignal foreground: requestId=$requestId');
          event.preventDefault();
          _openHelpRequestFromNotification(requestId);
        } else {
          event.notification.display();
        }
      });
      OneSignal.Notifications.addClickListener((event) {
        final data = event.notification.additionalData;
        final type = data?['type']?.toString();
        if (type == 'help_request' || type == 'incoming_call') {
          final requestId = data?['requestId']?.toString();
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
  IncomingCallBridge.instance.init();

  runApp(const ShiraaApp());

  // الاستماع لأحداث شاشة المكالمة الواردة الأصلية (قبول/اعتذار) وفحص أي نداء معلق عند التشغيل البارد.
  IncomingCallBridge.instance.events.listen((event) {
    unawaited(_handleNativeIncomingCallEvent(event));
  });
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    final pendingCall = await IncomingCallBridge.instance.consumePendingAction();
    if (pendingCall != null) {
      await _handleNativeIncomingCallEvent(pendingCall);
      return;
    }
    if (_pendingHelpRequestId != null) {
      final pendingId = _pendingHelpRequestId;
      _pendingHelpRequestId = null;
      await _openHelpRequestFromNotification(pendingId);
    }
  });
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
