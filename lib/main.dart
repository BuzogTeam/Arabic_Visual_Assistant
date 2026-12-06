import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/app_contracts.dart';
import 'core/constants/app_constants.dart';
import 'core/services/app_settings.dart';
import 'core/services/edge_vision_service.dart';
import 'core/services/family_help_service.dart';
import 'core/services/offline_voice_command_service.dart';
import 'core/services/tts_haptic_service.dart';
import 'features/cloud_ai/presentation/cloud_ask_screen.dart';
import 'features/family/data/family_formatters.dart';
import 'features/family/data/family_remote_repository.dart';
import 'features/family/data/services/fcm_call_notification_service.dart';
import 'features/family/data/services/incoming_call_bridge.dart';
import 'features/family/presentation/blind_active_call_screen.dart';
import 'features/family/presentation/family_circle_screen.dart';
import 'features/family/presentation/family_helper_dashboard_screen.dart';
import 'features/family/presentation/helper_live_video_screen.dart';
import 'features/family/presentation/incoming_help_request_sheet.dart';
import 'features/home/presentation/home_screen.dart';
import 'features/settings/presentation/settings_screen.dart';
import 'features/splash/presentation/splash_screen.dart';
import 'features/vision/presentation/live_vision_screen.dart';
import 'firebase_options.dart';
import 'services/local_audio_alert_service.dart';
import 'services/stt_service.dart';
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
Future<void>? _cloudBootstrapInFlight;
StreamSubscription<User?>? _globalAuthStateSub;

void _ensureGlobalAuthStateListenerAttached() {
  if (_globalAuthStateSub != null) return;
  try {
    if (Firebase.apps.isEmpty) return;
    _globalAuthStateSub = FirebaseAuth.instance.authStateChanges().listen(
      (User? user) {
        FamilyHelpService.instance.handleAuthUserChanged(user?.uid);
      },
      onError: (Object e) {
        debugPrint('Global auth state listener error: $e');
      },
    );
  } catch (e) {
    debugPrint('Global auth state listener skipped: $e');
  }
}

/// تهيئة الخدمات السحابية بالكامل في الخلفية دون حجب `runApp` أو شاشة البداية أو الوضع غير المتصل.
///
/// تعمل بأمان كامل في وضع الطيران / انقطاع الإنترنت مع مهل قصيرة وحماية شاملة بـ `try-catch`،
/// وتُفعّل التخزين المحلي المؤقت لـ Firestore (`persistenceEnabled: true`) للتعافي التلقائي فور عودة الشبكة.
Future<void> initializeCloudServicesInBackground({
  Future<void> Function()? firebaseInitializer,
  Future<void> Function()? firestorePersistenceConfigurer,
  Future<void> Function()? backgroundMessageRegistrar,
  Future<String?> Function()? authUidResolver,
  Future<void> Function(String? uid)? fcmInitializer,
  Future<void> Function(String? uid)? familyCloudSyncer,
  Future<void> Function()? pushServerWarmer,
}) {
  final inFlight = _cloudBootstrapInFlight;
  if (inFlight != null &&
      firebaseInitializer == null &&
      authUidResolver == null &&
      fcmInitializer == null &&
      familyCloudSyncer == null) {
    return inFlight;
  }

  final future = _runCloudBootstrap(
    firebaseInitializer: firebaseInitializer,
    firestorePersistenceConfigurer: firestorePersistenceConfigurer,
    backgroundMessageRegistrar: backgroundMessageRegistrar,
    authUidResolver: authUidResolver,
    fcmInitializer: fcmInitializer,
    familyCloudSyncer: familyCloudSyncer,
    pushServerWarmer: pushServerWarmer,
  );

  if (firebaseInitializer == null &&
      authUidResolver == null &&
      fcmInitializer == null &&
      familyCloudSyncer == null) {
    _cloudBootstrapInFlight = future.whenComplete(() {
      if (identical(_cloudBootstrapInFlight, future)) {
        _cloudBootstrapInFlight = null;
      }
    });
    return _cloudBootstrapInFlight!;
  }
  return future;
}

Future<void> _runCloudBootstrap({
  Future<void> Function()? firebaseInitializer,
  Future<void> Function()? firestorePersistenceConfigurer,
  Future<void> Function()? backgroundMessageRegistrar,
  Future<String?> Function()? authUidResolver,
  Future<void> Function(String? uid)? fcmInitializer,
  Future<void> Function(String? uid)? familyCloudSyncer,
  Future<void> Function()? pushServerWarmer,
}) async {
  String? uid;
  var firebaseReady = false;

  try {
    if (firebaseInitializer != null) {
      await firebaseInitializer().timeout(const Duration(seconds: 6));
      firebaseReady = true;
    } else {
      if (Firebase.apps.isEmpty) {
        await Firebase.initializeApp(
          options: DefaultFirebaseOptions.currentPlatform,
        ).timeout(const Duration(seconds: 6));
      }
      firebaseReady = Firebase.apps.isNotEmpty;
    }
  } catch (e) {
    debugPrint('[OfflineSafe] Firebase.initializeApp skipped: $e');
  }

  if (firebaseReady) {
    try {
      if (firestorePersistenceConfigurer != null) {
        await firestorePersistenceConfigurer();
      } else {
        FirebaseFirestore.instance.settings = const Settings(
          persistenceEnabled: true,
        );
      }
    } catch (e) {
      debugPrint('[OfflineSafe] Firestore persistence setup skipped: $e');
    }

    try {
      if (backgroundMessageRegistrar != null) {
        await backgroundMessageRegistrar();
      } else {
        FirebaseMessaging.onBackgroundMessage(
          firebaseMessagingBackgroundHandler,
        );
      }
    } catch (e) {
      debugPrint('[OfflineSafe] FCM background handler registration skipped: $e');
    }

    if (authUidResolver == null) {
      _ensureGlobalAuthStateListenerAttached();
    }

    try {
      if (authUidResolver != null) {
        uid = await authUidResolver().timeout(const Duration(seconds: 8));
      } else {
        // نستخدم المستخدم المخزّن محلياً أولاً (فوري بدون إنترنت) ثم نحاول التسجيل المجهول بمهلة قصيرة.
        final cachedUid = FirebaseAuth.instance.currentUser?.uid.trim();
        if (cachedUid != null && cachedUid.isNotEmpty) {
          uid = cachedUid;
        } else {
          final cred = await FirebaseAuth.instance
              .signInAnonymously()
              .timeout(const Duration(seconds: 8));
          uid = cred.user?.uid;
        }
      }
      debugPrint('Firebase Auth (background): uid=$uid');
    } catch (e) {
      debugPrint('[OfflineSafe] Anonymous auth skipped (likely offline): $e');
    }
  }

  try {
    if (fcmInitializer != null) {
      await fcmInitializer(uid).timeout(const Duration(seconds: 8));
    } else {
      await FcmCallNotificationService.instance
          .initialize(uid: uid)
          .timeout(const Duration(seconds: 8));
    }
  } catch (e) {
    debugPrint('[OfflineSafe] FcmCallNotificationService init skipped: $e');
  }

  try {
    if (familyCloudSyncer != null) {
      await familyCloudSyncer(uid).timeout(const Duration(seconds: 10));
    } else if (uid != null && uid.trim().isNotEmpty) {
      await FamilyHelpService.instance
          .syncWithCloud(uid: uid)
          .timeout(const Duration(seconds: 10));
      FamilyHelpService.instance.startGlobalIncomingCallListener();
    }
  } catch (e) {
    debugPrint('[OfflineSafe] FamilyHelpService cloud sync skipped: $e');
  }

  try {
    if (pushServerWarmer != null) {
      await pushServerWarmer().timeout(const Duration(seconds: 10));
    } else {
      unawaited(
        FamilyRemoteRepository.instance.warmUpPushServer(
          timeout: const Duration(seconds: 10),
        ),
      );
    }
  } catch (e) {
    debugPrint('[OfflineSafe] Push server warm-up skipped: $e');
  }
}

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
  unawaited(
    FamilyHelpService.instance.joinAsHelperLiveCall(
      request,
      callerName: callerName,
    ),
  );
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
    if (!FamilyHelpService.instance.hasActiveCall) {
      IncomingCallBridge.instance.releaseCallNavigation(channel);
    }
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
            current.status == HelpRequestStatus.ended ||
            current.status == HelpRequestStatus.declined;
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

Future<void> _handleForegroundFcmPayload(
  CallNotificationPayload payload,
) async {
  if (payload.state == CallNotificationState.incoming) {
    if (payload.channelName.isNotEmpty &&
        IncomingCallBridge.instance.activeCallChannel == payload.channelName) {
      return;
    }
    if (payload.requestId.isNotEmpty) {
      await _openHelpRequestFromNotification(payload.requestId);
    } else if (payload.channelName.isNotEmpty) {
      await _openDirectCallForChannel(
        channelName: payload.channelName,
        callerName: payload.callerName,
      );
    }
  }
}

Future<void> _handleFcmCallInteraction(
  CallNotificationInteraction interaction,
) async {
  final payload = interaction.payload;
  if (interaction.action == 'decline') {
    await FcmCallNotificationService.instance
        .dismissIncomingCallNotification(payload.requestId);
    return;
  }
  if (interaction.action == 'open_location' ||
      interaction.action == 'open_history' ||
      payload.state == CallNotificationState.locationShared) {
    final nav = ShiraaApp.navigatorKey.currentState;
    if (nav == null) {
      _pendingHelpRequestId = '';
      return;
    }
    await nav.push(
      MaterialPageRoute<void>(
        builder: (_) => const FamilyHelperDashboardScreen(),
      ),
    );
    return;
  }
  await _handleNativeIncomingCallEvent(
    IncomingCallEvent(
      action: interaction.action,
      requestId: payload.requestId,
      callerName: payload.callerName,
      channelId: payload.channelName,
    ),
  );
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
    if (FamilyHelpService.instance.isIncomingRequestSheetOpen(requestId)) {
      return;
    }
    if (_activeNotificationRequestIds.contains(requestId)) return;
    _activeNotificationRequestIds.add(requestId);
    try {
      final request = await FamilyRemoteRepository.instance
          .streamHelpRequest(requestId)
          .first
          .timeout(const Duration(seconds: 8));
      final sheetCtx = ShiraaApp.navigatorKey.currentState?.overlay?.context ??
          ShiraaApp.navigatorKey.currentContext;
      if (request != null &&
          request.blindUserId != FamilyHelpService.instance.uid &&
          sheetCtx != null) {
        final memberNames = <String, String>{
          for (final m in FamilyHelpService.instance.members)
            if (m.id.trim().isNotEmpty && m.name.trim().isNotEmpty)
              m.id.trim(): m.name.trim(),
        };
        final callerName = resolveCallPersonName(
          request,
          currentUid: FamilyHelpService.instance.uid,
          memberNames: memberNames,
        );
        await IncomingHelpRequestSheet.show(
          sheetCtx,
          request: request,
          blindUserName: callerName,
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

  unawaited(
    SystemChrome.setPreferredOrientations(const [
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]),
  );

  // ---------------------------------------------------------------------------
  // إقلاع محلي فوري (صفر شبكة) قبل runApp لضمان الفتح السريع ≤ 800ms حتى دون إنترنت
  // ---------------------------------------------------------------------------
  try {
    await AppSettings.instance
        .load()
        .timeout(const Duration(milliseconds: 500));
  } catch (e) {
    debugPrint('[OfflineSafe] AppSettings.load skipped: $e');
  }
  SystemChrome.setSystemUIOverlayStyle(
    AppTheme.systemUiOverlayStyle(AppSettings.instance.themePreference),
  );
  try {
    await FamilyHelpService.instance
        .loadLocalOnly()
        .timeout(const Duration(milliseconds: 500));
  } catch (e) {
    debugPrint('[OfflineSafe] FamilyHelpService.loadLocalOnly skipped: $e');
  }

  // تسجيل مستمعات الإشعارات وجسر المكالمات المحلية بدون أي انتظار شبكي.
  FcmCallNotificationService.instance.foregroundPayloads.listen((payload) {
    unawaited(_handleForegroundFcmPayload(payload));
  });
  FcmCallNotificationService.instance.interactions.listen((interaction) {
    unawaited(_handleFcmCallInteraction(interaction));
  });
  IncomingCallBridge.instance.events.listen((event) {
    unawaited(_handleNativeIncomingCallEvent(event));
  });
  IncomingCallBridge.instance.init();

  runApp(const ShiraaApp());

  // ---------------------------------------------------------------------------
  // التهيئة المحلية غير الحاجبة (TTS + Edge AI YOLO11n) والخدمات السحابية بالخلفية
  // ---------------------------------------------------------------------------
  unawaited(TtsHapticService.instance.init());
  unawaited(EdgeVisionService.instance.init());
  unawaited(initializeCloudServicesInBackground());

  // بعد استقرار الإطار الأول: فحص المكالمات النشطة/المعلقة عند الإغلاق التام (Cold Start).
  WidgetsBinding.instance.addPostFrameCallback((_) async {
    final pendingCall = await IncomingCallBridge.instance.consumePendingAction();
    if (pendingCall != null) {
      _pendingIncomingCall = null;
      _pendingHelpRequestId = null;
      await _handleNativeIncomingCallEvent(pendingCall);
      return;
    }
    final initialFcm = await FcmCallNotificationService.instance
        .consumeInitialFcmInteraction();
    if (initialFcm != null) {
      _pendingIncomingCall = null;
      _pendingHelpRequestId = null;
      await _handleFcmCallInteraction(initialFcm);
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

  /// مفتاح الزر العائم للعودة إلى المكالمة الجارية عند تصغيرها.
  static const Key floatingActiveCallButtonKey = ValueKey<String>(
    'floating_active_call_return_button',
  );

  /// يعيد المستخدم مباشرة إلى شاشة المكالمة الجارية (الكفيف أو فرد العائلة) دون قطع Agora.
  static Future<bool> returnToActiveCall() async {
    final family = FamilyHelpService.instance;
    final meta = family.activeCallMetadata;
    if (!family.hasActiveCall || meta == null) {
      return false;
    }
    if (family.callService.isCallScreenVisible) {
      return false;
    }
    final nav = navigatorKey.currentState;
    if (nav == null) return false;

    unawaited(TtsHapticService.instance.haptic(HapticKind.tap));
    final Widget screen = meta.isBlindUser
        ? BlindActiveCallScreen(request: meta.request)
        : HelperLiveVideoScreen(
            request: meta.request,
            blindUserName: meta.peerName,
          );
    unawaited(
      nav.push(
        MaterialPageRoute<void>(builder: (_) => screen),
      ),
    );
    return true;
  }

  /// حارس دورة حياة التطبيق الشامل: يوقف النطق (TTS) والميكروفون (STT) والتنبيهات
  /// غير الطارئة فوراً عند تصغير التطبيق للخلفية مع استثناء مكالمات الطوارئ النشطة ورنينها.
  static void handleAppLifecycleChange(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.resumed:
        unawaited(TtsHapticService.instance.setAppInBackground(false));
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.hidden:
      case AppLifecycleState.detached:
        // إيقاف جلسات الأوامر الصوتية والميكروفون غير المرتبطة بمكالمات Agora فوراً.
        unawaited(OfflineVoiceCommandService.instance.stopForBackground());
        unawaited(SttService.stopAllActiveListening());
        // استثناء حرج: عدم إسكات أو قطع أي مكالمة طوارئ نشطة أو نداء وارد يرن حالياً.
        if (!FamilyHelpService.instance.hasActiveEmergencyCallOrRing) {
          unawaited(TtsHapticService.instance.setAppInBackground(true));
          unawaited(LocalAudioAlertService.stopAllNonCallAlerts());
        }
        break;
      case AppLifecycleState.inactive:
        // لا نوقف الصوت العام على inactive لتفادي مقاطعة نوافذ أذونات نظام أندرويد.
        break;
    }
  }

  @override
  State<ShiraaApp> createState() => _ShiraaAppState();
}

class _ShiraaAppState extends State<ShiraaApp> with WidgetsBindingObserver {
  final AppSettings _settings = AppSettings.instance;
  StreamSubscription<IncomingHelpCallAlert>? _globalIncomingCallSub;
  StreamSubscription<User?>? _authStateSub;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _settings.addListener(_syncSystemBars);
    _syncSystemBars();
    _configureGlobalVoiceNavigation();
    _attachGlobalIncomingCallListener();
    _attachAuthStateListener();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkDeepLink(
          WidgetsBinding.instance.platformDispatcher.defaultRouteName);
      final pendingAlert =
          FamilyHelpService.instance.takePendingIncomingCallAlert();
      if (pendingAlert != null) {
        unawaited(_presentGlobalIncomingCall(pendingAlert));
      }
    });
  }

  void _attachAuthStateListener() {
    _authStateSub?.cancel();
    try {
      if (Firebase.apps.isEmpty) return;
      _authStateSub = FirebaseAuth.instance.authStateChanges().listen(
        (User? user) {
          FamilyHelpService.instance.handleAuthUserChanged(user?.uid);
        },
        onError: (Object e) {
          debugPrint('Auth state listener error: $e');
        },
      );
    } catch (e) {
      debugPrint('Auth state listener skipped: $e');
    }
  }

  void _attachGlobalIncomingCallListener() {
    _globalIncomingCallSub?.cancel();
    _globalIncomingCallSub =
        FamilyHelpService.instance.incomingHelpCalls.listen((alert) {
      unawaited(_presentGlobalIncomingCall(alert));
    });
    FamilyHelpService.instance.startGlobalIncomingCallListener();
  }

  Future<void> _presentGlobalIncomingCall(IncomingHelpCallAlert alert) async {
    if (!mounted) return;
    final ctx = ShiraaApp.navigatorKey.currentState?.overlay?.context ??
        ShiraaApp.navigatorKey.currentContext;
    if (ctx == null) {
      FamilyHelpService.instance.bufferPendingIncomingCallAlert(alert);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final retry = FamilyHelpService.instance.takePendingIncomingCallAlert();
        if (retry != null) {
          unawaited(_presentGlobalIncomingCall(retry));
        }
      });
      return;
    }

    final req = alert.request;
    final channel = req.agoraChannelId.trim();
    if (FamilyHelpService.instance.isIncomingSheetOpen ||
        IncomingCallBridge.instance.isNavigatingToCall ||
        (channel.isNotEmpty &&
            IncomingCallBridge.instance.activeCallChannel == channel)) {
      return;
    }

    unawaited(OfflineVoiceCommandService.instance.stopAndReleaseMicrophone());
    await IncomingHelpRequestSheet.show(
      ctx,
      request: req,
      blindUserName: alert.callerDisplayName,
    );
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
    VoiceCommandRouter.instance.configureCallActions(
      onEndActiveCall: FamilyHelpService.instance.endActiveCallByVoice,
    );
  }

  void _syncSystemBars() {
    SystemChrome.setSystemUIOverlayStyle(
      AppTheme.systemUiOverlayStyle(_settings.themePreference),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    ShiraaApp.handleAppLifecycleChange(state);
    if (state == AppLifecycleState.resumed &&
        !FamilyHelpService.instance.isCloudReady &&
        Firebase.apps.isNotEmpty) {
      unawaited(initializeCloudServicesInBackground());
    }
  }

  @override
  void dispose() {
    _authStateSub?.cancel();
    _authStateSub = null;
    _globalIncomingCallSub?.cancel();
    _globalIncomingCallSub = null;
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
            builder: (context, child) {
              return Stack(
                children: [
                  child ?? const SizedBox.shrink(),
                  const _FloatingActiveCallOverlay(),
                ],
              );
            },
            home: widget.showSplash ? const SplashScreen() : const HomeScreen(),
          ),
        );
      },
    );
  }
}

/// طبقة الزر العائم للعودة إلى مكالمة العون الجارية عند تصغيرها.
///
/// تظهر في أعلى الشاشة أسفل `SafeArea` حتى لا تتداخل مع شريط الميكروفون السفلي،
/// وتختفي تلقائياً عند العودة إلى شاشة المكالمة أو عند انتهائها.
class _FloatingActiveCallOverlay extends StatelessWidget {
  const _FloatingActiveCallOverlay();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: FamilyHelpService.instance.activeCallUiRevision,
      builder: (context, _, __) {
        if (!FamilyHelpService.instance.shouldShowFloatingCallButton) {
          return const SizedBox.shrink();
        }
        return const Positioned(
          top: 0,
          left: 16,
          right: 16,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: EdgeInsets.only(top: 8),
              child: _FloatingActiveCallPill(),
            ),
          ),
        );
      },
    );
  }
}

class _FloatingActiveCallPill extends StatefulWidget {
  const _FloatingActiveCallPill();

  @override
  State<_FloatingActiveCallPill> createState() =>
      _FloatingActiveCallPillState();
}

class _FloatingActiveCallPillState extends State<_FloatingActiveCallPill>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulseController;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1100),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulseController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final extras = BasiraThemeExtras.of(context);
    final bgColor = extras.success;
    final fgColor = extras.onSuccess;
    final borderColor = extras.isHighContrast
        ? BasiraBrandColors.pureWhite
        : fgColor.withValues(alpha: 0.25);
    final borderWidth = extras.isHighContrast ? 2.5 : 1.2;

    return Semantics(
      key: ShiraaApp.floatingActiveCallButtonKey,
      button: true,
      liveRegion: true,
      label: 'مكالمة عون جارية، اضغط للعودة إلى المكالمة',
      excludeSemantics: true,
      onTap: () => unawaited(ShiraaApp.returnToActiveCall()),
      child: Material(
        color: bgColor,
        elevation: extras.isHighContrast ? 0 : 8,
        shadowColor: Colors.black.withValues(alpha: 0.35),
        shape: StadiumBorder(
          side: BorderSide(color: borderColor, width: borderWidth),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: () => unawaited(ShiraaApp.returnToActiveCall()),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              child: Row(
                children: [
                  AnimatedBuilder(
                    animation: _pulseController,
                    builder: (context, _) {
                      final scale = 0.85 + (_pulseController.value * 0.35);
                      final opacity = 0.45 + (_pulseController.value * 0.55);
                      return SizedBox(
                        width: 18,
                        height: 18,
                        child: Center(
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Transform.scale(
                                scale: scale,
                                child: Container(
                                  width: 16,
                                  height: 16,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: fgColor.withValues(
                                      alpha: 0.30 * opacity,
                                    ),
                                  ),
                                ),
                              ),
                              Container(
                                width: 9,
                                height: 9,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: fgColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                  const SizedBox(width: 10),
                  Icon(Icons.call_rounded, color: fgColor, size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'مكالمة عون جارية • اضغط للعودة',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: fgColor,
                        fontWeight: FontWeight.w800,
                        fontSize: 15,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Icon(Icons.open_in_full_rounded, color: fgColor, size: 18),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
