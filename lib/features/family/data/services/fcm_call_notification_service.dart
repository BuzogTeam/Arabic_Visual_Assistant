import 'dart:async';
import 'dart:convert';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/app_contracts.dart';
import '../../../../core/services/camera_helper.dart';
import '../../../../firebase_options.dart';
import '../family_formatters.dart';
import 'incoming_call_bridge.dart';

/// حالة إذن الإشعارات على الجهاز (مفعّل / مرفوض / مرفوض دائماً).
enum NotificationPermissionState { granted, denied, permanentlyDenied }

/// حالات إشعار المكالمة في شريط الإشعارات على أندرويد.
enum CallNotificationState {
  incoming,
  active,
  cancelled,
  ended,
  missed,
  acceptedByOther,
  locationShared,
  unknown,
}

/// بيانات حمولة إشعار مكالمة العون الواردة أو تحديث حالتها.
class CallNotificationPayload {
  const CallNotificationPayload({
    required this.state,
    required this.requestId,
    required this.callerName,
    this.channelName = '',
    this.familyId = '',
    this.rawType = '',
    this.fallbackBody = '',
  });

  final CallNotificationState state;
  final String requestId;
  final String callerName;
  final String channelName;
  final String familyId;
  final String rawType;
  final String fallbackBody;

  static const String defaultCallerName = 'أحد أفراد العائلة';

  static String sanitizeCallerName(String? raw) {
    final trimmed = raw?.trim() ?? '';
    return trimmed.isNotEmpty ? trimmed : defaultCallerName;
  }

  factory CallNotificationPayload.fromMap(
    Map<String, dynamic> data, {
    String? fallbackTitle,
    String? fallbackBody,
  }) {
    final rawType = (data['type'] ??
            data['callState'] ??
            data['call_state'] ??
            data['status'] ??
            '')
        .toString()
        .trim()
        .toLowerCase();
    final requestId =
        (data['requestId'] ?? data['request_id'] ?? '').toString().trim();
    final channelName = (data['channelName'] ??
            data['agoraChannelId'] ??
            data['agora_channel_id'] ??
            data['channelId'] ??
            data['channel_id'] ??
            '')
        .toString()
        .trim();
    final callerName = sanitizeCallerName(
      (data['callerName'] ??
              data['caller_name'] ??
              data['peerName'] ??
              data['senderName'] ??
              fallbackTitle)
          ?.toString(),
    );
    final familyId =
        (data['familyId'] ?? data['family_id'] ?? '').toString().trim();

    final state = parseState(rawType, hasChannelOrRequest: channelName.isNotEmpty || requestId.isNotEmpty);

    return CallNotificationPayload(
      state: state,
      requestId: requestId,
      callerName: callerName,
      channelName: channelName,
      familyId: familyId,
      rawType: rawType,
      fallbackBody: fallbackBody?.trim() ?? '',
    );
  }

  static CallNotificationState parseState(
    String rawType, {
    bool hasChannelOrRequest = false,
  }) {
    switch (rawType.trim().toLowerCase()) {
      case 'incoming_call':
      case 'help_request':
      case 'ringing':
      case 'incoming':
      case 'pending':
        return CallNotificationState.incoming;
      case 'call_active':
      case 'active':
      case 'connected':
        return CallNotificationState.active;
      case 'call_cancelled':
      case 'help_cancelled':
      case 'cancelled':
      case 'canceled':
        return CallNotificationState.cancelled;
      case 'call_ended':
      case 'help_ended':
      case 'ended':
        return CallNotificationState.ended;
      case 'call_missed':
      case 'help_missed':
      case 'missed':
      case 'timeout':
      case 'call_timeout':
        return CallNotificationState.missed;
      case 'help_accepted':
      case 'accepted_by_other':
        return CallNotificationState.acceptedByOther;
      case 'location_share':
      case 'location_shared':
      case 'shared_location':
        return CallNotificationState.locationShared;
      default:
        return hasChannelOrRequest
            ? CallNotificationState.incoming
            : CallNotificationState.unknown;
    }
  }

  String toPayloadJson() => jsonEncode(<String, dynamic>{
        'type': rawType.isNotEmpty ? rawType : state.name,
        'state': state.name,
        'requestId': requestId,
        'callerName': callerName,
        'channelName': channelName,
        'familyId': familyId,
      });

  static CallNotificationPayload? fromPayloadJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map<String, dynamic>) {
        return CallNotificationPayload.fromMap(decoded);
      }
      if (decoded is Map) {
        return CallNotificationPayload.fromMap(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (e) {
      debugPrint('[FCM] Failed to parse local notification payload: $e');
    }
    return null;
  }
}

/// حدث تفاعل المستخدم مع إشعار مكالمة محلي أو من FCM.
class CallNotificationInteraction {
  const CallNotificationInteraction({
    required this.action,
    required this.payload,
  });

  /// `accept`, `decline`, or `open`
  final String action;
  final CallNotificationPayload payload;
}

/// معالج رسائل FCM في الخلفية أو عند إغلاق التطبيق تماماً (Terminated).
@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    if (Firebase.apps.isEmpty) {
      await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform,
      );
    }
  } catch (e) {
    debugPrint('[FCM][Background] Firebase.initializeApp skipped: $e');
  }

  await FcmCallNotificationService.instance.handleRemoteMessage(
    message,
    fromBackground: true,
  );
}

/// معالج أزرار الإشعار المحلي (مثل "اعتذار") عندما يكون التطبيق في الخلفية أو مغلقاً.
@pragma('vm:entry-point')
void onBackgroundCallNotificationResponse(NotificationResponse response) {
  final payload = CallNotificationPayload.fromPayloadJson(response.payload);
  if (response.actionId == FcmCallNotificationService.actionDeclineCall &&
      payload != null) {
    unawaited(
      FcmCallNotificationService.instance.dismissIncomingCallNotification(
        payload.requestId,
      ),
    );
  }
}

/// خدمة إشعارات المكالمات عبر **Firebase Cloud Messaging (FCM)** و **flutter_local_notifications**.
///
/// تدير:
/// 1. طلب أذونات الإشعارات وحفظ `fcmToken` في `users/{uid}` مع `SetOptions(merge: true)`.
/// 2. قنوات إشعارات أندرويد عالية الأولوية للمكالمات الواردة (مع ملء الشاشة والصوت والاهتزاز).
/// 3. عرض حالات المكالمة بوضوح في شريط إشعارات أندرويد: واردة، جارية، ملغاة، منتهية، فائتة.
class FcmCallNotificationService {
  FcmCallNotificationService({
    FlutterLocalNotificationsPlugin? localNotifications,
    Future<String?> Function()? tokenFetcher,
    Future<void> Function(String uid, String fcmToken)? tokenSaver,
    Future<void> Function()? permissionRequester,
    Future<void> Function(
      int id,
      String title,
      String body,
      NotificationDetails details,
      String? payload,
    )? showNotificationOverride,
    Future<void> Function(int id)? cancelNotificationOverride,
    Future<String?> Function(String requestId)? nativeCallEventReader,
  })  : _localNotifications =
            localNotifications ?? FlutterLocalNotificationsPlugin(),
        _tokenFetcher = tokenFetcher,
        _tokenSaver = tokenSaver,
        _permissionRequester = permissionRequester,
        _showNotificationOverride = showNotificationOverride,
        _cancelNotificationOverride = cancelNotificationOverride,
        _nativeCallEventReader = nativeCallEventReader;

  static final FcmCallNotificationService instance =
      FcmCallNotificationService();

  /// بادئة مفتاح SharedPreferences الذي يكتبه `IncomingCallNotificationHelper` أصلياً
  /// على أندرويد لمنع إعادة عرض أو استبدال إشعار المكالمة الأصلي من معزول Dart بالخلفية.
  static const String nativeCallEventPrefPrefix = 'basira_native_call_';

  /// معرّف قناة المكالمات الطارئة الواردة (يطابق AndroidManifest و IncomingCallNotificationHelper).
  static const String incomingCallChannelId = 'basira_incoming_call_v3';
  static const String incomingCallChannelName = 'نداءات العون العائلي العاجلة';
  static const String incomingCallChannelDescription =
      'تنبيهات مكالمات العون الطارئة مع صوت واهتزاز وإيقاظ الشاشة فوق القفل';

  /// معرّف قناة المكالمة الجارية في شريط الإشعارات (صامتة ومستمرة أثناء المكالمة).
  static const String activeCallChannelId = 'basira_active_call_v1';
  static const String activeCallChannelName = 'مكالمة عون جارية';
  static const String activeCallChannelDescription =
      'عرض حالة المكالمة المرئية الجارية في شريط الإشعارات';

  /// معرّف قناة حالات المكالمة (ملغاة / منتهية / فائتة) في شريط الإشعارات.
  static const String callStatusChannelId = 'basira_call_status_v1';
  static const String callStatusChannelName = 'حالة مكالمات العون العائلي';
  static const String callStatusChannelDescription =
      'عرض حالة المكالمات الملغاة والمنتهية والفائتة في شريط الإشعارات';

  /// معرّف قناة مشاركة الموقع الجغرافي الحيّ في شريط الإشعارات.
  static const String locationShareChannelId = 'basira_location_share_v1';
  static const String locationShareChannelName = 'مشاركة الموقع الجغرافي العائلي';
  static const String locationShareChannelDescription =
      'تنبيهات وصول موقع جغرافي جديد مُشارك من أحد أفراد العائلة';

  static const String actionAcceptCall = 'accept_call';
  static const String actionDeclineCall = 'decline_call';

  static final Int64List _incomingVibrationPattern = Int64List.fromList(
    <int>[0, 600, 350, 600, 350, 600],
  );

  /// `Notification.FLAG_INSISTENT = 4` لإبقاء نغمة الرنين نشطة حتى الرد أو الإلغاء.
  static final Int32List _insistentFlags = Int32List.fromList(<int>[4]);

  final FlutterLocalNotificationsPlugin _localNotifications;
  final Future<String?> Function()? _tokenFetcher;
  final Future<void> Function(String uid, String fcmToken)? _tokenSaver;
  final Future<void> Function()? _permissionRequester;
  final Future<void> Function(
    int id,
    String title,
    String body,
    NotificationDetails details,
    String? payload,
  )? _showNotificationOverride;
  final Future<void> Function(int id)? _cancelNotificationOverride;
  final Future<String?> Function(String requestId)? _nativeCallEventReader;

  final StreamController<CallNotificationInteraction> _interactionController =
      StreamController<CallNotificationInteraction>.broadcast();
  final StreamController<CallNotificationPayload> _foregroundPayloadController =
      StreamController<CallNotificationPayload>.broadcast();

  /// تتبع آخر حالة نهائية عُرضت لكل طلب لمنع تكرار الإشعار بين Firestore و FCM.
  final Map<String, CallNotificationState> _lastTerminalStateByRequest =
      <String, CallNotificationState>{};
  final Map<String, String> _callerNameByRequest = <String, String>{};
  final Set<String> _notifiedLocationIds = <String>{};

  bool _localInitialized = false;
  bool _fcmListenersAttached = false;
  Future<void>? _permissionRequestFuture;
  String? _currentUid;
  String? _lastSavedToken;
  String? _lastSavedUid;
  CallNotificationInteraction? _bufferedInteraction;

  StreamSubscription<String>? _tokenRefreshSub;
  StreamSubscription<User?>? _authStateSub;
  StreamSubscription<RemoteMessage>? _onMessageSub;
  StreamSubscription<RemoteMessage>? _onMessageOpenedAppSub;

  Stream<CallNotificationInteraction> get interactions =>
      _interactionController.stream;

  Stream<CallNotificationPayload> get foregroundPayloads =>
      _foregroundPayloadController.stream;

  /// يستهلك أي تفاعل إشعار وصل مبكراً (مثلاً عند الإقلاع من إشعار محلي).
  CallNotificationInteraction? takeBufferedInteraction() {
    final item = _bufferedInteraction;
    _bufferedInteraction = null;
    return item;
  }

  /// معرّف إشعار حتمي مطابق تماماً لـ `IncomingCallNotificationHelper.notificationIdFor` على Kotlin.
  static int incomingNotificationIdFor(String requestId) {
    final clean = requestId.trim();
    if (clean.isEmpty) return 90101;
    var h = 0;
    for (final codeUnit in clean.codeUnits) {
      h = ((31 * h) + codeUnit) & 0x7FFFFFFF;
    }
    return 90000 + (h & 0x7FFF);
  }

  static int activeNotificationIdFor(String requestId) =>
      incomingNotificationIdFor(requestId) + 100000;

  static int statusNotificationIdFor(String requestId) =>
      incomingNotificationIdFor(requestId) + 200000;

  static int locationNotificationIdFor(String locationId) =>
      incomingNotificationIdFor(locationId) + 300000;

  /// يُنشئ عنوان ونص الإشعار العربي الواضح لكل حالة من حالات المكالمة أو مشاركة الموقع.
  static ({String title, String body}) buildNotificationContent(
    CallNotificationState state, {
    required String callerName,
    String fallbackBody = '',
  }) {
    final cleanName = CallNotificationPayload.sanitizeCallerName(callerName);
    switch (state) {
      case CallNotificationState.incoming:
        return (
          title: 'اتصال عون وارد من $cleanName',
          body: 'يطلب مساعدتك المرئية المباشرة الآن',
        );
      case CallNotificationState.active:
        return (
          title: 'مكالمة عون جارية',
          body: 'مكالمة مرئية نشطة مع $cleanName',
        );
      case CallNotificationState.cancelled:
        return (
          title: 'تم إلغاء مكالمة العون',
          body: 'تم إلغاء طلب العون من $cleanName',
        );
      case CallNotificationState.ended:
        return (
          title: 'انتهت مكالمة العون',
          body: 'انتهت مكالمة العون مع $cleanName',
        );
      case CallNotificationState.missed:
        return (
          title: 'مكالمة عون فائتة',
          body: 'فاتتك مكالمة عون من $cleanName',
        );
      case CallNotificationState.acceptedByOther:
        return (
          title: 'تمت الاستجابة لطلب العون',
          body: fallbackBody.isNotEmpty
              ? fallbackBody
              : 'تقدم أحد أفراد العائلة للاستجابة للطلب',
        );
      case CallNotificationState.locationShared:
        return (
          title: 'موقع جغرافي جديد من $cleanName',
          body: fallbackBody.isNotEmpty
              ? fallbackBody
              : 'شارك $cleanName موقعه الجغرافي الحالي معك',
        );
      case CallNotificationState.unknown:
        return (
          title: 'تنبيه عون عائلي · بصيرة',
          body: fallbackBody.isNotEmpty
              ? fallbackBody
              : 'لديك تحديث في دائرة العون العائلي',
        );
    }
  }

  // ---------------------------------------------------------------------------
  // التهيئة والأذونات وقنوات أندرويد
  // ---------------------------------------------------------------------------

  /// يهيئ الإشعارات المحلية وينشئ قنوات أندرويد (آمن للاستدعاء من الخلفية والأمامية).
  Future<void> initializeLocalNotifications({bool forBackground = false}) async {
    if (_localInitialized || kIsWeb) return;
    if (_showNotificationOverride != null &&
        _cancelNotificationOverride != null) {
      _localInitialized = true;
      return;
    }

    try {
      const androidSettings = AndroidInitializationSettings(
        '@mipmap/ic_launcher',
      );
      const darwinSettings = DarwinInitializationSettings();
      const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: darwinSettings,
      );

      await _localNotifications.initialize(
        initSettings,
        onDidReceiveNotificationResponse: forBackground
            ? null
            : _handleLocalNotificationResponse,
        onDidReceiveBackgroundNotificationResponse:
            onBackgroundCallNotificationResponse,
      );

      await _createAndroidChannels();
      _localInitialized = true;
    } catch (e) {
      debugPrint('[FCM] Local notifications init skipped: $e');
    }
  }

  Future<void> _createAndroidChannels() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    final androidPlugin = _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>();
    if (androidPlugin == null) return;

    // 1) قناة المكالمات الطارئة الواردة (IMPORTANCE_HIGH الرسمي لأندرويد + صوت رنين + اهتزاز)
    final incomingChannel = AndroidNotificationChannel(
      incomingCallChannelId,
      incomingCallChannelName,
      description: incomingCallChannelDescription,
      importance: Importance.high,
      playSound: true,
      sound: const RawResourceAndroidNotificationSound('family_alert'),
      enableVibration: true,
      vibrationPattern: _incomingVibrationPattern,
      audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
    );

    // 2) قناة المكالمة الجارية (مستمرة وصامتة أثناء الاتصال)
    const activeChannel = AndroidNotificationChannel(
      activeCallChannelId,
      activeCallChannelName,
      description: activeCallChannelDescription,
      importance: Importance.low,
      playSound: false,
      enableVibration: false,
    );

    // 3) قناة حالات المكالمة (ملغاة / منتهية / فائتة)
    const statusChannel = AndroidNotificationChannel(
      callStatusChannelId,
      callStatusChannelName,
      description: callStatusChannelDescription,
      importance: Importance.high,
      playSound: true,
      enableVibration: true,
    );

    // 4) قناة مشاركة الموقع الجغرافي الحيّ مع أفراد العائلة
    const locationChannel = AndroidNotificationChannel(
      locationShareChannelId,
      locationShareChannelName,
      description: locationShareChannelDescription,
      importance: Importance.high,
      playSound: true,
      enableVibration: true,
    );

    await androidPlugin.createNotificationChannel(incomingChannel);
    await androidPlugin.createNotificationChannel(activeChannel);
    await androidPlugin.createNotificationChannel(statusChannel);
    await androidPlugin.createNotificationChannel(locationChannel);
  }

  /// يتحقق من حالة إذن الإشعارات الحالية دون إزعاج المستخدم بنافذة نظام جديدة.
  Future<NotificationPermissionState> checkNotificationPermissionState() async {
    if (kIsWeb) return NotificationPermissionState.granted;
    try {
      final status = await Permission.notification.status;
      if (status.isGranted || status.isProvisional) {
        return NotificationPermissionState.granted;
      }
      if (status.isPermanentlyDenied || status.isRestricted) {
        return NotificationPermissionState.permanentlyDenied;
      }
      return NotificationPermissionState.denied;
    } on MissingPluginException {
      // في بيئة الاختبارات بدون قناة منصة: نعامل الإذن كمفعّل ما لم يُحقَن فاحص مخصص.
      return NotificationPermissionState.granted;
    } catch (e) {
      debugPrint('[FCM] checkNotificationPermissionState skipped: $e');
      return NotificationPermissionState.granted;
    }
  }

  /// يطلب إذن الإشعارات أو يفتح إعدادات التطبيق عند الرفض الدائم، ويجدّد `fcmToken` فور المنح.
  Future<bool> requestNotificationPermissionOrOpenSettings({
    String? uid,
    Future<bool> Function()? settingsOpener,
  }) async {
    if (kIsWeb) return true;
    final openSettings = settingsOpener ?? CameraHelper.openAppPermissionSettings;
    final current = await checkNotificationPermissionState();
    if (current == NotificationPermissionState.granted) {
      final activeUid = uid?.trim().isNotEmpty == true
          ? uid!.trim()
          : _resolveActiveUid();
      if (activeUid != null) {
        unawaited(syncFcmTokenForUser(activeUid, force: true));
      }
      return true;
    }
    if (current == NotificationPermissionState.permanentlyDenied) {
      await openSettings();
      return false;
    }

    await requestPermissions();
    try {
      var status = await Permission.notification.status;
      if (!status.isGranted && !status.isProvisional) {
        status = await Permission.notification.request();
      }
      if (status.isGranted || status.isProvisional) {
        final activeUid = uid?.trim().isNotEmpty == true
            ? uid!.trim()
            : _resolveActiveUid();
        if (activeUid != null) {
          unawaited(syncFcmTokenForUser(activeUid, force: true));
        }
        return true;
      }
      if (status.isPermanentlyDenied || status.isRestricted) {
        await openSettings();
      }
      return false;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('[FCM] requestNotificationPermissionOrOpenSettings failed: $e');
      return false;
    }
  }

  /// يطلب أذونات الإشعارات عبر FCM وأندرويد 13+ (`POST_NOTIFICATIONS`).
  Future<void> requestPermissions() {
    final inFlight = _permissionRequestFuture;
    if (inFlight != null) return inFlight;

    final future = _requestPermissionsInternal();
    _permissionRequestFuture = future.whenComplete(() {
      if (identical(_permissionRequestFuture, future)) {
        _permissionRequestFuture = null;
      }
    });
    return _permissionRequestFuture!;
  }

  Future<void> _requestPermissionsInternal() async {
    if (_permissionRequester != null) {
      await _permissionRequester();
      return;
    }
    if (kIsWeb) return;

    try {
      final settings = await FirebaseMessaging.instance.requestPermission(
        alert: true,
        announcement: false,
        badge: true,
        carPlay: false,
        criticalAlert: true,
        provisional: false,
        sound: true,
      );
      debugPrint(
        '[FCM] Notification permission status: ${settings.authorizationStatus.name}',
      );
    } catch (e) {
      debugPrint('[FCM] FirebaseMessaging.requestPermission skipped: $e');
    }

    if (defaultTargetPlatform == TargetPlatform.android) {
      try {
        final androidPlugin = _localNotifications
            .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin>();
        final granted = await androidPlugin?.requestNotificationsPermission();
        debugPrint('[FCM] Android POST_NOTIFICATIONS granted=$granted');
      } catch (e) {
        debugPrint('[FCM] Android requestNotificationsPermission skipped: $e');
      }
    }
  }

  /// تهيئة كاملة عند بدء التطبيق: القنوات، الأذونات، مزامنة `fcmToken`، ومستمعات FCM.
  Future<void> initialize({String? uid}) async {
    if (uid != null && uid.trim().isNotEmpty) {
      _currentUid = uid.trim();
    }

    await initializeLocalNotifications();
    await requestPermissions();

    if (!kIsWeb && !_fcmListenersAttached) {
      _fcmListenersAttached = true;

      // فحص إن كان التطبيق فُتح من نقر على إشعار محلي أثناء الإغلاق (Cold Start).
      await _checkLocalNotificationLaunchDetails();

      try {
        await FirebaseMessaging.instance
            .setForegroundNotificationPresentationOptions(
          alert: true,
          badge: true,
          sound: true,
        );
      } catch (e) {
        debugPrint('[FCM] setForegroundNotificationPresentationOptions skipped: $e');
      }

      // 1) تحديث التوكن تلقائياً عند تجديده من Firebase.
      _tokenRefreshSub?.cancel();
      _tokenRefreshSub = FirebaseMessaging.instance.onTokenRefresh.listen(
        (newToken) {
          final activeUid = _resolveActiveUid();
          if (activeUid != null) {
            unawaited(
              syncFcmTokenForUser(activeUid, explicitToken: newToken),
            );
          }
        },
        onError: (Object e) {
          debugPrint('[FCM] onTokenRefresh error: $e');
        },
      );

      // 2) مزامنة التوكن وطلب الإذن تلقائياً عند تسجيل الدخول أو تغيّر المستخدم.
      try {
        _authStateSub?.cancel();
        _authStateSub = FirebaseAuth.instance.authStateChanges().listen(
          (user) {
            if (user != null && user.uid.trim().isNotEmpty) {
              _currentUid = user.uid.trim();
              unawaited(_onUserAuthenticated(user.uid.trim()));
            }
          },
          onError: (Object e) {
            debugPrint('[FCM] authStateChanges error: $e');
          },
        );
      } catch (e) {
        debugPrint('[FCM] authStateChanges listener skipped: $e');
      }

      // 3) رسائل FCM أثناء عمل التطبيق في المقدمة (Foreground).
      _onMessageSub?.cancel();
      _onMessageSub = FirebaseMessaging.onMessage.listen(
        (message) {
          unawaited(handleRemoteMessage(message, fromBackground: false));
        },
        onError: (Object e) {
          debugPrint('[FCM] onMessage error: $e');
        },
      );

      // 4) النقر على إشعار FCM لفتح التطبيق من الخلفية (Background).
      _onMessageOpenedAppSub?.cancel();
      _onMessageOpenedAppSub = FirebaseMessaging.onMessageOpenedApp.listen(
        (message) {
          _handleRemoteMessageOpened(message);
        },
        onError: (Object e) {
          debugPrint('[FCM] onMessageOpenedApp error: $e');
        },
      );
    }

    final activeUid = _resolveActiveUid();
    if (activeUid != null) {
      unawaited(syncFcmTokenForUser(activeUid));
    }
  }

  /// يجلب رسالة الإطلاق الأولي في حال فُتح التطبيق من إشعار FCM وهو مغلق تماماً (Terminated).
  Future<CallNotificationInteraction?> consumeInitialFcmInteraction() async {
    final buffered = takeBufferedInteraction();
    if (buffered != null) return buffered;
    if (kIsWeb) return null;

    try {
      final initialMessage =
          await FirebaseMessaging.instance.getInitialMessage();
      if (initialMessage != null) {
        final payload = CallNotificationPayload.fromMap(
          initialMessage.data,
          fallbackTitle: initialMessage.notification?.title,
          fallbackBody: initialMessage.notification?.body,
        );
        if (payload.state == CallNotificationState.locationShared) {
          return CallNotificationInteraction(
            action: 'open_location',
            payload: payload,
          );
        }
        if (payload.state == CallNotificationState.cancelled ||
            payload.state == CallNotificationState.ended ||
            payload.state == CallNotificationState.missed ||
            payload.state == CallNotificationState.acceptedByOther) {
          return CallNotificationInteraction(
            action: 'open_history',
            payload: payload,
          );
        }
        if (payload.requestId.isNotEmpty || payload.channelName.isNotEmpty) {
          return CallNotificationInteraction(
            action: 'accept',
            payload: payload,
          );
        }
      }
    } catch (e) {
      debugPrint('[FCM] getInitialMessage skipped: $e');
    }
    return null;
  }

  Future<void> _onUserAuthenticated(String uid) async {
    if (_lastSavedUid != uid) {
      await requestPermissions();
    }
    await syncFcmTokenForUser(uid);
  }

  String? _resolveActiveUid() {
    if (_currentUid != null && _currentUid!.trim().isNotEmpty) {
      return _currentUid!.trim();
    }
    try {
      final authUid = FirebaseAuth.instance.currentUser?.uid.trim();
      if (authUid != null && authUid.isNotEmpty) {
        _currentUid = authUid;
        return authUid;
      }
    } catch (_) {}
    return null;
  }

  /// يجلب `fcmToken` ويحفظه في `users/{uid}` مع `updatedAt` باستخدام `SetOptions(merge: true)`
  /// للحفاظ على كافة الحقول القائمة للمستخدم دون المساس بها، ويعكسه اختيارياً على `memberProfiles`
  /// في مستند العائلة كاحتياطي إضافي.
  Future<String?> syncFcmTokenForUser(
    String uid, {
    String? explicitToken,
    String? familyId,
    bool force = false,
  }) async {
    final cleanUid = uid.trim();
    if (cleanUid.isEmpty) return null;
    _currentUid = cleanUid;
    final cleanFamilyId = familyId?.trim() ?? '';

    String? token = explicitToken?.trim();
    if (token == null || token.isEmpty) {
      token = await _fetchFcmTokenWithRetry();
    }
    if (token == null || token.isEmpty) {
      debugPrint('[FCM] Token unavailable for uid=$cleanUid (will sync on refresh)');
      return null;
    }

    if (!force &&
        _lastSavedUid == cleanUid &&
        _lastSavedToken == token &&
        cleanFamilyId.isEmpty) {
      return token;
    }

    try {
      if (_tokenSaver != null) {
        await _tokenSaver(cleanUid, token);
      } else {
        await FirebaseFirestore.instance
            .collection('users')
            .doc(cleanUid)
            .set(
          <String, dynamic>{
            'uid': cleanUid,
            'fcmToken': token,
            if (cleanFamilyId.isNotEmpty) ...<String, dynamic>{
              'activeFamilyId': cleanFamilyId,
              'familyId': cleanFamilyId,
            },
            'updatedAt': FieldValue.serverTimestamp(),
          },
          SetOptions(merge: true),
        );
        if (cleanFamilyId.isNotEmpty) {
          try {
            await FirebaseFirestore.instance
                .collection('families')
                .doc(cleanFamilyId)
                .update(<String, dynamic>{
              'memberProfiles.$cleanUid.fcmToken': token,
            });
          } catch (e) {
            debugPrint(
              '[FCM] Optional memberProfiles fcmToken mirror skipped for $cleanFamilyId: $e',
            );
          }
        }
      }
      _lastSavedUid = cleanUid;
      _lastSavedToken = token;
      debugPrint(
        '[FCM] Saved fcmToken to users/$cleanUid (length=${token.length})',
      );
      return token;
    } catch (e) {
      debugPrint('[FCM] Failed to save fcmToken for users/$cleanUid: $e');
      return null;
    }
  }

  Future<String?> _fetchFcmTokenWithRetry() async {
    if (_tokenFetcher == null && (kIsWeb || Firebase.apps.isEmpty)) {
      return null;
    }
    for (var attempt = 1; attempt <= 2; attempt++) {
      try {
        final raw = _tokenFetcher != null
            ? await _tokenFetcher()
            : await FirebaseMessaging.instance
                .getToken()
                .timeout(const Duration(seconds: 6));
        final clean = raw?.trim();
        if (clean != null && clean.isNotEmpty) {
          return clean;
        }
      } catch (e) {
        debugPrint('[FCM] getToken attempt $attempt failed: $e');
      }
      if (attempt < 2) {
        await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // معالجة رسائل FCM الواردة (Foreground / Background / Terminated)
  // ---------------------------------------------------------------------------

  Future<void> handleRemoteMessage(
    RemoteMessage message, {
    required bool fromBackground,
  }) async {
    final payload = CallNotificationPayload.fromMap(
      message.data,
      fallbackTitle:
          message.notification?.title ?? message.data['title']?.toString(),
      fallbackBody: message.notification?.body ??
          message.data['body']?.toString() ??
          message.data['message']?.toString(),
    );
    final osAlreadyDisplayed = fromBackground && message.notification != null;
    await handleCallPayload(
      payload,
      fromBackground: fromBackground,
      osAlreadyDisplayedNotification: osAlreadyDisplayed,
    );
  }

  Future<String?> _readRecentNativeCallState(String requestId) async {
    final cleanId = requestId.trim();
    if (cleanId.isEmpty) return null;
    try {
      String? raw;
      if (_nativeCallEventReader != null) {
        raw = await _nativeCallEventReader(cleanId);
      } else if (!kIsWeb &&
          defaultTargetPlatform == TargetPlatform.android &&
          _showNotificationOverride == null) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.reload();
        raw = prefs.getString('$nativeCallEventPrefPrefix$cleanId');
      }
      if (raw == null || raw.trim().isEmpty) return null;
      final parts = raw.trim().split(':');
      final state = parts.first.trim().toLowerCase();
      if (parts.length >= 2) {
        final ts = int.tryParse(parts[1].trim());
        if (ts != null) {
          final ageMs = DateTime.now().millisecondsSinceEpoch - ts;
          if (ageMs < -5000 || ageMs > 120000) return null;
        }
      }
      return state.isEmpty ? null : state;
    } catch (e) {
      debugPrint('[FCM] _readRecentNativeCallState skipped: $e');
      return null;
    }
  }

  Future<void> handleCallPayload(
    CallNotificationPayload payload, {
    required bool fromBackground,
    bool osAlreadyDisplayedNotification = false,
  }) async {
    await initializeLocalNotifications(forBackground: fromBackground);

    final nativeState = fromBackground
        ? await _readRecentNativeCallState(payload.requestId)
        : null;

    debugPrint(
      '[FCM][${fromBackground ? "Background" : "Foreground"}] '
      'state=${payload.state.name} requestId=${payload.requestId} '
      'channel=${payload.channelName} caller=${payload.callerName} '
      'osDisplayed=$osAlreadyDisplayedNotification nativeState=$nativeState',
    );

    if (payload.requestId.isNotEmpty &&
        payload.callerName != CallNotificationPayload.defaultCallerName) {
      _callerNameByRequest[payload.requestId] = payload.callerName;
    }

    switch (payload.state) {
      case CallNotificationState.incoming:
        final nativeAlreadyHandledIncoming = nativeState == 'incoming' ||
            nativeState == 'accepted' ||
            nativeState == 'accept' ||
            nativeState == 'declined' ||
            nativeState == 'decline' ||
            nativeState == 'cancelled' ||
            nativeState == 'ended' ||
            nativeState == 'missed' ||
            nativeState == 'accepted_by_other';
        if (!osAlreadyDisplayedNotification && !nativeAlreadyHandledIncoming) {
          await showIncomingCallNotification(
            requestId: payload.requestId,
            callerName: payload.callerName,
            channelId: payload.channelName,
            familyId: payload.familyId,
          );
        }
        if (!fromBackground && !_foregroundPayloadController.isClosed) {
          _foregroundPayloadController.add(payload);
        }
        break;
      case CallNotificationState.active:
        await showActiveCallNotification(
          requestId: payload.requestId,
          peerName: payload.callerName,
          channelId: payload.channelName,
        );
        break;
      case CallNotificationState.cancelled:
      case CallNotificationState.ended:
      case CallNotificationState.missed:
      case CallNotificationState.acceptedByOther:
        final nativeAlreadyHandledTerminal = nativeState == 'cancelled' ||
            nativeState == 'ended' ||
            nativeState == 'missed' ||
            nativeState == 'accepted_by_other';
        if (osAlreadyDisplayedNotification || nativeAlreadyHandledTerminal) {
          await dismissIncomingCallNotification(payload.requestId);
          await dismissActiveCallNotification(payload.requestId);
        } else {
          await showCallStatusNotification(
            requestId: payload.requestId,
            state: payload.state,
            peerName: payload.callerName,
            fallbackBody: payload.fallbackBody,
          );
        }
        if (!fromBackground && !_foregroundPayloadController.isClosed) {
          _foregroundPayloadController.add(payload);
        }
        break;
      case CallNotificationState.locationShared:
        if (!osAlreadyDisplayedNotification) {
          await showSharedLocationNotification(
            locationId: payload.requestId.isNotEmpty
                ? payload.requestId
                : 'loc_${DateTime.now().millisecondsSinceEpoch}',
            senderName: payload.callerName,
            fallbackBody: payload.fallbackBody,
            familyId: payload.familyId,
          );
        }
        break;
      case CallNotificationState.unknown:
        break;
    }
  }

  void _handleRemoteMessageOpened(RemoteMessage message) {
    final payload = CallNotificationPayload.fromMap(
      message.data,
      fallbackTitle: message.notification?.title,
      fallbackBody: message.notification?.body,
    );
    if (payload.state == CallNotificationState.locationShared) {
      _emitInteraction(
        CallNotificationInteraction(action: 'open_location', payload: payload),
      );
      return;
    }
    if (payload.state == CallNotificationState.cancelled ||
        payload.state == CallNotificationState.ended ||
        payload.state == CallNotificationState.missed ||
        payload.state == CallNotificationState.acceptedByOther) {
      _emitInteraction(
        CallNotificationInteraction(action: 'open_history', payload: payload),
      );
      return;
    }
    if (payload.requestId.isEmpty && payload.channelName.isEmpty) return;
    _emitInteraction(
      CallNotificationInteraction(action: 'accept', payload: payload),
    );
  }

  /// يعالج نقر المستخدم على إشعار محلي (مكالمة واردة/جارية أو موقع جغرافي مُشارك).
  @visibleForTesting
  void handleLocalNotificationResponseForTesting(
    NotificationResponse response,
  ) =>
      _handleLocalNotificationResponse(response);

  void _handleLocalNotificationResponse(NotificationResponse response) {
    final payload = CallNotificationPayload.fromPayloadJson(response.payload);
    if (payload == null) return;

    if (response.actionId == actionDeclineCall) {
      unawaited(dismissIncomingCallNotification(payload.requestId));
      _emitInteraction(
        CallNotificationInteraction(action: 'decline', payload: payload),
      );
      return;
    }

    if (payload.state == CallNotificationState.locationShared) {
      _emitInteraction(
        CallNotificationInteraction(action: 'open_location', payload: payload),
      );
      return;
    }

    if (payload.state == CallNotificationState.incoming) {
      unawaited(dismissIncomingCallNotification(payload.requestId));
      _emitInteraction(
        CallNotificationInteraction(action: 'accept', payload: payload),
      );
    } else if (payload.state == CallNotificationState.active) {
      _emitInteraction(
        CallNotificationInteraction(action: 'open', payload: payload),
      );
    }
  }

  Future<void> _checkLocalNotificationLaunchDetails() async {
    try {
      final details =
          await _localNotifications.getNotificationAppLaunchDetails();
      if (details != null &&
          details.didNotificationLaunchApp &&
          details.notificationResponse != null) {
        _handleLocalNotificationResponse(details.notificationResponse!);
      }
    } catch (e) {
      debugPrint('[FCM] getNotificationAppLaunchDetails skipped: $e');
    }
  }

  void _emitInteraction(CallNotificationInteraction interaction) {
    if (_interactionController.hasListener && !_interactionController.isClosed) {
      _interactionController.add(interaction);
    } else {
      _bufferedInteraction = interaction;
    }
  }

  // ---------------------------------------------------------------------------
  // عرض وإلغاء حالات المكالمة في شريط الإشعارات على أندرويد
  // ---------------------------------------------------------------------------

  /// يعرض إشعار مكالمة العون الواردة بأقصى أولوية مع ملء الشاشة وصوت واهتزاز.
  Future<void> showIncomingCallNotification({
    required String requestId,
    required String callerName,
    String channelId = '',
    String familyId = '',
  }) async {
    await initializeLocalNotifications();
    final cleanReqId = requestId.trim();
    final cleanName = CallNotificationPayload.sanitizeCallerName(callerName);
    if (cleanReqId.isNotEmpty) {
      _callerNameByRequest[cleanReqId] = cleanName;
      _lastTerminalStateByRequest.remove(cleanReqId);
    }

    final content = buildNotificationContent(
      CallNotificationState.incoming,
      callerName: cleanName,
    );
    final payload = CallNotificationPayload(
      state: CallNotificationState.incoming,
      requestId: cleanReqId,
      callerName: cleanName,
      channelName: channelId.trim(),
      familyId: familyId.trim(),
      rawType: 'incoming_call',
    );

    final androidDetails = AndroidNotificationDetails(
      incomingCallChannelId,
      incomingCallChannelName,
      channelDescription: incomingCallChannelDescription,
      importance: Importance.high,
      priority: Priority.max,
      category: AndroidNotificationCategory.call,
      fullScreenIntent: true,
      playSound: true,
      sound: const RawResourceAndroidNotificationSound('family_alert'),
      enableVibration: true,
      vibrationPattern: _incomingVibrationPattern,
      audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
      ongoing: true,
      autoCancel: false,
      visibility: NotificationVisibility.public,
      timeoutAfter: 45000,
      additionalFlags: _insistentFlags,
      actions: const <AndroidNotificationAction>[
        AndroidNotificationAction(
          actionAcceptCall,
          'رد',
          showsUserInterface: true,
          cancelNotification: true,
        ),
        AndroidNotificationAction(
          actionDeclineCall,
          'رفض',
          showsUserInterface: false,
          cancelNotification: true,
        ),
      ],
    );

    await _showNotification(
      id: incomingNotificationIdFor(cleanReqId),
      title: content.title,
      body: content.body,
      details: NotificationDetails(android: androidDetails),
      payload: payload.toPayloadJson(),
    );
  }

  /// يعرض إشعار "مكالمة عون جارية" في شريط الإشعارات ويزيل إشعار الرنين الوارد فوراً.
  Future<void> showActiveCallNotification({
    required String requestId,
    required String peerName,
    String channelId = '',
  }) async {
    await initializeLocalNotifications();
    final cleanReqId = requestId.trim();
    final resolvedName = _resolveKnownCallerName(cleanReqId, peerName);
    if (cleanReqId.isNotEmpty) {
      _callerNameByRequest[cleanReqId] = resolvedName;
      _lastTerminalStateByRequest.remove(cleanReqId);
    }

    // إيقاف أي إشعار رنين وارد قبل تثبيت إشعار المكالمة الجارية.
    await dismissIncomingCallNotification(cleanReqId);

    final content = buildNotificationContent(
      CallNotificationState.active,
      callerName: resolvedName,
    );
    final payload = CallNotificationPayload(
      state: CallNotificationState.active,
      requestId: cleanReqId,
      callerName: resolvedName,
      channelName: channelId.trim(),
      rawType: 'call_active',
    );

    const androidDetails = AndroidNotificationDetails(
      activeCallChannelId,
      activeCallChannelName,
      channelDescription: activeCallChannelDescription,
      importance: Importance.low,
      priority: Priority.low,
      category: AndroidNotificationCategory.call,
      ongoing: true,
      autoCancel: false,
      silent: true,
      usesChronometer: true,
      visibility: NotificationVisibility.public,
    );

    await _showNotification(
      id: activeNotificationIdFor(cleanReqId),
      title: content.title,
      body: content.body,
      details: const NotificationDetails(android: androidDetails),
      payload: payload.toPayloadJson(),
    );
  }

  /// ينتقل بإشعار المكالمة في شريط الإشعارات إلى حالة نهائية (ملغاة / منتهية / فائتة)
  /// بعد إزالة أي إشعار رنين أو مكالمة جارية فوراً.
  Future<void> showCallStatusNotification({
    required String requestId,
    required CallNotificationState state,
    String? peerName,
    String fallbackBody = '',
  }) async {
    await initializeLocalNotifications();
    final cleanReqId = requestId.trim();

    // إزالة أي إشعار وارد أو نشط فوراً لإيقاف الرنين ومنع بقاء إشعار قديم.
    await dismissIncomingCallNotification(cleanReqId);
    await dismissActiveCallNotification(cleanReqId);

    if (cleanReqId.isNotEmpty &&
        _lastTerminalStateByRequest[cleanReqId] == state) {
      return;
    }
    if (cleanReqId.isNotEmpty) {
      _lastTerminalStateByRequest[cleanReqId] = state;
    }

    final resolvedName = _resolveKnownCallerName(cleanReqId, peerName);
    final content = buildNotificationContent(
      state,
      callerName: resolvedName,
      fallbackBody: fallbackBody,
    );
    final payload = CallNotificationPayload(
      state: state,
      requestId: cleanReqId,
      callerName: resolvedName,
      rawType: state.name,
    );

    final androidDetails = AndroidNotificationDetails(
      callStatusChannelId,
      callStatusChannelName,
      channelDescription: callStatusChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
      category: state == CallNotificationState.missed
          ? AndroidNotificationCategory.missedCall
          : AndroidNotificationCategory.status,
      ongoing: false,
      autoCancel: true,
      visibility: NotificationVisibility.public,
    );

    await _showNotification(
      id: statusNotificationIdFor(cleanReqId),
      title: content.title,
      body: content.body,
      details: NotificationDetails(android: androidDetails),
      payload: payload.toPayloadJson(),
    );
  }

  /// يعرض إشعاراً محلياً واضحاً في شريط الإشعارات عند وصول موقع جغرافي مُشارك جديد.
  ///
  /// يتجنب التكرار لكل `locationId` حتى لا يزعج فرد العائلة بإشعارات مكررة لنفس الموقع.
  Future<bool> showSharedLocationNotification({
    required String locationId,
    required String senderName,
    double? latitude,
    double? longitude,
    String? mapsUrl,
    DateTime? sentAt,
    String familyId = '',
    String fallbackBody = '',
  }) async {
    await initializeLocalNotifications();
    final cleanId = locationId.trim();
    if (cleanId.isNotEmpty && !_notifiedLocationIds.add(cleanId)) {
      return false;
    }

    final cleanName = CallNotificationPayload.sanitizeCallerName(senderName);
    final timePart = sentAt != null ? ' (${formatArabicDateTime(sentAt)})' : '';
    final coordsPart =
        (latitude != null && longitude != null && latitude.isFinite && longitude.isFinite)
            ? ' · ${formatCoordinatesText(latitude, longitude)}'
            : '';
    final bodyText = fallbackBody.trim().isNotEmpty
        ? fallbackBody.trim()
        : 'شارك $cleanName موقعه الحالي$timePart$coordsPart';

    final content = buildNotificationContent(
      CallNotificationState.locationShared,
      callerName: cleanName,
      fallbackBody: bodyText,
    );

    final payloadJson = jsonEncode(<String, dynamic>{
      'type': 'location_share',
      'state': CallNotificationState.locationShared.name,
      'requestId': cleanId,
      'locationId': cleanId,
      'callerName': cleanName,
      'familyId': familyId.trim(),
      if (mapsUrl != null && mapsUrl.trim().isNotEmpty) 'mapsUrl': mapsUrl.trim(),
      if (latitude != null) 'latitude': latitude,
      if (longitude != null) 'longitude': longitude,
    });

    const androidDetails = AndroidNotificationDetails(
      locationShareChannelId,
      locationShareChannelName,
      channelDescription: locationShareChannelDescription,
      importance: Importance.high,
      priority: Priority.high,
      category: AndroidNotificationCategory.navigation,
      ongoing: false,
      autoCancel: true,
      visibility: NotificationVisibility.public,
    );

    await _showNotification(
      id: locationNotificationIdFor(cleanId),
      title: content.title,
      body: content.body,
      details: const NotificationDetails(android: androidDetails),
      payload: payloadJson,
    );
    return true;
  }

  /// يحوّل [HelpRequestStatus] مباشرةً إلى تحديث واضح في شريط الإشعارات.
  Future<void> syncHelpRequestStatusToNotificationBar({
    required String requestId,
    required HelpRequestStatus status,
    String? peerName,
  }) async {
    switch (status) {
      case HelpRequestStatus.connected:
        await showActiveCallNotification(
          requestId: requestId,
          peerName: peerName ?? '',
        );
        break;
      case HelpRequestStatus.cancelled:
        await showCallStatusNotification(
          requestId: requestId,
          state: CallNotificationState.cancelled,
          peerName: peerName,
        );
        break;
      case HelpRequestStatus.ended:
        await showCallStatusNotification(
          requestId: requestId,
          state: CallNotificationState.ended,
          peerName: peerName,
        );
        break;
      case HelpRequestStatus.timeout:
        await showCallStatusNotification(
          requestId: requestId,
          state: CallNotificationState.missed,
          peerName: peerName,
        );
        break;
      case HelpRequestStatus.declined:
        await dismissIncomingCallNotification(requestId);
        await dismissActiveCallNotification(requestId);
        break;
      case HelpRequestStatus.pending:
      case HelpRequestStatus.accepted:
      case HelpRequestStatus.blindApproved:
        break;
    }
  }

  /// يزيل إشعار المكالمة الواردة (والإشعار الأصلي) فوراً.
  Future<void> dismissIncomingCallNotification(String? requestId) async {
    final cleanReqId = requestId?.trim() ?? '';
    await _cancelNotification(incomingNotificationIdFor(cleanReqId));
    if (_cancelNotificationOverride == null) {
      unawaited(IncomingCallBridge.instance.dismissIncomingCall(cleanReqId));
    }
  }

  /// يزيل إشعار المكالمة الجارية فوراً.
  Future<void> dismissActiveCallNotification(String? requestId) async {
    final cleanReqId = requestId?.trim() ?? '';
    await _cancelNotification(activeNotificationIdFor(cleanReqId));
  }

  String _resolveKnownCallerName(String requestId, String? candidate) {
    final trimmed = candidate?.trim() ?? '';
    if (trimmed.isNotEmpty &&
        trimmed != CallNotificationPayload.defaultCallerName) {
      return trimmed;
    }
    final cached = _callerNameByRequest[requestId];
    if (cached != null && cached.trim().isNotEmpty) {
      return cached.trim();
    }
    return CallNotificationPayload.defaultCallerName;
  }

  Future<void> _showNotification({
    required int id,
    required String title,
    required String body,
    required NotificationDetails details,
    String? payload,
  }) async {
    try {
      if (_showNotificationOverride != null) {
        await _showNotificationOverride(id, title, body, details, payload);
        return;
      }
      if (kIsWeb) return;
      await _localNotifications.show(
        id,
        title,
        body,
        details,
        payload: payload,
      );
    } catch (e) {
      debugPrint('[FCM] showNotification($id) skipped: $e');
    }
  }

  Future<void> _cancelNotification(int id) async {
    try {
      if (_cancelNotificationOverride != null) {
        await _cancelNotificationOverride(id);
        return;
      }
      if (kIsWeb) return;
      await _localNotifications.cancel(id);
    } catch (e) {
      debugPrint('[FCM] cancelNotification($id) skipped: $e');
    }
  }

  void dispose() {
    _tokenRefreshSub?.cancel();
    _authStateSub?.cancel();
    _onMessageSub?.cancel();
    _onMessageOpenedAppSub?.cancel();
    if (!_interactionController.isClosed) {
      _interactionController.close();
    }
    if (!_foregroundPayloadController.isClosed) {
      _foregroundPayloadController.close();
    }
  }
}
