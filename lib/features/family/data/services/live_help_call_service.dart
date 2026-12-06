import 'dart:async';
import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../../config/api_keys.dart';
import '../../../../core/app_contracts.dart';
import '../../../../core/services/camera_helper.dart';
import '../../../../core/services/offline_voice_command_service.dart';
import '../../../../core/services/tts_haptic_service.dart';
import '../family_remote_repository.dart';
import 'fcm_call_notification_service.dart';
import 'incoming_call_bridge.dart';

/// بيانات المكالمة الجارية للعودة إليها بسلاسة عند تصغير شاشة المكالمة.
class ActiveCallMetadata {
  const ActiveCallMetadata({
    required this.request,
    required this.isBlindUser,
    required this.peerName,
  });

  final HelpRequestModel request;
  final bool isBlindUser;
  final String peerName;
}

/// حالات الاتصال في جلسة المساعدة المرئية المباشرة.
enum CallConnectionState {
  idle,
  waitingApproval,
  connecting,
  connected,
  reconnecting,
  disconnected,
  failed,
}

/// تصنيف أخطاء الاتصال في Agora لتتبع السبب داخلياً دون إظهار تفاصيل تقنية للمستخدم.
enum CallFailureKind {
  none,
  permissionDenied,
  authOrToken,
  helperUnreachable,
  networkRelayTimeout,
  unknown,
}

/// خدمة البث المباشر (كاميرا الكفيف الخلفية + صوت ثنائي الاتجاه عبر Agora).
///
/// تعتمد استراتيجية **الاتصال المباشر أولاً (Direct-First)** عبر
/// [CloudProxyType.noneProxy] بمهلة 11 ثانية، وتنتقل تلقائياً وبسلاسة عند
/// التعثر إلى **Agora Cloud Proxy** (`udpProxy` ثم `tcpProxy`) بمهلة 15 ثانية
/// لضمان العمل على الشبكات المحلية المقيدة بدون الحاجة إلى VPN.
class LiveHelpCallService {
  LiveHelpCallService({
    TtsHapticService? tts,
    FamilyRemoteRepository? repository,
    http.Client? httpClient,
    RtcEngine Function()? engineFactory,
    Future<bool> Function({required bool requireCamera})? permissionChecker,
    Future<bool> Function({required bool requireCamera})?
        permissionStatusChecker,
    Future<bool> Function()? settingsOpener,
    Future<void> Function()? beforeJoinAudioCleanup,
    Future<void> Function(bool enable)? wakelockHandler,
    Future<void> Function(String requestId, HelpRequestStatus status)?
        statusUpdater,
    String? tokenServerUrlOverride,
    Duration directAttemptTimeout = defaultDirectAttemptTimeout,
    Duration proxyAttemptTimeout = defaultProxyAttemptTimeout,
    Duration tokenFetchTimeout = defaultTokenFetchTimeout,
    int tokenFetchMaxRetries = defaultTokenFetchMaxRetries,
    Duration tokenRetryBackoff = defaultTokenRetryBackoff,
  })  : _tts = tts ?? TtsHapticService.instance,
        _repo = repository,
        _httpClient = httpClient,
        _engineFactory = engineFactory ?? createAgoraRtcEngine,
        _permissionChecker = permissionChecker,
        _permissionStatusChecker = permissionStatusChecker,
        _settingsOpener = settingsOpener,
        _beforeJoinAudioCleanup = beforeJoinAudioCleanup,
        _wakelockHandler = wakelockHandler,
        _statusUpdater = statusUpdater,
        _tokenServerUrlOverride = tokenServerUrlOverride,
        _directAttemptTimeout = directAttemptTimeout,
        _proxyAttemptTimeout = proxyAttemptTimeout,
        _tokenFetchTimeout = tokenFetchTimeout,
        _tokenFetchMaxRetries = tokenFetchMaxRetries,
        _tokenRetryBackoff = tokenRetryBackoff;

  /// الرسالة العربية الهادئة والموحدة التي تُعرض وتُنطق للمستخدم عند تعذّر المكالمة.
  static const String genericCallFailureMessage =
      'تعذّر بدء المكالمة المرئية حالياً. تأكد من قوة الإنترنت وحاول مجدداً.';

  /// مهلة المحاولة الأولى (الاتصال المباشر بدون فرض Proxy): 11 ثانية (ضمن 10-12 ثانية).
  static const Duration defaultDirectAttemptTimeout = Duration(seconds: 11);

  /// مهلة المحاولة الاحتياطية عبر Agora Cloud Proxy: 15 ثانية.
  static const Duration defaultProxyAttemptTimeout = Duration(seconds: 15);

  /// مهلة طلب التوكن من خادم Render: 18 ثانية (ضمن 15-20 ثانية) مع حتى محاولتي إعادة.
  static const Duration defaultTokenFetchTimeout = Duration(seconds: 18);
  static const int defaultTokenFetchMaxRetries = 2;
  static const Duration defaultTokenRetryBackoff = Duration(milliseconds: 900);

  /// إعدادات البث عالي الدقة (720p HD) للكفيف مع الحفاظ على وضوح الصورة وتقليل الضوضاء.
  static const VideoDimensions hdVideoDimensions = VideoDimensions(
    width: 1280,
    height: 720,
  );
  static const int hdVideoFrameRate = 20;

  static const VideoEncoderConfiguration blindHdVideoEncoderConfig =
      VideoEncoderConfiguration(
    dimensions: hdVideoDimensions,
    frameRate: hdVideoFrameRate,
    bitrate: standardBitrate,
    degradationPreference: DegradationPreference.maintainQuality,
    orientationMode: OrientationMode.orientationModeAdaptive,
  );

  static const CameraCapturerConfiguration blindHdCameraCapturerConfig =
      CameraCapturerConfiguration(
    cameraDirection: CameraDirection.cameraRear,
    format: VideoFormat(
      width: 1280,
      height: 720,
      fps: hdVideoFrameRate,
    ),
  );

  static const VideoDenoiserOptions fastVideoDenoiserOptions =
      VideoDenoiserOptions(
    mode: VideoDenoiserMode.videoDenoiserAuto,
    level: VideoDenoiserLevel.videoDenoiserLevelFast,
  );

  /// ترتيب محاولات النقل: اتصال مباشر أولاً -> وسيط UDP -> وسيط TCP.
  static const List<CloudProxyType> _transportFallbackOrder = <CloudProxyType>[
    CloudProxyType.noneProxy,
    CloudProxyType.udpProxy,
    CloudProxyType.tcpProxy,
  ];

  final TtsHapticService _tts;
  final FamilyRemoteRepository? _repo;
  final http.Client? _httpClient;
  final RtcEngine Function() _engineFactory;
  final Future<bool> Function({required bool requireCamera})? _permissionChecker;
  final Future<bool> Function({required bool requireCamera})?
      _permissionStatusChecker;
  final Future<bool> Function()? _settingsOpener;
  final Future<void> Function()? _beforeJoinAudioCleanup;
  final Future<void> Function(bool enable)? _wakelockHandler;
  final Future<void> Function(String requestId, HelpRequestStatus status)?
      _statusUpdater;
  final String? _tokenServerUrlOverride;
  final Duration _directAttemptTimeout;
  final Duration _proxyAttemptTimeout;
  final Duration _tokenFetchTimeout;
  final int _tokenFetchMaxRetries;
  final Duration _tokenRetryBackoff;

  final StreamController<CallConnectionState> _connectionStateController =
      StreamController<CallConnectionState>.broadcast();
  final StreamController<bool> _cameraFacingController =
      StreamController<bool>.broadcast();
  final StreamController<bool> _localPreviewReadyController =
      StreamController<bool>.broadcast();
  final ValueNotifier<int> _uiRevision = ValueNotifier<int>(0);

  RtcEngine? _engine;
  ActiveCallMetadata? _activeCallMetadata;
  bool _isCallScreenVisible = false;
  Future<void>? _pendingEngineRelease;
  StreamSubscription<HelpRequestModel?>? _requestSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _torchSub;
  Timer? _attemptTimeoutTimer;

  CallConnectionState _currentState = CallConnectionState.idle;
  CallFailureKind _lastFailureKind = CallFailureKind.none;
  String? _lastErrorMessage;
  String? _lastTokenFetchError;
  String? _activeRequestId;
  String? _activeChannelId;
  String _effectiveAppId = '';
  String _activeToken = '';
  String _helperDisplayName = 'فرد العائلة';
  int _sessionEpoch = 0;
  int _activeProxyIndex = 0;
  int _expectedLeaveEvents = 0;
  CloudProxyType _activeCloudProxy = CloudProxyType.noneProxy;
  ConnectionStateType _lastAgoraState =
      ConnectionStateType.connectionStateDisconnected;
  bool _isBlindUser = false;
  bool _isMuted = false;
  bool _isTorchOn = false;
  bool _isFrontCamera = false;
  bool _isSwitchingCamera = false;
  bool _isLocalPreviewReady = false;
  bool _isLeaving = false;
  bool _isDisposed = false;
  bool _blindMediaStarted = false;
  bool _announcedConnected = false;
  bool _hasJoinedOnce = false;
  bool _isConnectedToChannel = false;
  bool _isSwitchingTransport = false;
  bool _renewingExpiredToken = false;
  bool _permissionPermanentlyDenied = false;
  int? _remoteUid;

  FamilyRemoteRepository get _effectiveRepo =>
      _repo ?? FamilyRemoteRepository.instance;

  /// بث تغيّرات حالة الاتصال.
  Stream<CallConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  /// بث تغيّرات اتجاه الكاميرا (`false` = الخلفية الافتراضية، `true` = الأمامية).
  Stream<bool> get isFrontCameraStream => _cameraFacingController.stream;

  /// بث تغيّرات جهوزية معاينة الكاميرا المحلية للكفيف.
  Stream<bool> get localPreviewReadyStream =>
      _localPreviewReadyController.stream;

  /// إشعار خفيف يبث تغيّرات حالة المكالمة أو ظهور شاشة المكالمة للزر العائم العام.
  ValueListenable<int> get uiRevision => _uiRevision;

  CallConnectionState get currentState => _currentState;
  CallFailureKind get lastFailureKind => _lastFailureKind;
  bool get isPermissionDenied =>
      _lastFailureKind == CallFailureKind.permissionDenied;
  bool get isPermissionPermanentlyDenied =>
      isPermissionDenied && _permissionPermanentlyDenied;
  String? get lastErrorMessage => _lastErrorMessage;
  String? get lastTokenFetchError => _lastTokenFetchError;
  String? get activeRequestId => _activeRequestId;
  String? get activeChannelId => _activeChannelId;
  String get peerDisplayName => _helperDisplayName;
  bool get isBlindUser => _isBlindUser;
  ActiveCallMetadata? get activeCallMetadata => _activeCallMetadata;
  bool get isCallScreenVisible => _isCallScreenVisible;

  /// هل توجد مكالمة Agora جارية أو قيد الاتصال حالياً؟
  bool get hasActiveCall =>
      !_isDisposed &&
      !_isLeaving &&
      (_currentState == CallConnectionState.waitingApproval ||
          _currentState == CallConnectionState.connecting ||
          _currentState == CallConnectionState.connected ||
          _currentState == CallConnectionState.reconnecting);

  /// هل يجب عرض الزر العائم «مكالمة عون جارية • اضغط للعودة» فوق التطبيق؟
  bool get shouldShowFloatingReturnButton =>
      hasActiveCall && !_isCallScreenVisible && _activeCallMetadata != null;

  void _bumpUiRevision() {
    if (!_isDisposed) {
      _uiRevision.value++;
    }
  }

  /// يوثّق بيانات المكالمة الجارية لتسهيل العودة إلى شاشتها بعد التصغير.
  void registerActiveCallMetadata(ActiveCallMetadata metadata) {
    _activeCallMetadata = metadata;
    _bumpUiRevision();
  }

  /// يحدّث حالة ظهور شاشة المكالمة (مفتوحة أم مصغّرة في الخلفية).
  void setCallScreenVisible(bool visible) {
    if (_isCallScreenVisible == visible) return;
    _isCallScreenVisible = visible;
    _bumpUiRevision();
  }

  /// مثيل محرك Agora النشط للقراءة فقط دون تسريب الحالة الداخلية القابلة للتعديل.
  RtcEngine? get engine => (_isDisposed || _isLeaving) ? null : _engine;

  /// هل معاينة الكاميرا المحلية للكفيف مفعّلة وجاهزة للعرض عبر `AgoraVideoView`؟
  bool get isLocalPreviewReady =>
      _isLocalPreviewReady &&
      _isBlindUser &&
      !_isDisposed &&
      !_isLeaving &&
      _engine != null;

  int? get remoteUid => _remoteUid;
  bool get isMuted => _isMuted;
  bool get isTorchOn => _isTorchOn;
  bool get isFrontCamera => _isFrontCamera;
  bool get isSwitchingCamera => _isSwitchingCamera;
  CloudProxyType get activeCloudProxy => _activeCloudProxy;
  bool get usingCloudProxy => _activeCloudProxy != CloudProxyType.noneProxy;
  bool get usingTcpCloudProxy => _activeCloudProxy == CloudProxyType.tcpProxy;
  bool get _hasNextTransportFallback =>
      _activeProxyIndex + 1 < _transportFallbackOrder.length;

  /// يجلب توكن Agora ديناميكياً من خادم التوكن على Render.
  ///
  /// يرسل طلب `GET` بمهلة 18 ثانية ويعيد المحاولة تلقائياً حتى مرتين (إجمالي 3 محاولات)
  /// مع فاصل زمني تصاعدي قصير لتجاوز إيقاظ الخادم البارد (Cold Start) على Render.
  Future<String?> fetchAgoraToken(
    String channelName, {
    int uid = 0,
    int? expectedEpoch,
  }) async {
    _lastTokenFetchError = null;
    final cleanChannel = channelName.trim();
    if (cleanChannel.isEmpty) {
      _lastTokenFetchError = genericCallFailureMessage;
      debugPrint('LiveHelpCallService.fetchAgoraToken: channelName is empty');
      return null;
    }

    final baseUrl =
        (_tokenServerUrlOverride ?? ApiKeys.agoraTokenServerUrl).trim();
    if (baseUrl.isEmpty) {
      _lastTokenFetchError = genericCallFailureMessage;
      debugPrint(
        'LiveHelpCallService.fetchAgoraToken: ApiKeys.agoraTokenServerUrl is empty',
      );
      return null;
    }

    final uri = Uri.parse(
      '$baseUrl?channelName=${Uri.encodeComponent(cleanChannel)}&uid=$uid',
    );
    final totalAttempts = 1 + _tokenFetchMaxRetries;

    for (var attempt = 1; attempt <= totalAttempts; attempt++) {
      if (_isDisposed ||
          _isLeaving ||
          (expectedEpoch != null && expectedEpoch != _sessionEpoch)) {
        return null;
      }

      try {
        debugPrint(
          'LiveHelpCallService.fetchAgoraToken: GET $uri '
          '(attempt $attempt/$totalAttempts, timeout=${_tokenFetchTimeout.inSeconds}s)',
        );
        final response = await (_httpClient != null
                ? _httpClient.get(
                    uri,
                    headers: const <String, String>{
                      'Accept': 'application/json',
                    },
                  )
                : http.get(
                    uri,
                    headers: const <String, String>{
                      'Accept': 'application/json',
                    },
                  ))
            .timeout(_tokenFetchTimeout);

        if (_isDisposed ||
            _isLeaving ||
            (expectedEpoch != null && expectedEpoch != _sessionEpoch)) {
          return null;
        }

        if (response.statusCode == 200) {
          final dynamic decoded = jsonDecode(response.body);
          final dynamic rawToken = decoded is Map ? decoded['token'] : null;
          final token = rawToken is String ? rawToken.trim() : '';

          if (token.isNotEmpty) {
            _lastTokenFetchError = null;
            debugPrint(
              'LiveHelpCallService.fetchAgoraToken: token received '
              '(channel=$cleanChannel, uid=$uid, length=${token.length}, attempt=$attempt)',
            );
            return token;
          }

          debugPrint(
            'LiveHelpCallService.fetchAgoraToken: empty token in JSON response '
            '(attempt $attempt/$totalAttempts)',
          );
          if (attempt < totalAttempts) {
            await Future<void>.delayed(_tokenRetryBackoff * attempt);
            continue;
          }
          _lastTokenFetchError = genericCallFailureMessage;
          return null;
        }

        final isTemporaryError = response.statusCode == 408 ||
            response.statusCode == 425 ||
            response.statusCode == 429 ||
            response.statusCode >= 500;
        debugPrint(
          'LiveHelpCallService.fetchAgoraToken: HTTP ${response.statusCode} '
          '(attempt $attempt/$totalAttempts, temporary=$isTemporaryError)',
        );

        if (isTemporaryError && attempt < totalAttempts) {
          await Future<void>.delayed(_tokenRetryBackoff * attempt);
          continue;
        }

        _lastTokenFetchError = genericCallFailureMessage;
        return null;
      } on TimeoutException {
        debugPrint(
          'LiveHelpCallService.fetchAgoraToken: timed out after '
          '${_tokenFetchTimeout.inSeconds}s '
          '(attempt $attempt/$totalAttempts)',
        );
        if (attempt < totalAttempts) {
          await Future<void>.delayed(_tokenRetryBackoff * attempt);
          continue;
        }
        _lastTokenFetchError = genericCallFailureMessage;
        return null;
      } on FormatException catch (e) {
        debugPrint(
          'LiveHelpCallService.fetchAgoraToken: invalid JSON ($e) '
          '(attempt $attempt/$totalAttempts)',
        );
        if (attempt < totalAttempts) {
          await Future<void>.delayed(_tokenRetryBackoff * attempt);
          continue;
        }
        _lastTokenFetchError = genericCallFailureMessage;
        return null;
      } on http.ClientException catch (e) {
        debugPrint(
          'LiveHelpCallService.fetchAgoraToken: HTTP client error ($e) '
          '(attempt $attempt/$totalAttempts)',
        );
        if (attempt < totalAttempts) {
          await Future<void>.delayed(_tokenRetryBackoff * attempt);
          continue;
        }
        _lastTokenFetchError = genericCallFailureMessage;
        return null;
      } catch (e) {
        debugPrint(
          'LiveHelpCallService.fetchAgoraToken: unexpected error ($e) '
          '(attempt $attempt/$totalAttempts)',
        );
        if (attempt < totalAttempts) {
          await Future<void>.delayed(_tokenRetryBackoff * attempt);
          continue;
        }
        _lastTokenFetchError = genericCallFailureMessage;
        return null;
      }
    }

    _lastTokenFetchError = genericCallFailureMessage;
    return null;
  }

  void _emitState(CallConnectionState state) {
    _currentState = state;
    if (state == CallConnectionState.disconnected ||
        state == CallConnectionState.idle) {
      _activeCallMetadata = null;
      _isCallScreenVisible = false;
    }
    if (!_isDisposed && !_connectionStateController.isClosed) {
      _connectionStateController.add(state);
    }
    _bumpUiRevision();
  }

  void _cancelWatchdogs() {
    _attemptTimeoutTimer?.cancel();
    _attemptTimeoutTimer = null;
  }

  void _releaseCurrentEngineInBackground() {
    _emitLocalPreviewReady(false);
    final engine = _engine;
    _engine = null;
    if (engine != null) {
      final releaseFuture = _releaseEngineInstance(engine);
      _pendingEngineRelease = releaseFuture.whenComplete(() {
        if (identical(_pendingEngineRelease, releaseFuture)) {
          _pendingEngineRelease = null;
        }
      });
      unawaited(releaseFuture);
    }
    unawaited(_disableWakelock());
  }

  void _recordFailure(
    CallFailureKind kind,
    String arabicMessage, {
    bool speak = true,
  }) {
    if (_isDisposed || _isLeaving) return;
    final alreadyFailedWithSameMessage = _currentState ==
            CallConnectionState.failed &&
        _lastErrorMessage == arabicMessage;
    _lastFailureKind = kind;
    _lastErrorMessage = arabicMessage;
    _cancelWatchdogs();
    _emitState(CallConnectionState.failed);
    if (speak && !alreadyFailedWithSameMessage) {
      unawaited(_tts.feedback(arabicMessage, kind: HapticKind.warning));
    }
  }

  void _emitCameraFacing(bool isFront) {
    _isFrontCamera = isFront;
    if (!_cameraFacingController.isClosed) {
      _cameraFacingController.add(isFront);
    }
  }

  void _emitLocalPreviewReady(bool ready) {
    if (_isLocalPreviewReady == ready) return;
    _isLocalPreviewReady = ready;
    if (!_isDisposed && !_localPreviewReadyController.isClosed) {
      _localPreviewReadyController.add(ready);
    }
  }

  void _resetTransportState() {
    _cancelWatchdogs();
    _activeProxyIndex = 0;
    _activeCloudProxy = CloudProxyType.noneProxy;
    _expectedLeaveEvents = 0;
    _hasJoinedOnce = false;
    _isConnectedToChannel = false;
    _isSwitchingTransport = false;
    _isSwitchingCamera = false;
    _emitLocalPreviewReady(false);
    _emitCameraFacing(false);
    _renewingExpiredToken = false;
    _lastAgoraState = ConnectionStateType.connectionStateDisconnected;
    _remoteUid = null;
  }

  /// انضمام الكفيف إلى جلسة المساعدة المباشرة.
  Future<void> joinAsBlindUser({
    required String channelId,
    required String appId,
    String? requestId,
    String? helperName,
    bool alreadyApproved = false,
  }) async {
    if (_isDisposed) return;
    final sessionEpoch = ++_sessionEpoch;
    _isBlindUser = true;
    _isLeaving = false;
    _blindMediaStarted = false;
    _announcedConnected = false;
    _resetTransportState();
    _lastFailureKind = CallFailureKind.none;
    _lastErrorMessage = null;
    _lastTokenFetchError = null;
    _activeChannelId = channelId;
    _activeRequestId = requestId;
    _activeToken = '';
    if (helperName != null && helperName.trim().isNotEmpty) {
      _helperDisplayName = helperName.trim();
    }

    final resolvedAppId = _resolveAppId(appId);
    if (resolvedAppId == null) {
      await _notifyMissingAppId();
      return;
    }
    _effectiveAppId = resolvedAppId;

    if (alreadyApproved) {
      _emitState(CallConnectionState.connecting);
    }

    // إيقاف الاستماع الصوتي وتحرير الميكروفون تماماً قبل بدء مكالمة Agora.
    await _runBeforeJoinAudioCleanup();
    if (_isDisposed || _isLeaving || sessionEpoch != _sessionEpoch) return;

    final hasPermissions = await _ensurePermissions(requireCamera: true);
    if (!hasPermissions ||
        _isDisposed ||
        _isLeaving ||
        sessionEpoch != _sessionEpoch) {
      return;
    }

    if (alreadyApproved) {
      if (requestId != null && requestId.isNotEmpty) {
        _listenForBlindSessionEndAndTorch(requestId);
      }
      _blindMediaStarted = true;
      await _startBlindAgoraSession(
        channelId: channelId,
        appId: resolvedAppId,
        requestId: requestId ?? '',
        expectedEpoch: sessionEpoch,
      );
      return;
    }

    if (requestId != null && requestId.isNotEmpty) {
      _listenForBlindApprovalAndTorch(requestId);
      return;
    }

    await _tts.feedback(
      'بانتظار موافقة الكفيف على مشاركة الكاميرا قبل بدء البث.',
      kind: HapticKind.warning,
    );
    _emitState(CallConnectionState.waitingApproval);
  }

  /// انضمام فرد العائلة (المساعد) للاستماع والتحدث ومشاهدة بث الكفيف.
  Future<void> joinAsFamilyHelper({
    required String channelId,
    required String appId,
    String? requestId,
    String? peerName,
  }) async {
    if (_isDisposed) return;
    final sessionEpoch = ++_sessionEpoch;
    _isBlindUser = false;
    _isLeaving = false;
    _announcedConnected = false;
    _resetTransportState();
    _lastFailureKind = CallFailureKind.none;
    _lastErrorMessage = null;
    _lastTokenFetchError = null;
    _activeChannelId = channelId;
    _activeRequestId = requestId;
    _activeToken = '';
    if (peerName != null && peerName.trim().isNotEmpty) {
      _helperDisplayName = peerName.trim();
    }

    final resolvedAppId = _resolveAppId(appId);
    if (resolvedAppId == null) {
      await _notifyMissingAppId();
      return;
    }
    _effectiveAppId = resolvedAppId;
    // تحديث الحالة فوراً قبل أول await حتى لا تغلق شاشة الفيديو بسبب حالة disconnected السابقة.
    _emitState(CallConnectionState.connecting);

    // إيقاف الاستماع الصوتي وتحرير الميكروفون تماماً قبل قبول/بدء مكالمة Agora.
    await _runBeforeJoinAudioCleanup();
    if (_isDisposed || _isLeaving || sessionEpoch != _sessionEpoch) return;

    final hasPermissions = await _ensurePermissions(requireCamera: false);
    if (!hasPermissions ||
        _isDisposed ||
        _isLeaving ||
        sessionEpoch != _sessionEpoch) {
      return;
    }

    if (requestId != null && requestId.isNotEmpty) {
      _listenForHelperSessionEnd(requestId);
    }

    await _startHelperAgoraSession(
      channelId: channelId,
      appId: resolvedAppId,
      expectedEpoch: sessionEpoch,
    );
  }

  void _listenForHelperSessionEnd(String requestId) {
    _requestSub?.cancel();
    try {
      _requestSub = _effectiveRepo.streamHelpRequest(requestId).listen(
        (model) {
          if (_isDisposed || _isLeaving || model == null) return;
          if (model.status == HelpRequestStatus.ended ||
              model.status == HelpRequestStatus.cancelled ||
              model.status == HelpRequestStatus.timeout ||
              model.status == HelpRequestStatus.declined) {
            unawaited(
              FcmCallNotificationService.instance
                  .syncHelpRequestStatusToNotificationBar(
                requestId: model.requestId,
                status: model.status,
                peerName: _helperDisplayName,
              ),
            );
            leaveCallInBackground(
              updateFirestore: false,
              announceEnded: true,
            );
          }
        },
        onError: (Object e) {
          debugPrint('LiveHelpCallService helper request stream error: $e');
        },
      );
    } catch (e) {
      debugPrint('LiveHelpCallService helper request stream skipped: $e');
    }
  }

  Future<void> toggleMute(bool mute) async {
    _isMuted = mute;
    try {
      await _engine?.muteLocalAudioStream(mute);
    } catch (e) {
      debugPrint('LiveHelpCallService.toggleMute failed: $e');
    }
  }

  Future<void> setTorchEnabled(bool enabled) async {
    _isTorchOn = enabled;
    if (_isBlindUser) {
      try {
        await _engine?.setCameraTorchOn(enabled);
      } catch (e) {
        debugPrint('LiveHelpCallService.setCameraTorchOn failed: $e');
      }
    }

    final reqId = _activeRequestId;
    if (reqId != null && reqId.isNotEmpty) {
      try {
        await _effectiveRepo.setTorchEnabled(reqId, enabled);
      } catch (e) {
        debugPrint('LiveHelpCallService.setTorchEnabled Firestore failed: $e');
      }
    }
  }

  /// يبدّل بأمان بين الكاميرا الخلفية (الافتراضية) والأمامية أثناء المكالمة المرئية النشطة،
  /// مع الحماية من التبديل السريع المتكرر أو استدعاء محرك غير مهيأ/محرّر،
  /// وإعلان التغيير صوتياً واهتزازياً عبر [TtsHapticService].
  Future<bool> switchCamera({bool announce = true}) async {
    if (_isDisposed || _isLeaving || _isSwitchingCamera) return false;
    final engine = _engine;
    if (engine == null || !_isBlindUser) {
      if (announce && !_isDisposed && !_isLeaving) {
        unawaited(
          _tts.feedback(
            'الكاميرا غير جاهزة للتبديل حالياً.',
            kind: HapticKind.warning,
          ),
        );
      }
      return false;
    }
    if (_currentState != CallConnectionState.connected &&
        _currentState != CallConnectionState.reconnecting) {
      if (announce && !_isDisposed && !_isLeaving) {
        unawaited(
          _tts.feedback(
            'انتظر حتى يتم الاتصال قبل تبديل الكاميرا.',
            kind: HapticKind.warning,
          ),
        );
      }
      return false;
    }

    final sessionEpoch = _sessionEpoch;
    _isSwitchingCamera = true;
    try {
      await engine.switchCamera();
      if (_isDisposed ||
          _isLeaving ||
          sessionEpoch != _sessionEpoch ||
          !identical(_engine, engine)) {
        return false;
      }

      final nextIsFront = !_isFrontCamera;
      _emitCameraFacing(nextIsFront);

      // الكاميرا الأمامية لا تدعم الفلاش الخلفي؛ نعيد ضبط حالة الكشاف بهدوء.
      if (nextIsFront && _isTorchOn) {
        _isTorchOn = false;
      }

      if (announce) {
        unawaited(
          _tts.feedback(
            nextIsFront
                ? 'تم التبديل إلى الكاميرا الأمامية'
                : 'تم التبديل إلى الكاميرا الخلفية',
            kind: HapticKind.tap,
          ),
        );
      }
      return true;
    } catch (e) {
      debugPrint('LiveHelpCallService.switchCamera failed: $e');
      if (announce && !_isDisposed && !_isLeaving) {
        unawaited(
          _tts.feedback(
            'تعذر تبديل الكاميرا حالياً.',
            kind: HapticKind.warning,
          ),
        );
      }
      return false;
    } finally {
      if (sessionEpoch == _sessionEpoch) {
        _isSwitchingCamera = false;
      }
    }
  }

  /// إنهاء فوري غير حاجب للواجهة: يوقف الصوت ويحرّر الحالة فوراً،
  /// ويجري `leaveChannel()` و `release()` وتحديث Firestore في الخلفية بأمان.
  void leaveCallInBackground({
    String? requestIdOverride,
    HelpRequestStatus status = HelpRequestStatus.ended,
    bool updateFirestore = true,
    bool stopAudioImmediately = true,
    bool announceEnded = false,
  }) {
    if (_isDisposed) return;

    final reqId = (requestIdOverride != null &&
            requestIdOverride.trim().isNotEmpty)
        ? requestIdOverride.trim()
        : _activeRequestId;
    final engine = _engine;
    final hadActiveSession = engine != null ||
        _activeChannelId != null ||
        _activeRequestId != null ||
        _requestSub != null ||
        _torchSub != null ||
        _currentState == CallConnectionState.connecting ||
        _currentState == CallConnectionState.connected ||
        _currentState == CallConnectionState.reconnecting ||
        _currentState == CallConnectionState.waitingApproval;

    if (_isLeaving && !hadActiveSession && reqId == null) return;

    _isLeaving = true;
    final cleanupEpoch = ++_sessionEpoch;
    _cancelWatchdogs();

    final requestSub = _requestSub;
    _requestSub = null;
    final torchSub = _torchSub;
    _torchSub = null;

    final releasedChannel = _activeChannelId;
    _engine = null;
    _activeCallMetadata = null;
    _isCallScreenVisible = false;
    _activeRequestId = null;
    _activeChannelId = null;
    _activeToken = '';
    _lastTokenFetchError = null;
    _remoteUid = null;
    _blindMediaStarted = false;
    _announcedConnected = false;
    _hasJoinedOnce = false;
    _isConnectedToChannel = false;
    _isSwitchingTransport = false;
    _isSwitchingCamera = false;
    _emitLocalPreviewReady(false);
    _emitCameraFacing(false);
    _renewingExpiredToken = false;
    _expectedLeaveEvents = 0;
    _activeProxyIndex = 0;
    _activeCloudProxy = CloudProxyType.noneProxy;
    _lastAgoraState = ConnectionStateType.connectionStateDisconnected;
    _isTorchOn = false;
    _isMuted = false;

    if (releasedChannel != null && releasedChannel.isNotEmpty) {
      IncomingCallBridge.instance.releaseCallNavigation(releasedChannel);
    }

    if (stopAudioImmediately) {
      unawaited(_tts.stop());
    }

    _emitState(CallConnectionState.disconnected);

    unawaited(
      _performBackgroundCleanup(
        cleanupEpoch: cleanupEpoch,
        engine: engine,
        requestSub: requestSub,
        torchSub: torchSub,
        requestId: updateFirestore ? reqId : null,
        status: status,
        announceEnded: announceEnded,
      ),
    );
  }

  /// واجهة متوافقة لإنهاء المكالمة بشكل فوري دون تجميد واجهة المستخدم.
  Future<void> leaveCall({
    String? requestIdOverride,
    HelpRequestStatus status = HelpRequestStatus.ended,
    bool updateFirestore = true,
    bool announceEnded = false,
  }) async {
    leaveCallInBackground(
      requestIdOverride: requestIdOverride,
      status: status,
      updateFirestore: updateFirestore,
      announceEnded: announceEnded,
    );
  }

  Future<void> _performBackgroundCleanup({
    required int cleanupEpoch,
    required RtcEngine? engine,
    required StreamSubscription<HelpRequestModel?>? requestSub,
    required StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>?
        torchSub,
    required String? requestId,
    required HelpRequestStatus status,
    required bool announceEnded,
  }) async {
    try {
      if (requestSub != null) {
        unawaited(requestSub.cancel().catchError((Object _) {}));
      }
      if (torchSub != null) {
        unawaited(torchSub.cancel().catchError((Object _) {}));
      }

      final tasks = <Future<void>>[];

      if (engine != null) {
        final releaseFuture = _releaseEngineInstance(engine);
        _pendingEngineRelease = releaseFuture.whenComplete(() {
          if (identical(_pendingEngineRelease, releaseFuture)) {
            _pendingEngineRelease = null;
          }
        });
        tasks.add(releaseFuture);
      }

      tasks.add(_disableWakelock());

      if (requestId != null && requestId.isNotEmpty) {
        tasks.add(_updateRequestStatusSafe(requestId, status));
      }

      await Future.wait<void>(tasks);

      if (announceEnded && !_isDisposed && cleanupEpoch == _sessionEpoch) {
        unawaited(
          _tts.feedback('انتهت جلسة المساعدة.', kind: HapticKind.tap),
        );
      }
    } catch (e) {
      debugPrint('LiveHelpCallService._performBackgroundCleanup error: $e');
    } finally {
      if (cleanupEpoch == _sessionEpoch) {
        _isLeaving = false;
      }
    }
  }

  Future<void> _updateRequestStatusSafe(
    String requestId,
    HelpRequestStatus status,
  ) async {
    try {
      if (_statusUpdater != null) {
        await _statusUpdater(requestId, status);
      } else {
        await _effectiveRepo.updateRequestStatus(requestId, status);
      }
    } catch (e) {
      debugPrint(
        'LiveHelpCallService status update ($status) failed for $requestId: $e',
      );
    }
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _isLeaving = true;
    _sessionEpoch++;
    _cancelWatchdogs();

    _requestSub?.cancel();
    _requestSub = null;
    _torchSub?.cancel();
    _torchSub = null;

    final engine = _engine;
    _engine = null;
    _isLocalPreviewReady = false;
    if (engine != null) {
      unawaited(_releaseEngineInstance(engine));
    }
    unawaited(_disableWakelock());

    if (!_connectionStateController.isClosed) {
      _connectionStateController.close();
    }
    if (!_cameraFacingController.isClosed) {
      _cameraFacingController.close();
    }
    if (!_localPreviewReadyController.isClosed) {
      _localPreviewReadyController.close();
    }
    _activeCallMetadata = null;
    _isCallScreenVisible = false;
    _uiRevision.dispose();
  }

  // ---------------------------------------------------------------------------
  // منطق الخصوصية والاستماع لـ Firestore
  // ---------------------------------------------------------------------------

  void _listenForBlindApprovalAndTorch(String requestId) {
    _requestSub?.cancel();
    _emitState(CallConnectionState.waitingApproval);

    try {
      _requestSub = _effectiveRepo.streamHelpRequest(requestId).listen(
        (model) async {
          if (_isDisposed || _isLeaving || model == null) return;

          if (model.acceptedByName != null &&
              model.acceptedByName!.trim().isNotEmpty) {
            _helperDisplayName = model.acceptedByName!.trim();
          }

          if (model.status == HelpRequestStatus.pending ||
              model.status == HelpRequestStatus.accepted) {
            if (_currentState != CallConnectionState.waitingApproval) {
              _emitState(CallConnectionState.waitingApproval);
            }
            return;
          }

          if ((model.status == HelpRequestStatus.blindApproved ||
                  model.status == HelpRequestStatus.connected) &&
              !_blindMediaStarted) {
            _blindMediaStarted = true;
            final channel = model.agoraChannelId.isNotEmpty
                ? model.agoraChannelId
                : (_activeChannelId ?? '');
            await _startBlindAgoraSession(
              channelId: channel,
              appId: _effectiveAppId,
              requestId: requestId,
              expectedEpoch: _sessionEpoch,
            );
            return;
          }

          if (model.status == HelpRequestStatus.ended ||
              model.status == HelpRequestStatus.cancelled ||
              model.status == HelpRequestStatus.timeout ||
              model.status == HelpRequestStatus.declined) {
            unawaited(
              FcmCallNotificationService.instance
                  .syncHelpRequestStatusToNotificationBar(
                requestId: model.requestId,
                status: model.status,
                peerName: _helperDisplayName,
              ),
            );
            leaveCallInBackground(
              updateFirestore: false,
              announceEnded: true,
            );
          }
        },
        onError: (Object e) {
          debugPrint('LiveHelpCallService request stream error: $e');
        },
      );
    } catch (e) {
      debugPrint('LiveHelpCallService request stream skipped: $e');
    }

    _listenForTorchSync(requestId);
  }

  void _listenForBlindSessionEndAndTorch(String requestId) {
    _requestSub?.cancel();
    try {
      _requestSub = _effectiveRepo.streamHelpRequest(requestId).listen(
        (model) {
          if (_isDisposed || _isLeaving || model == null) return;
          if (model.acceptedByName != null &&
              model.acceptedByName!.trim().isNotEmpty) {
            _helperDisplayName = model.acceptedByName!.trim();
          }
          if (model.status == HelpRequestStatus.ended ||
              model.status == HelpRequestStatus.cancelled ||
              model.status == HelpRequestStatus.timeout ||
              model.status == HelpRequestStatus.declined) {
            unawaited(
              FcmCallNotificationService.instance
                  .syncHelpRequestStatusToNotificationBar(
                requestId: model.requestId,
                status: model.status,
                peerName: _helperDisplayName,
              ),
            );
            leaveCallInBackground(
              updateFirestore: false,
              announceEnded: true,
            );
          }
        },
        onError: (Object e) {
          debugPrint('LiveHelpCallService blind session stream error: $e');
        },
      );
    } catch (e) {
      debugPrint('LiveHelpCallService blind session stream skipped: $e');
    }

    _listenForTorchSync(requestId);
  }

  void _listenForTorchSync(String requestId) {
    _torchSub?.cancel();
    try {
      _torchSub = FirebaseFirestore.instance
          .collection('help_requests')
          .doc(requestId)
          .snapshots()
          .listen(
        (snap) async {
          if (_isDisposed || _isLeaving || !_isBlindUser || !snap.exists) {
            return;
          }
          final desiredTorch = snap.data()?['isTorchOn'] as bool? ?? false;
          if (desiredTorch != _isTorchOn) {
            _isTorchOn = desiredTorch;
            try {
              await _engine?.setCameraTorchOn(desiredTorch);
            } catch (e) {
              debugPrint('LiveHelpCallService torch sync failed: $e');
            }
          }
        },
        onError: (Object e) {
          debugPrint('LiveHelpCallService torch stream error: $e');
        },
      );
    } catch (e) {
      debugPrint('LiveHelpCallService torch stream setup skipped: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // تهيئة وتشغيل Agora: اتصال مباشر أولاً ثم التحويل التلقائي لـ Cloud Proxy
  // ---------------------------------------------------------------------------

  ChannelMediaOptions get _activeMediaOptions => _isBlindUser
      ? const ChannelMediaOptions(
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          publishCameraTrack: true,
          publishMicrophoneTrack: true,
          autoSubscribeAudio: true,
          autoSubscribeVideo: false,
        )
      : const ChannelMediaOptions(
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          publishCameraTrack: false,
          publishMicrophoneTrack: true,
          autoSubscribeAudio: true,
          autoSubscribeVideo: true,
        );

  Future<void> _joinChannelDirectFirst({
    required RtcEngine engine,
    required String channelId,
    required int expectedEpoch,
  }) async {
    _activeProxyIndex = 0;
    _activeCloudProxy = CloudProxyType.noneProxy;
    _isConnectedToChannel = false;
    _isSwitchingTransport = false;

    try {
      // المحاولة الأولى: اتصال مباشر بدون فرض Cloud Proxy.
      await engine.setCloudProxy(CloudProxyType.noneProxy);
      debugPrint(
        '[Agora][Transport] Attempt 1/3: Direct connection '
        '(CloudProxyType.noneProxy) '
        'role=${_isBlindUser ? "blind_caller" : "family_helper"} '
        'channel=$channelId',
      );
    } catch (e) {
      debugPrint(
        '[Agora][Transport] setCloudProxy(noneProxy) skipped: $e '
        '(proceeding with default direct mode)',
      );
    }

    if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) return;

    try {
      await engine.joinChannel(
        token: _activeToken,
        channelId: channelId,
        uid: 0,
        options: _activeMediaOptions,
      );
    } catch (e) {
      debugPrint(
        '[Agora][Transport] Direct joinChannel failed ($e); '
        'falling back to Cloud Proxy...',
      );
      await _advanceTransportFallback(
        reason: 'direct_join_exception',
        expectedEpoch: expectedEpoch,
      );
      return;
    }

    if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) return;
    await _enableWakelock();
    _armAttemptWatchdog(channelId: channelId, expectedEpoch: expectedEpoch);
  }

  void _armAttemptWatchdog({
    required String channelId,
    required int expectedEpoch,
  }) {
    _cancelWatchdogs();
    final activeProxy = _activeCloudProxy;
    final timeout = activeProxy == CloudProxyType.noneProxy
        ? _directAttemptTimeout
        : _proxyAttemptTimeout;
    _attemptTimeoutTimer = Timer(timeout, () {
      if (_isDisposed ||
          _isLeaving ||
          expectedEpoch != _sessionEpoch ||
          _isConnectedToChannel ||
          _isSwitchingTransport) {
        return;
      }
      debugPrint(
        '[Agora][Watchdog] Attempt '
        '${_activeProxyIndex + 1}/${_transportFallbackOrder.length} '
        '(${activeProxy.name}) timed out after ${timeout.inSeconds}s '
        '(agoraState=${_lastAgoraState.name}, channel=$channelId)',
      );
      unawaited(
        _advanceTransportFallback(
          reason: 'timeout_${activeProxy.name}',
          expectedEpoch: expectedEpoch,
        ),
      );
    });
  }

  Future<void> _advanceTransportFallback({
    required String reason,
    required int expectedEpoch,
  }) async {
    if (_isDisposed ||
        _isLeaving ||
        expectedEpoch != _sessionEpoch ||
        _isConnectedToChannel ||
        _isSwitchingTransport) {
      return;
    }

    _cancelWatchdogs();

    if (!_hasNextTransportFallback) {
      debugPrint(
        '[Agora][Transport] All transport attempts exhausted '
        '(lastProxy=${_activeCloudProxy.name}, reason=$reason, '
        'channel=$_activeChannelId). Failing cleanly.',
      );
      _blindMediaStarted = false;
      _releaseCurrentEngineInBackground();
      _recordFailure(
        CallFailureKind.networkRelayTimeout,
        genericCallFailureMessage,
      );
      return;
    }

    final engine = _engine;
    final channelId = _activeChannelId;
    if (engine == null || channelId == null || channelId.isEmpty) {
      _blindMediaStarted = false;
      _recordFailure(
        CallFailureKind.networkRelayTimeout,
        genericCallFailureMessage,
      );
      return;
    }

    _isSwitchingTransport = true;
    _activeProxyIndex++;
    final nextProxy = _transportFallbackOrder[_activeProxyIndex];
    _activeCloudProxy = nextProxy;
    _emitState(
      _hasJoinedOnce
          ? CallConnectionState.reconnecting
          : CallConnectionState.connecting,
    );

    debugPrint(
      '[Agora][Transport] Switching to fallback '
      '${_activeProxyIndex + 1}/${_transportFallbackOrder.length} '
      '(${nextProxy.name}) due to "$reason" '
      'role=${_isBlindUser ? "blind_caller" : "family_helper"} '
      'channel=$channelId',
    );

    try {
      // وفق توثيق Agora SDK: الخروج من القناة أولاً ثم إعادة الضبط إلى noneProxy قبل التبديل.
      _expectedLeaveEvents++;
      try {
        await engine.leaveChannel();
      } catch (e) {
        if (_expectedLeaveEvents > 0) _expectedLeaveEvents--;
        debugPrint(
          '[Agora][Transport] leaveChannel before ${nextProxy.name} skipped: $e',
        );
      }

      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) return;

      await engine.setCloudProxy(CloudProxyType.noneProxy);
      await engine.setCloudProxy(nextProxy);

      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) return;

      await engine.joinChannel(
        token: _activeToken,
        channelId: channelId,
        uid: 0,
        options: _activeMediaOptions,
      );

      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) return;

      _isSwitchingTransport = false;
      _armAttemptWatchdog(channelId: channelId, expectedEpoch: expectedEpoch);
    } catch (e) {
      debugPrint(
        '[Agora][Transport] Fallback ${nextProxy.name} setup/join failed ($e); '
        'advancing to next fallback stage.',
      );
      _isSwitchingTransport = false;
      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) return;
      await _advanceTransportFallback(
        reason: 'exception_${nextProxy.name}',
        expectedEpoch: expectedEpoch,
      );
    } finally {
      if (expectedEpoch == _sessionEpoch) {
        _isSwitchingTransport = false;
      }
    }
  }

  Future<void> _startBlindAgoraSession({
    required String channelId,
    required String appId,
    required String requestId,
    required int expectedEpoch,
  }) async {
    if (channelId.isEmpty) {
      _blindMediaStarted = false;
      _recordFailure(CallFailureKind.unknown, genericCallFailureMessage);
      return;
    }

    _activeChannelId = channelId;
    _emitState(CallConnectionState.connecting);
    try {
      await _runBeforeJoinAudioCleanup();
      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) {
        _blindMediaStarted = false;
        return;
      }

      final token = await fetchAgoraToken(
        channelId,
        uid: 0,
        expectedEpoch: expectedEpoch,
      );
      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) {
        _blindMediaStarted = false;
        return;
      }
      if (token == null || token.trim().isEmpty) {
        _blindMediaStarted = false;
        _recordFailure(CallFailureKind.authOrToken, genericCallFailureMessage);
        return;
      }
      _activeToken = token.trim();

      final engine = await _createAndInitEngine(
        appId,
        expectedEpoch: expectedEpoch,
      );
      if (engine == null) {
        _blindMediaStarted = false;
        return;
      }
      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) {
        _blindMediaStarted = false;
        if (identical(_engine, engine)) {
          _engine = null;
          unawaited(_releaseEngineInstance(engine));
        }
        return;
      }

      await engine.setChannelProfile(
        ChannelProfileType.channelProfileCommunication,
      );
      await engine.enableAudio();
      await _configureSpeechAudioSafe(engine);
      final previewStarted = await _startLocalPreviewSafe(engine);

      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) {
        _blindMediaStarted = false;
        _emitLocalPreviewReady(false);
        if (identical(_engine, engine)) {
          _engine = null;
          unawaited(_releaseEngineInstance(engine));
        }
        return;
      }

      _emitLocalPreviewReady(previewStarted);

      await _joinChannelDirectFirst(
        engine: engine,
        channelId: channelId,
        expectedEpoch: expectedEpoch,
      );
    } catch (e) {
      debugPrint('LiveHelpCallService._startBlindAgoraSession failed: $e');
      if (expectedEpoch != _sessionEpoch || _isDisposed || _isLeaving) return;
      _blindMediaStarted = false;
      _emitLocalPreviewReady(false);
      final engine = _engine;
      _engine = null;
      if (engine != null) {
        unawaited(_releaseEngineInstance(engine));
      }
      unawaited(_disableWakelock());
      _recordFailure(
        CallFailureKind.networkRelayTimeout,
        genericCallFailureMessage,
      );
    }
  }

  /// يضبط ملف الصوت المحسّن للحديث الواضح مع مكبر الصوت وإلغاء الصدى.
  Future<void> _configureSpeechAudioSafe(RtcEngine engine) async {
    try {
      await engine.setAudioProfile(
        profile: AudioProfileType.audioProfileSpeechStandard,
        scenario: AudioScenarioType.audioScenarioMeeting,
      );
    } catch (e) {
      debugPrint('LiveHelpCallService.setAudioProfile skipped: $e');
    }

    try {
      await engine.setDefaultAudioRouteToSpeakerphone(true);
    } catch (e) {
      debugPrint(
        'LiveHelpCallService.setDefaultAudioRouteToSpeakerphone skipped: $e',
      );
    }

    try {
      await engine.setEnableSpeakerphone(true);
    } catch (e) {
      debugPrint('LiveHelpCallService.setEnableSpeakerphone skipped: $e');
    }
  }

  /// يفعّل الفيديو بدقة 720p HD (مع الحفاظ على الجودة وتقليل الضوضاء) ويشغّل معاينة الكاميرا المحلية
  /// بأمان مع حماية كاملة بـ `try-catch` حتى لا تنهار الاختبارات أو البيئات بدون كاميرا فعلية.
  Future<bool> _startLocalPreviewSafe(RtcEngine engine) async {
    try {
      await engine.setCameraCapturerConfiguration(blindHdCameraCapturerConfig);
    } catch (e) {
      debugPrint(
        'LiveHelpCallService.setCameraCapturerConfiguration skipped: $e',
      );
    }

    try {
      await engine.enableVideo();
    } catch (e) {
      debugPrint('LiveHelpCallService.enableVideo failed: $e');
      return false;
    }

    try {
      await engine.setVideoEncoderConfiguration(blindHdVideoEncoderConfig);
    } catch (e) {
      debugPrint(
        'LiveHelpCallService.setVideoEncoderConfiguration skipped: $e',
      );
    }

    try {
      await engine.setVideoDenoiserOptions(
        enabled: true,
        options: fastVideoDenoiserOptions,
      );
    } catch (e) {
      debugPrint('LiveHelpCallService.setVideoDenoiserOptions skipped: $e');
    }

    try {
      await engine.enableLocalVideo(true);
    } catch (e) {
      debugPrint('LiveHelpCallService.enableLocalVideo(true) skipped: $e');
    }

    try {
      await engine.startPreview();
      return true;
    } catch (e) {
      debugPrint('LiveHelpCallService.startPreview failed: $e');
      return false;
    }
  }

  Future<void> _startHelperAgoraSession({
    required String channelId,
    required String appId,
    required int expectedEpoch,
  }) async {
    if (channelId.isEmpty) {
      _recordFailure(CallFailureKind.unknown, genericCallFailureMessage);
      return;
    }

    _activeChannelId = channelId;
    _emitState(CallConnectionState.connecting);
    try {
      await _runBeforeJoinAudioCleanup();
      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) return;

      final token = await fetchAgoraToken(
        channelId,
        uid: 0,
        expectedEpoch: expectedEpoch,
      );
      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) return;
      if (token == null || token.trim().isEmpty) {
        _recordFailure(CallFailureKind.authOrToken, genericCallFailureMessage);
        return;
      }
      _activeToken = token.trim();

      final engine = await _createAndInitEngine(
        appId,
        expectedEpoch: expectedEpoch,
      );
      if (engine == null) return;
      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) {
        if (identical(_engine, engine)) {
          _engine = null;
          unawaited(_releaseEngineInstance(engine));
        }
        return;
      }

      await engine.setChannelProfile(
        ChannelProfileType.channelProfileCommunication,
      );
      await engine.enableAudio();
      await _configureSpeechAudioSafe(engine);
      await engine.enableVideo();
      await engine.enableLocalVideo(false);

      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) {
        if (identical(_engine, engine)) {
          _engine = null;
          unawaited(_releaseEngineInstance(engine));
        }
        return;
      }

      await _joinChannelDirectFirst(
        engine: engine,
        channelId: channelId,
        expectedEpoch: expectedEpoch,
      );
    } catch (e) {
      debugPrint('LiveHelpCallService._startHelperAgoraSession failed: $e');
      if (expectedEpoch != _sessionEpoch || _isDisposed || _isLeaving) return;
      final engine = _engine;
      _engine = null;
      if (engine != null) {
        unawaited(_releaseEngineInstance(engine));
      }
      unawaited(_disableWakelock());
      _recordFailure(
        CallFailureKind.networkRelayTimeout,
        genericCallFailureMessage,
      );
    }
  }

  Future<bool> _renewActiveToken(
    String? channelId, {
    bool rejoinIfNeeded = false,
  }) async {
    final targetChannel = (channelId != null && channelId.trim().isNotEmpty)
        ? channelId.trim()
        : (_activeChannelId ?? '').trim();
    if (targetChannel.isEmpty || _isDisposed || _isLeaving) return false;

    final sessionEpoch = _sessionEpoch;
    final newToken = await fetchAgoraToken(
      targetChannel,
      uid: 0,
      expectedEpoch: sessionEpoch,
    );
    if (_isDisposed || _isLeaving || sessionEpoch != _sessionEpoch) {
      return false;
    }

    if (newToken == null || newToken.trim().isEmpty) {
      debugPrint(
        'LiveHelpCallService._renewActiveToken: failed to renew token',
      );
      return false;
    }

    _activeToken = newToken.trim();
    try {
      await _engine?.renewToken(_activeToken);
      debugPrint(
        'LiveHelpCallService._renewActiveToken: token renewed for channel=$targetChannel',
      );
      if (rejoinIfNeeded && !_isConnectedToChannel && _engine != null) {
        await _engine!.joinChannel(
          token: _activeToken,
          channelId: targetChannel,
          uid: 0,
          options: _activeMediaOptions,
        );
      }
      return true;
    } catch (e) {
      debugPrint('LiveHelpCallService._renewActiveToken: renewToken failed: $e');
      return false;
    }
  }

  Future<RtcEngine?> _createAndInitEngine(
    String appId, {
    required int expectedEpoch,
  }) async {
    // انتظار اكتمال أي تحرير سابق لمحرك Agora بالخلفية لمنع تعارض مثيلات SDK الأصلية.
    final pending = _pendingEngineRelease;
    if (pending != null) {
      try {
        await pending.timeout(const Duration(seconds: 4));
      } catch (_) {}
    }
    final existing = _engine;
    _engine = null;
    if (existing != null) {
      await _releaseEngineInstance(existing);
    }

    if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) {
      return null;
    }

    try {
      final engine = _engineFactory();
      await engine.initialize(
        RtcEngineContext(
          appId: appId,
          channelProfile: ChannelProfileType.channelProfileCommunication,
        ),
      );

      if (_isDisposed || _isLeaving || expectedEpoch != _sessionEpoch) {
        unawaited(_releaseEngineInstance(engine));
        return null;
      }

      engine.registerEventHandler(
        RtcEngineEventHandler(
          onJoinChannelSuccess: (RtcConnection connection, int elapsed) {
            debugPrint(
              'Agora onJoinChannelSuccess: channel=${connection.channelId} '
              'uid=${connection.localUid} elapsed=${elapsed}ms '
              'proxy=${_activeCloudProxy.name}',
            );
            if (_isDisposed ||
                _isLeaving ||
                expectedEpoch != _sessionEpoch ||
                !identical(_engine, engine)) {
              return;
            }
            _hasJoinedOnce = true;
            _isConnectedToChannel = true;
            _isSwitchingTransport = false;
            _expectedLeaveEvents = 0;
            _lastAgoraState = ConnectionStateType.connectionStateConnected;
            _cancelWatchdogs();
            _lastFailureKind = CallFailureKind.none;
            _lastErrorMessage = null;
            _emitState(CallConnectionState.connected);
            if (_statusUpdater == null) {
              unawaited(
                FcmCallNotificationService.instance.showActiveCallNotification(
                  requestId: _activeRequestId ?? '',
                  peerName: _helperDisplayName,
                  channelId: connection.channelId ?? _activeChannelId ?? '',
                ),
              );
            }
            if (_isBlindUser && !_announcedConnected) {
              _announcedConnected = true;
              final reqId = _activeRequestId;
              if (reqId != null && reqId.isNotEmpty) {
                unawaited(
                  _updateRequestStatusSafe(reqId, HelpRequestStatus.connected),
                );
              }
              unawaited(
                _tts.feedback(
                  'بدأ البث المباشر مع $_helperDisplayName، الكاميرا الخلفية تعمل الآن.',
                  kind: HapticKind.success,
                ),
              );
            }
          },
          onProxyConnected: (
            String channel,
            int uid,
            ProxyType proxyType,
            String localProxyIp,
            int elapsed,
          ) {
            debugPrint(
              '[Agora][onProxyConnected] CONNECTED via proxyType=${proxyType.name} '
              'localProxyIp=$localProxyIp channel=$channel uid=$uid '
              'elapsed=${elapsed}ms '
              'role=${_isBlindUser ? "blind_caller" : "family_helper"}',
            );
          },
          onUserJoined: (RtcConnection connection, int remoteUid, int elapsed) {
            debugPrint(
              'Agora onUserJoined: channel=${connection.channelId} '
              'remoteUid=$remoteUid elapsed=${elapsed}ms',
            );
            if (_isDisposed ||
                _isLeaving ||
                expectedEpoch != _sessionEpoch ||
                !identical(_engine, engine)) {
              return;
            }
            _remoteUid = remoteUid;
            _hasJoinedOnce = true;
            _isConnectedToChannel = true;
            _cancelWatchdogs();
            _lastFailureKind = CallFailureKind.none;
            _lastErrorMessage = null;
            _emitState(CallConnectionState.connected);
          },
          onUserOffline: (
            RtcConnection connection,
            int remoteUid,
            UserOfflineReasonType reason,
          ) {
            debugPrint(
              'Agora onUserOffline: remoteUid=$remoteUid reason=$reason',
            );
            if (_isDisposed ||
                _isLeaving ||
                expectedEpoch != _sessionEpoch ||
                !identical(_engine, engine)) {
              return;
            }
            if (_remoteUid == remoteUid) {
              _remoteUid = null;
            }
            _lastFailureKind = CallFailureKind.helperUnreachable;
            if (_isBlindUser) {
              unawaited(
                _tts.feedback(
                  'انقطع الاتصال مع المساعد',
                  kind: HapticKind.warning,
                ),
              );
            }
            _emitState(CallConnectionState.reconnecting);
          },
          onTokenPrivilegeWillExpire: (RtcConnection connection, String token) {
            debugPrint(
              'Agora onTokenPrivilegeWillExpire: channel=${connection.channelId} '
              '(renewing token via Render token server)',
            );
            if (_isDisposed ||
                _isLeaving ||
                expectedEpoch != _sessionEpoch ||
                !identical(_engine, engine)) {
              return;
            }
            unawaited(_renewActiveToken(connection.channelId));
          },
          onRequestToken: (RtcConnection connection) {
            debugPrint(
              'Agora onRequestToken: channel=${connection.channelId} '
              '(token required/expired)',
            );
            if (_isDisposed ||
                _isLeaving ||
                expectedEpoch != _sessionEpoch ||
                !identical(_engine, engine) ||
                _renewingExpiredToken) {
              return;
            }
            _renewingExpiredToken = true;
            unawaited(
              _renewActiveToken(
                connection.channelId,
                rejoinIfNeeded: true,
              ).then((renewed) {
                _renewingExpiredToken = false;
                if (!renewed &&
                    !_isDisposed &&
                    !_isLeaving &&
                    expectedEpoch == _sessionEpoch) {
                  _recordFailure(
                    CallFailureKind.authOrToken,
                    genericCallFailureMessage,
                  );
                }
              }),
            );
          },
          onConnectionStateChanged: (
            RtcConnection connection,
            ConnectionStateType state,
            ConnectionChangedReasonType reason,
          ) {
            final role = _isBlindUser ? 'blind_caller' : 'family_helper';
            debugPrint(
              '[Agora][onConnectionStateChanged] role=$role '
              'channel=${connection.channelId} state=${state.name} '
              'reason=${reason.name} proxy=${_activeCloudProxy.name} '
              'tokenEmpty=${_activeToken.isEmpty}',
            );
            if (_isDisposed ||
                _isLeaving ||
                expectedEpoch != _sessionEpoch ||
                !identical(_engine, engine)) {
              return;
            }

            _lastAgoraState = state;

            if (reason ==
                ConnectionChangedReasonType
                    .connectionChangedSettingProxyServer) {
              debugPrint(
                '[Agora][CloudProxy] SDK confirmed proxy server setup '
                '(role=$role, channel=${connection.channelId}, '
                'proxy=${_activeCloudProxy.name})',
              );
            }

            if (_isAuthConnectionReason(reason)) {
              debugPrint(
                '[Agora][onConnectionStateChanged][ERROR] Auth/Token failure '
                'role=$role channel=${connection.channelId} reason=${reason.name}',
              );
              _blindMediaStarted = false;
              _releaseCurrentEngineInBackground();
              _recordFailure(
                CallFailureKind.authOrToken,
                genericCallFailureMessage,
              );
              return;
            }

            switch (state) {
              case ConnectionStateType.connectionStateConnecting:
                // عدم إنهاء المكالمة مبكراً أثناء محاولة الاتصال.
                if (!_isConnectedToChannel) {
                  _emitState(CallConnectionState.connecting);
                }
                break;
              case ConnectionStateType.connectionStateConnected:
                _hasJoinedOnce = true;
                _isConnectedToChannel = true;
                _isSwitchingTransport = false;
                _expectedLeaveEvents = 0;
                _cancelWatchdogs();
                _lastFailureKind = CallFailureKind.none;
                _lastErrorMessage = null;
                _emitState(CallConnectionState.connected);
                break;
              case ConnectionStateType.connectionStateReconnecting:
                // عدم إعلان فشل المكالمة بينما Agora لا تزال تعيد الاتصال.
                _isConnectedToChannel = false;
                debugPrint(
                  '[Agora][onConnectionStateChanged][WARN] Reconnecting '
                  'role=$role channel=${connection.channelId} '
                  'reason=${reason.name} proxy=${_activeCloudProxy.name}',
                );
                _emitState(CallConnectionState.reconnecting);
                if (_isBlindUser && _hasJoinedOnce) {
                  unawaited(
                    _tts.feedback(
                      'انقطع الاتصال مع المساعد، جارٍ إعادة المحاولة',
                      kind: HapticKind.warning,
                    ),
                  );
                }
                break;
              case ConnectionStateType.connectionStateDisconnected:
                _isConnectedToChannel = false;
                if (reason ==
                        ConnectionChangedReasonType
                            .connectionChangedLeaveChannel &&
                    _expectedLeaveEvents > 0) {
                  _expectedLeaveEvents--;
                  return;
                }
                if (_isSwitchingTransport ||
                    reason ==
                        ConnectionChangedReasonType
                            .connectionChangedSettingProxyServer) {
                  // تجاهل حدث القطع المؤقت الناتج عن التبديل بين الاتصال المباشر والوسيط.
                  return;
                }
                if (!_hasJoinedOnce && _hasNextTransportFallback) {
                  unawaited(
                    _advanceTransportFallback(
                      reason: 'disconnected_${reason.name}',
                      expectedEpoch: expectedEpoch,
                    ),
                  );
                  return;
                }
                _emitState(CallConnectionState.disconnected);
                break;
              case ConnectionStateType.connectionStateFailed:
                _isConnectedToChannel = false;
                debugPrint(
                  '[Agora][onConnectionStateChanged][ERROR] Connection failed '
                  'role=$role channel=${connection.channelId} '
                  'reason=${reason.name} proxy=${_activeCloudProxy.name}',
                );
                unawaited(
                  _advanceTransportFallback(
                    reason: 'state_failed_${reason.name}',
                    expectedEpoch: expectedEpoch,
                  ),
                );
                break;
            }
          },
          onError: (ErrorCodeType err, String msg) {
            final role = _isBlindUser ? 'blind_caller' : 'family_helper';
            debugPrint(
              '[Agora][onError] role=$role code=${err.name} ($err) msg="$msg" '
              'channel=$_activeChannelId proxy=${_activeCloudProxy.name} '
              'agoraState=${_lastAgoraState.name} '
              'tokenEmpty=${_activeToken.isEmpty}',
            );
            if (_isDisposed ||
                _isLeaving ||
                _isSwitchingTransport ||
                expectedEpoch != _sessionEpoch ||
                !identical(_engine, engine)) {
              return;
            }

            if (err == ErrorCodeType.errNoPermission ||
                err == ErrorCodeType.errVdmCameraNotAuthorized) {
              _blindMediaStarted = false;
              _releaseCurrentEngineInBackground();
              _recordFailure(
                CallFailureKind.permissionDenied,
                'أذونات الكاميرا أو الميكروفون مرفوضة. يرجى تفعيل الأذونات للمتابعة.',
              );
              return;
            }

            if (err == ErrorCodeType.errTokenExpired) {
              if (!_renewingExpiredToken) {
                _renewingExpiredToken = true;
                unawaited(
                  _renewActiveToken(
                    _activeChannelId,
                    rejoinIfNeeded: true,
                  ).then((renewed) {
                    _renewingExpiredToken = false;
                    if (!renewed &&
                        !_isDisposed &&
                        !_isLeaving &&
                        expectedEpoch == _sessionEpoch) {
                      _blindMediaStarted = false;
                      _releaseCurrentEngineInBackground();
                      _recordFailure(
                        CallFailureKind.authOrToken,
                        genericCallFailureMessage,
                      );
                    }
                  }),
                );
              }
              return;
            }

            if (err == ErrorCodeType.errInvalidAppId ||
                err == ErrorCodeType.errInvalidToken ||
                err == ErrorCodeType.errClientIsBannedByServer ||
                err == ErrorCodeType.errSetClientRoleNotAuthorized) {
              _blindMediaStarted = false;
              _releaseCurrentEngineInBackground();
              _recordFailure(
                CallFailureKind.authOrToken,
                genericCallFailureMessage,
              );
              return;
            }

            final isActivelyConnectingOrReconnecting =
                _lastAgoraState ==
                        ConnectionStateType.connectionStateConnecting ||
                    _lastAgoraState ==
                        ConnectionStateType.connectionStateReconnecting ||
                    _currentState == CallConnectionState.connecting ||
                    _currentState == CallConnectionState.reconnecting;

            // لا نُفشل المكالمة مبكراً بينما Agora في حالة Connecting أو Reconnecting
            // أو ما زالت دورة التبديل الاحتياطي (Direct -> UDP -> TCP) مستمرة.
            if (isActivelyConnectingOrReconnecting ||
                _isConnectedToChannel ||
                _hasNextTransportFallback) {
              debugPrint(
                '[Agora][onError] Non-fatal/transient error suppressed during '
                '${_currentState.name} (agoraState=${_lastAgoraState.name}, '
                'hasFallback=$_hasNextTransportFallback): ${err.name}',
              );
              return;
            }

            _recordFailure(
              CallFailureKind.unknown,
              genericCallFailureMessage,
            );
          },
        ),
      );

      _engine = engine;
      return engine;
    } catch (e) {
      debugPrint('Agora initialize failed: $e');
      if (expectedEpoch == _sessionEpoch && !_isDisposed && !_isLeaving) {
        _recordFailure(CallFailureKind.unknown, genericCallFailureMessage);
      }
      return null;
    }
  }

  bool _isAuthConnectionReason(ConnectionChangedReasonType reason) {
    return reason == ConnectionChangedReasonType.connectionChangedInvalidAppId ||
        reason == ConnectionChangedReasonType.connectionChangedInvalidToken ||
        reason == ConnectionChangedReasonType.connectionChangedTokenExpired ||
        reason == ConnectionChangedReasonType.connectionChangedBannedByServer ||
        reason ==
            ConnectionChangedReasonType.connectionChangedRejectedByServer ||
        reason ==
            ConnectionChangedReasonType.connectionChangedInconsistentAppid;
  }

  /// يوقف معاينة الكاميرا المحلية بأمان دون السماح لأي استثناء بتعطيل التنظيف.
  static Future<void> _stopLocalPreviewSafe(RtcEngine engine) async {
    try {
      await engine.stopPreview().timeout(const Duration(seconds: 2));
    } catch (e) {
      debugPrint('Agora engine stopPreview skipped: $e');
    }
  }

  /// تحرير مثيل محرك Agora بشكل معزول تماماً عن الواجهة ومغلّف بـ try/catch.
  static Future<void> _releaseEngineInstance(RtcEngine engine) async {
    await _stopLocalPreviewSafe(engine);
    try {
      await engine.disableVideo().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      await engine.disableAudio().timeout(const Duration(seconds: 2));
    } catch (_) {}
    try {
      await engine.leaveChannel().timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('Agora engine leaveChannel failed: $e');
    }
    try {
      await engine.release().timeout(const Duration(seconds: 3));
    } catch (e) {
      debugPrint('Agora engine release failed: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // التحقق من المفتاح والأذونات و Wakelock والصوت
  // ---------------------------------------------------------------------------

  Future<void> _runBeforeJoinAudioCleanup() async {
    try {
      if (_beforeJoinAudioCleanup != null) {
        await _beforeJoinAudioCleanup();
      } else {
        await OfflineVoiceCommandService.instance.stopAndReleaseMicrophone();
      }
    } catch (e) {
      debugPrint('LiveHelpCallService._runBeforeJoinAudioCleanup skipped: $e');
    }
  }

  String? _resolveAppId(String passedAppId) {
    final candidate = passedAppId.trim().isNotEmpty
        ? passedAppId.trim()
        : ApiKeys.agoraAppId.trim();
    return candidate.isEmpty ? null : candidate;
  }

  Future<void> _notifyMissingAppId() async {
    debugPrint(
      'LiveHelpCallService: ApiKeys.agoraAppId فارغ — تخطي تهيئة Agora بأمان.',
    );
    _recordFailure(CallFailureKind.authOrToken, genericCallFailureMessage);
  }

  /// يتحقق مما إذا كانت أذونات المكالمة مفعّلة حالياً (للتعافي التلقائي عند العودة من الإعدادات).
  Future<bool> areCallPermissionsCurrentlyGranted({
    required bool requireCamera,
  }) async {
    if (_permissionStatusChecker != null) {
      try {
        return await _permissionStatusChecker(requireCamera: requireCamera);
      } catch (_) {
        return false;
      }
    }
    if (_permissionChecker != null) {
      return false;
    }
    if (kIsWeb) return true;
    try {
      final micStatus = await Permission.microphone.status;
      if (!micStatus.isGranted) return false;
      if (requireCamera) {
        final camStatus = await Permission.camera.status;
        if (!camStatus.isGranted) return false;
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  /// يطلب أذونات المكالمة مجدداً أو يفتح إعدادات التطبيق عند الرفض الدائم.
  ///
  /// يعيد `true` إذا تم منح الأذونات المطلوبة بنجاح، وإلا `false`.
  Future<bool> requestCallPermissionsOrOpenSettings({
    required bool requireCamera,
  }) async {
    Future<bool> openSettings() {
      if (_settingsOpener != null) {
        return _settingsOpener();
      }
      return CameraHelper.openAppPermissionSettings();
    }

    if (_permissionPermanentlyDenied) {
      _tts.haptic(HapticKind.tap);
      unawaited(_tts.speak('جارٍ فتح إعدادات التطبيق لتفعيل الأذونات.'));
      await openSettings();
      return false;
    }

    if (_permissionChecker != null) {
      try {
        final granted = await _permissionChecker(requireCamera: requireCamera);
        if (granted) {
          _permissionPermanentlyDenied = false;
          _lastFailureKind = CallFailureKind.none;
          _lastErrorMessage = null;
          return true;
        }
        _recordFailure(
          CallFailureKind.permissionDenied,
          requireCamera
              ? 'إذن الكاميرا والميكروفون مطلوب لبدء المكالمة المرئية. يرجى تفعيل الأذونات.'
              : 'إذن الميكروفون مطلوب لإجراء المكالمة الصوتية. يرجى تفعيل الأذونات.',
        );
        return false;
      } catch (_) {
        return false;
      }
    }

    if (kIsWeb) return true;
    try {
      var micStatus = await Permission.microphone.status;
      if (!micStatus.isGranted) {
        micStatus = await Permission.microphone.request();
      }
      if (!micStatus.isGranted) {
        final permanent =
            micStatus.isPermanentlyDenied || micStatus.isRestricted;
        _permissionPermanentlyDenied = permanent;
        if (permanent) {
          unawaited(
            _tts.feedback(
              'إذن الميكروفون مرفوض بشكل دائم. جارٍ فتح إعدادات التطبيق لتفعيله.',
              kind: HapticKind.warning,
            ),
          );
          await openSettings();
        } else {
          _recordFailure(
            CallFailureKind.permissionDenied,
            'إذن الميكروفون مطلوب لإجراء المكالمة. يرجى تفعيل الأذونات.',
          );
        }
        return false;
      }

      if (requireCamera) {
        var camStatus = await Permission.camera.status;
        if (!camStatus.isGranted) {
          camStatus = await Permission.camera.request();
        }
        if (!camStatus.isGranted) {
          final permanent =
              camStatus.isPermanentlyDenied || camStatus.isRestricted;
          _permissionPermanentlyDenied = permanent;
          if (permanent) {
            unawaited(
              _tts.feedback(
                'إذن الكاميرا مرفوض بشكل دائم. جارٍ فتح إعدادات التطبيق لتفعيله.',
                kind: HapticKind.warning,
              ),
            );
            await openSettings();
          } else {
            _recordFailure(
              CallFailureKind.permissionDenied,
              'إذن الكاميرا مطلوب لمشاركة الرؤية مع فرد العائلة. يرجى تفعيل الأذونات.',
            );
          }
          return false;
        }
      }

      _permissionPermanentlyDenied = false;
      _lastFailureKind = CallFailureKind.none;
      _lastErrorMessage = null;
      return true;
    } catch (e) {
      debugPrint(
        'LiveHelpCallService.requestCallPermissionsOrOpenSettings failed: $e',
      );
      return false;
    }
  }

  Future<bool> _ensurePermissions({required bool requireCamera}) async {
    _permissionPermanentlyDenied = false;
    if (_permissionChecker != null) {
      try {
        final granted = await _permissionChecker(requireCamera: requireCamera);
        if (!granted) {
          _recordFailure(
            CallFailureKind.permissionDenied,
            requireCamera
                ? 'إذن الكاميرا والميكروفون مطلوب لبدء المكالمة المرئية. يرجى تفعيل الأذونات.'
                : 'إذن الميكروفون مطلوب لإجراء المكالمة الصوتية. يرجى تفعيل الأذونات.',
          );
        }
        return granted;
      } catch (e) {
        debugPrint('LiveHelpCallService permissionChecker failed: $e');
        _recordFailure(
          CallFailureKind.permissionDenied,
          'تعذر التحقق من أذونات الكاميرا والميكروفون.',
        );
        return false;
      }
    }

    try {
      final micStatus = await Permission.microphone.request();
      if (!micStatus.isGranted) {
        _permissionPermanentlyDenied =
            micStatus.isPermanentlyDenied || micStatus.isRestricted;
        _recordFailure(
          CallFailureKind.permissionDenied,
          'إذن الميكروفون مطلوب لإجراء المكالمة الصوتية. يرجى تفعيل الأذونات.',
        );
        return false;
      }

      if (requireCamera) {
        final camStatus = await Permission.camera.request();
        if (!camStatus.isGranted) {
          _permissionPermanentlyDenied =
              camStatus.isPermanentlyDenied || camStatus.isRestricted;
          _recordFailure(
            CallFailureKind.permissionDenied,
            'إذن الكاميرا مطلوب لمشاركة الرؤية مع فرد العائلة. يرجى تفعيل الأذونات.',
          );
          return false;
        }
      }

      return true;
    } catch (e) {
      debugPrint('LiveHelpCallService._ensurePermissions failed: $e');
      _recordFailure(
        CallFailureKind.permissionDenied,
        'تعذر التحقق من أذونات الكاميرا والميكروفون.',
      );
      return false;
    }
  }

  Future<void> _enableWakelock() async {
    try {
      if (_wakelockHandler != null) {
        await _wakelockHandler(true);
      } else {
        await WakelockPlus.enable();
      }
    } catch (e) {
      debugPrint('WakelockPlus.enable failed: $e');
    }
  }

  Future<void> _disableWakelock() async {
    try {
      if (_wakelockHandler != null) {
        await _wakelockHandler(false);
      } else {
        await WakelockPlus.disable();
      }
    } catch (e) {
      debugPrint('WakelockPlus.disable failed: $e');
    }
  }
}
