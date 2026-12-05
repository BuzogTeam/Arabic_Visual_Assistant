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
import 'core/services/offline_voice_command_service.dart';
import 'core/services/tts_haptic_service.dart';
import 'features/cloud_ai/presentation/cloud_ask_screen.dart';
import 'features/family/data/family_remote_repository.dart';
import 'features/family/data/services/incoming_call_bridge.dart';
import 'features/family/presentation/family_circle_screen.dart';
import 'features/family/presentation/family_helper_dashboard_screen.dart';
import 'features/family/presentation/helper_live_video_screen.dart';
import 'features/family/presentation/incoming_help_request_sheet.dart';
import 'features/home/presentation/home_screen.dart';
import 'features/settings/presentation/settings_screen.dart';
import 'features/splash/presentation/splash_screen.dart';
import 'features/vision/presentation/live_vision_screen.dart';
import 'firebase_options.dart';
import 'services/voice_command_router.dart';
import 'theme/app_theme.dart';

class _PendingIncomingCall {
  const _PendingIncomingCall({
    required this.requestId,
    required this.channelName,
    required this.callerName,
    required this.action,
  });

  final String requestId;
  final String channelName;
  final String callerName;
  final String action;
}

String? _pendingHelpRequestId;
_PendingIncomingCall? _pendingIncomingCall;
final Set<String> _activeNotificationRequestIds = <String>{};

HelpRequestModel _buildDirectHelpRequest({
  required String channelName,
  String requestId = '',
}) {
  final now = DateTime.now();
  return HelpRequestModel(
    requestId: requestId,
    blindUserId: '',
    familyId: FamilyHelpService.instance.familyId ?? '',
    status: HelpRequestStatus.blindApproved,
    agoraChannelId: channelName,
    isFaceBlurEnabled: true,
    createdAt: now,
    expiresAt: now.add(const Duration(minutes: 5)),
  );
}

Future<void> _pushHelperLiveCallScreen({
  required NavigatorState nav,
  required HelpRequestModel request,
  required String callerName,
}) async {
  final channel = request.agoraChannelId.trim();
  IncomingCallBridge.instance.markCallScreenOpened(channel);
  // تبدأ الخدمة جلب التوكن من خادم Render ثم الاتصال المباشر مع التحويل التلقائي للوسيط السحابي.
  unawaited(FamilyHelpService.instance.joinAsHelperLiveCall(request));
  try {
    await nav.push(
      MaterialPageRoute<void>(
        builder: (_) => HelperLiveVideoScreen(
          request: request,
          blindUserName: callerName,
        ),
      ),
    );
  } finally {
    IncomingCallBridge.instance.releaseCallNavigation(channel);
  }
}

/// توجيه آمن ومباشر إلى شاشة مكالمة Agora عند التقاط `channelName` أو `requestId`
/// (سواء والتطبيق مفتوح أو من الإغلاق التام Cold Start)، مع حارس لمنع التكرار.
Future<void> _openDirectCallForChannel({
  required String channelName,
  String requestId = '',
  String callerName = 'أحد أفراد العائلة',
}) async {
  final cleanChannel = channelName.trim();
  final cleanRequestId = requestId.trim();
  final cleanCaller =
      callerName.trim().isNotEmpty ? callerName.trim() : 'أحد أفراد العائلة';

  if (cleanChannel.isEmpty && cleanRequestId.isEmpty) return;

  final nav = ShiraaApp.navigatorKey.currentState;
  if (nav == null) {
    _pendingIncomingCall = _PendingIncomingCall(
      requestId: cleanRequestId,
      channelName: cleanChannel,
      callerName: cleanCaller,
      action: 'accept',
    );
    debugPrint(
      '[ColdStart] Buffered incoming call until navigator is ready '
      '(requestId=$cleanRequestId, channelName=$cleanChannel)',
    );
    return;
  }

  if (!IncomingCallBridge.instance.tryBeginCallNavigation(cleanChannel)) {
    return;
  }

  var screenOpened = false;
  try {
    // إيقاف أي استماع صوتي وتحرير الميكروفون قبل بدء أو قبول مكالمة Agora.
    await OfflineVoiceCommandService.instance.stopAndReleaseMicrophone();
    try {
      await FamilyHelpService.instance
          .ensureLoaded()
          .timeout(const Duration(seconds: 8));
    } catch (_) {}

    if (cleanRequestId.isNotEmpty) {
      final accepted = await FamilyHelpService.instance
          .acceptHelpRequest(cleanRequestId);
      if (accepted != null) {
        final effectiveChannel = accepted.agoraChannelId.trim().isNotEmpty
            ? accepted.agoraChannelId.trim()
            : cleanChannel;
        if (effectiveChannel.isNotEmpty) {
          if (cleanChannel.isEmpty &&
              IncomingCallBridge.instance.activeCallChannel ==
                  effectiveChannel) {
            return;
          }
          final effectiveRequest = accepted.agoraChannelId.trim().isNotEmpty
              ? accepted
              : HelpRequestModel(
                  requestId: accepted.requestId,
                  blindUserId: accepted.blindUserId,
                  familyId: accepted.familyId,
                  targetMemberId: accepted.targetMemberId,
                  status: accepted.status,
                  acceptedByUserId: accepted.acceptedByUserId,
                  acceptedByName: accepted.acceptedByName,
                  agoraChannelId: effectiveChannel,
                  isFaceBlurEnabled: accepted.isFaceBlurEnabled,
                  createdAt: accepted.createdAt,
                  expiresAt: accepted.expiresAt,
                );
          screenOpened = true;
          await _pushHelperLiveCallScreen(
            nav: nav,
            request: effectiveRequest,
            callerName: cleanCaller,
          );
          return;
        }
      }

      // الطلب قد يكون قُبل من نفس المساعد مسبقاً أو أُغلق/انتهى.
      HelpRequestModel? current;
      try {
        current = await FamilyRemoteRepository.instance
            .streamHelpRequest(cleanRequestId)
            .first
            .timeout(const Duration(seconds: 8));
      } catch (e) {
        debugPrint('Failed to fetch help request $cleanRequestId: $e');
      }

      if (current != null) {
        final isClosed = current.status == HelpRequestStatus.cancelled ||
            current.status == HelpRequestStatus.timeout ||
            current.status == HelpRequestStatus.ended;
        if (isClosed) {
          await TtsHapticService.instance.feedback(
            'لم يعد طلب المساعدة نشطاً.',
            kind: HapticKind.warning,
          );
          return;
        }

        final takenByOther = current.acceptedByUserId != null &&
            current.acceptedByUserId != FamilyHelpService.instance.uid;
        if (takenByOther) {
          await TtsHapticService.instance.feedback(
            'تقدم ${current.acceptedByName ?? "فرد آخر"} للاستجابة لهذا الطلب.',
            kind: HapticKind.warning,
          );
          return;
        }

        final effectiveChannel = current.agoraChannelId.trim().isNotEmpty
            ? current.agoraChannelId.trim()
            : cleanChannel;
        if (effectiveChannel.isNotEmpty) {
          if (cleanChannel.isEmpty &&
              IncomingCallBridge.instance.activeCallChannel ==
                  effectiveChannel) {
            return;
          }
          final effectiveRequest = current.agoraChannelId.trim().isNotEmpty
              ? current
              : HelpRequestModel(
                  requestId: current.requestId,
                  blindUserId: current.blindUserId,
                  familyId: current.familyId,
                  targetMemberId: current.targetMemberId,
                  status: current.status,
                  acceptedByUserId: current.acceptedByUserId,
                  acceptedByName: current.acceptedByName,
                  agoraChannelId: effectiveChannel,
                  isFaceBlurEnabled: current.isFaceBlurEnabled,
                  createdAt: current.createdAt,
                  expiresAt: current.expiresAt,
                );
          screenOpened = true;
          await _pushHelperLiveCallScreen(
            nav: nav,
            request: effectiveRequest,
            callerName: cleanCaller,
          );
          return;
        }

        if (ShiraaApp.navigatorKey.currentContext != null) {
          IncomingCallBridge.instance.cancelPendingNavigation();
          await IncomingHelpRequestSheet.show(
            ShiraaApp.navigatorKey.currentContext!,
            request: current,
            blindUserName: cleanCaller,
          );
          return;
        }
      }

      // إذا تعذر قراءة Firestore لكن channelName متوفر في الحمولة، نفتح المكالمة مباشرةً.
      if (cleanChannel.isNotEmpty) {
        screenOpened = true;
        await _pushHelperLiveCallScreen(
          nav: nav,
          request: _buildDirectHelpRequest(
            channelName: cleanChannel,
            requestId: cleanRequestId,
          ),
          callerName: cleanCaller,
        );
        return;
      }

      await TtsHapticService.instance.feedback(
        'لم يعد طلب المساعدة نشطاً أو تقدم فرد آخر للاستجابة.',
        kind: HapticKind.warning,
      );
      return;
    }

    // حالة التقاط channelName مباشرةً بدون requestId (مثل إشعار incoming_call مباشر).
    if (cleanChannel.isNotEmpty) {
      screenOpened = true;
      await _pushHelperLiveCallScreen(
        nav: nav,
        request: _buildDirectHelpRequest(channelName: cleanChannel),
        callerName: cleanCaller,
      );
    }
  } catch (e) {
    debugPrint('Failed to open direct call for channel=$cleanChannel: $e');
    if (cleanRequestId.isNotEmpty && !screenOpened) {
      IncomingCallBridge.instance.cancelPendingNavigation();
      await _openHelpRequestFromNotification(cleanRequestId);
    }
  } finally {
    if (!screenOpened) {
      IncomingCallBridge.instance.cancelPendingNavigation();
    }
  }
}

Future<void> _handleNativeIncomingCallEvent(IncomingCallEvent event) async {
  if (event.requestId.isEmpty && event.channelId.isEmpty) return;
  unawaited(IncomingCallBridge.instance.dismissIncomingCall(event.requestId));

  final action = event.action.trim();
  if (action == 'decline' ||
      action == 'actionCallDecline' ||
      action == 'timeout' ||
      action == 'actionCallTimeout') {
    debugPrint(
      'Incoming call $action for requestId=${event.requestId} channel=${event.channelId}',
    );
    return;
  }

  if (action == 'end' || action == 'actionCallEnded') {
    debugPrint(
      'Incoming call ended for requestId=${event.requestId} channel=${event.channelId}',
    );
    IncomingCallBridge.instance.releaseCallNavigation(event.channelId);
    FamilyHelpService.instance.endLiveCallInBackground(
      requestId: event.requestId,
    );
    return;
  }

  final nav = ShiraaApp.navigatorKey.currentState;
  if (nav == null) {
    _pendingIncomingCall = _PendingIncomingCall(
      requestId: event.requestId,
      channelName: event.channelId,
      callerName: event.callerName,
      action: action,
    );
    return;
  }

  if (action == 'accept' ||
      action == 'actionCallAccept' ||
      event.channelId.isNotEmpty) {
    await _openDirectCallForChannel(
      channelName: event.channelId,
      requestId: event.requestId,
      callerName: event.callerName,
    );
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

String _extractChannelName(Map<String, dynamic>? data) {
  if (data == null) return '';
  final direct = data['channelName']?.toString().trim() ?? '';
  if (direct.isNotEmpty) return direct;
  final legacy = data['agoraChannelId']?.toString().trim() ?? '';
  if (legacy.isNotEmpty) return legacy;
  return data['channelId']?.toString().trim() ?? '';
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
        final type = data?['type']?.toString().trim();
        final requestId = data?['requestId']?.toString().trim() ?? '';
        final channelName = _extractChannelName(data);
        final callerName =
            data?['callerName']?.toString().trim() ?? 'أحد أفراد العائلة';
        if (type == 'call_cancelled' ||
            type == 'help_cancelled' ||
            type == 'help_accepted') {
          unawaited(IncomingCallBridge.instance.dismissIncomingCall(requestId));
          event.preventDefault();
          return;
        }
        if (type == 'help_request' || type == 'incoming_call') {
          debugPrint(
            '[OneSignal][Foreground] type=$type requestId=$requestId '
            'channelName=$channelName',
          );
          event.preventDefault();
          if (channelName.isNotEmpty &&
              IncomingCallBridge.instance.activeCallChannel == channelName) {
            return;
          }
          if (requestId.isNotEmpty) {
            unawaited(_openHelpRequestFromNotification(requestId));
          } else if (channelName.isNotEmpty) {
            unawaited(
              _openDirectCallForChannel(
                channelName: channelName,
                callerName: callerName,
              ),
            );
          }
        } else {
          event.notification.display();
        }
      });
      OneSignal.Notifications.addClickListener((event) {
        final data = event.notification.additionalData;
        final type = data?['type']?.toString().trim();
        final requestId = data?['requestId']?.toString().trim() ?? '';
        final channelName = _extractChannelName(data);
        final callerName =
            data?['callerName']?.toString().trim() ?? 'أحد أفراد العائلة';
        if (type == 'help_request' ||
            type == 'incoming_call' ||
            channelName.isNotEmpty) {
          debugPrint(
            '[OneSignal][Click] type=$type requestId=$requestId '
            'channelName=$channelName',
          );
          unawaited(IncomingCallBridge.instance.dismissIncomingCall(requestId));
          unawaited(
            _openDirectCallForChannel(
              channelName: channelName,
              requestId: requestId,
              callerName: callerName,
            ),
          );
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

  // الاشتراك في أحداث شاشة المكالمة الواردة الأصلية قبل تهيئة الجسر لضمان عدم ضياع أي حدث.
  IncomingCallBridge.instance.events.listen((event) {
    unawaited(_handleNativeIncomingCallEvent(event));
  });
  IncomingCallBridge.instance.init();

  runApp(const ShiraaApp());

  // بعد استقرار الإطار الأول: فحص المكالمات النشطة/المعلقة عند الإغلاق التام (Cold Start).
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    final pendingCall = await IncomingCallBridge.instance.consumePendingAction();
    if (pendingCall != null) {
      _pendingIncomingCall = null;
      _pendingHelpRequestId = null;
      await _handleNativeIncomingCallEvent(pendingCall);
      return;
    }
    if (_pendingIncomingCall != null) {
      final pending = _pendingIncomingCall!;
      _pendingIncomingCall = null;
      _pendingHelpRequestId = null;
      await _handleNativeIncomingCallEvent(
        IncomingCallEvent(
          action: pending.action,
          requestId: pending.requestId,
          callerName: pending.callerName,
          channelId: pending.channelName,
        ),
      );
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
    _configureGlobalVoiceNavigation();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkDeepLink(
          WidgetsBinding.instance.platformDispatcher.defaultRouteName);
    });
  }

  void _configureGlobalVoiceNavigation() {
    VoiceCommandRouter.instance.configureNavigation(
      onNavigate: (request) async {
        final nav = ShiraaApp.navigatorKey.currentState;
        if (nav == null) return false;

        final Widget? screen;
        switch (request.destination) {
          case VoiceScreenId.explore:
            screen = LiveVisionScreen(autoStartScan: request.autoAction);
            break;
          case VoiceScreenId.aiAssistant:
            final initialAction = switch (request.cloudInitialMode) {
              'describeScene' => CloudInitialAction.describeScene,
              'readText' => CloudInitialAction.readText,
              _ => CloudInitialAction.none,
            };
            screen = CloudAskScreen(initialAction: initialAction);
            break;
          case VoiceScreenId.familyCircle:
            screen = FamilyCircleScreen(autoSendHelp: request.autoAction);
            break;
          case VoiceScreenId.settings:
            screen = const SettingsScreen();
            break;
          case VoiceScreenId.home:
            if (nav.canPop()) {
              nav.popUntil((route) => route.isFirst);
              return true;
            }
            return false;
          case VoiceScreenId.other:
            screen = null;
            break;
        }

        if (screen == null) return false;
        final route = MaterialPageRoute<void>(builder: (_) => screen!);
        if (nav.canPop()) {
          unawaited(nav.pushReplacement(route));
        } else {
          unawaited(
            nav.push(route).then((_) {
              if (mounted &&
                  ShiraaApp.navigatorKey.currentContext != null &&
                  VoiceCommandRouter.instance.activeScreenId ==
                      VoiceScreenId.home) {
                TtsHapticService.instance.speak('الشاشة الرئيسية في بصيرة');
              }
            }),
          );
        }
        return true;
      },
      onBack: ({required bool toHome}) async {
        final nav = ShiraaApp.navigatorKey.currentState;
        if (nav == null || !nav.canPop()) return false;
        if (toHome) {
          nav.popUntil((route) => route.isFirst);
          return true;
        }
        return await nav.maybePop();
      },
    );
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
