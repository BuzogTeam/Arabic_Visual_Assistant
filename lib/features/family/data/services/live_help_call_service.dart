import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../../../config/api_keys.dart';
import '../../../../core/app_contracts.dart';
import '../../../../core/services/tts_haptic_service.dart';
import '../family_remote_repository.dart';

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

/// تصنيف واضح لأخطاء الاتصال في Agora لتقديم رسائل عربية دقيقة للمستخدم.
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
/// تدعم **Agora Cloud Proxy (TLS/TCP 443)** تلقائياً مع التبديل الاحتياطي السريع
/// للعمل على شبكات الجوال والإنترنت المقيدة (CGNAT / حجب منافذ UDP) بدون VPN
/// فور تفعيل Cloud Proxy في لوحة Agora Console.
class LiveHelpCallService {
  LiveHelpCallService({
    TtsHapticService? tts,
    FamilyRemoteRepository? repository,
  })  : _tts = tts ?? TtsHapticService.instance,
        _repo = repository ?? FamilyRemoteRepository.instance;

  static const Duration _directStallFallbackDelay = Duration(seconds: 6);
  static const Duration _relayTimeoutDuration = Duration(seconds: 20);

  final TtsHapticService _tts;
  final FamilyRemoteRepository _repo;

  final StreamController<CallConnectionState> _connectionStateController =
      StreamController<CallConnectionState>.broadcast();

  RtcEngine? _engine;
  StreamSubscription<HelpRequestModel?>? _requestSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _torchSub;
  Timer? _proxyFallbackTimer;
  Timer? _relayTimeoutTimer;

  CallConnectionState _currentState = CallConnectionState.idle;
  CallFailureKind _lastFailureKind = CallFailureKind.none;
  String? _lastErrorMessage;
  String? _activeRequestId;
  String? _activeChannelId;
  String _effectiveAppId = '';
  String _activeToken = '';
  String _helperDisplayName = 'فرد العائلة';
  bool _isBlindUser = false;
  bool _isMuted = false;
  bool _isTorchOn = false;
  bool _isLeaving = false;
  bool _isDisposed = false;
  bool _blindMediaStarted = false;
  bool _announcedConnected = false;
  bool _usingTcpCloudProxy = false;
  bool _switchingToTcpProxy = false;
  int? _remoteUid;

  /// بث تغيّرات حالة الاتصال.
  Stream<CallConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  CallConnectionState get currentState => _currentState;
  CallFailureKind get lastFailureKind => _lastFailureKind;
  String? get lastErrorMessage => _lastErrorMessage;
  RtcEngine? get engine => _engine;
  int? get remoteUid => _remoteUid;
  bool get isMuted => _isMuted;
  bool get isTorchOn => _isTorchOn;
  bool get usingTcpCloudProxy => _usingTcpCloudProxy;

  void _emitState(CallConnectionState state) {
    _currentState = state;
    if (!_isDisposed && !_connectionStateController.isClosed) {
      _connectionStateController.add(state);
    }
  }

  void _cancelWatchdogs() {
    _proxyFallbackTimer?.cancel();
    _proxyFallbackTimer = null;
    _relayTimeoutTimer?.cancel();
    _relayTimeoutTimer = null;
  }

  void _recordFailure(
    CallFailureKind kind,
    String arabicMessage, {
    bool speak = true,
  }) {
    _lastFailureKind = kind;
    _lastErrorMessage = arabicMessage;
    _cancelWatchdogs();
    _emitState(CallConnectionState.failed);
    if (speak) {
      unawaited(_tts.feedback(arabicMessage, kind: HapticKind.warning));
    }
  }

  /// انضمام الكفيف إلى جلسة المساعدة المباشرة.
  Future<void> joinAsBlindUser({
    required String channelId,
    required String appId,
    String? requestId,
    String? helperName,
    String token = '',
  }) async {
    if (_isDisposed) return;
    _isBlindUser = true;
    _isLeaving = false;
    _blindMediaStarted = false;
    _announcedConnected = false;
    _usingTcpCloudProxy = false;
    _switchingToTcpProxy = false;
    _lastFailureKind = CallFailureKind.none;
    _lastErrorMessage = null;
    _activeChannelId = channelId;
    _activeRequestId = requestId;
    _activeToken = token;
    if (helperName != null && helperName.trim().isNotEmpty) {
      _helperDisplayName = helperName.trim();
    }

    final resolvedAppId = _resolveAppId(appId);
    if (resolvedAppId == null) {
      await _notifyMissingAppId();
      return;
    }
    _effectiveAppId = resolvedAppId;

    final hasPermissions = await _ensurePermissions(requireCamera: true);
    if (!hasPermissions) return;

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
    String token = '',
  }) async {
    if (_isDisposed) return;
    _isBlindUser = false;
    _isLeaving = false;
    _announcedConnected = false;
    _usingTcpCloudProxy = false;
    _switchingToTcpProxy = false;
    _lastFailureKind = CallFailureKind.none;
    _lastErrorMessage = null;
    _activeChannelId = channelId;
    _activeRequestId = requestId;
    _activeToken = token;

    final resolvedAppId = _resolveAppId(appId);
    if (resolvedAppId == null) {
      await _notifyMissingAppId();
      return;
    }
    _effectiveAppId = resolvedAppId;

    final hasPermissions = await _ensurePermissions(requireCamera: false);
    if (!hasPermissions) return;

    if (requestId != null && requestId.isNotEmpty) {
      _listenForHelperSessionEnd(requestId);
    }

    await _startHelperAgoraSession(channelId: channelId, appId: resolvedAppId);
  }

  void _listenForHelperSessionEnd(String requestId) {
    _requestSub?.cancel();
    _requestSub = _repo.streamHelpRequest(requestId).listen(
      (model) async {
        if (_isDisposed || _isLeaving || model == null) return;
        if (model.status == HelpRequestStatus.ended ||
            model.status == HelpRequestStatus.cancelled ||
            model.status == HelpRequestStatus.timeout) {
          await leaveCall();
        }
      },
      onError: (Object e) {
        debugPrint('LiveHelpCallService helper request stream error: $e');
      },
    );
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
        await _repo.setTorchEnabled(reqId, enabled);
      } catch (e) {
        debugPrint('LiveHelpCallService.setTorchEnabled Firestore failed: $e');
      }
    }
  }

  Future<void> leaveCall() async {
    if (_isLeaving) return;
    _isLeaving = true;

    try {
      _cancelWatchdogs();
      await _requestSub?.cancel();
      _requestSub = null;
      await _torchSub?.cancel();
      _torchSub = null;

      await _releaseEngine();
      await _disableWakelock();

      final reqId = _activeRequestId;
      _activeRequestId = null;
      _activeChannelId = null;
      _remoteUid = null;
      _blindMediaStarted = false;
      _announcedConnected = false;
      _usingTcpCloudProxy = false;
      _switchingToTcpProxy = false;
      _isTorchOn = false;
      _isMuted = false;

      if (reqId != null && reqId.isNotEmpty) {
        try {
          await _repo.updateRequestStatus(reqId, HelpRequestStatus.ended);
        } catch (e) {
          debugPrint('LiveHelpCallService.leaveCall status update failed: $e');
        }
      }

      _emitState(CallConnectionState.disconnected);
      await _tts.feedback('انتهت جلسة المساعدة.', kind: HapticKind.tap);
    } finally {
      _isLeaving = false;
    }
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _isLeaving = true;
    _cancelWatchdogs();

    _requestSub?.cancel();
    _requestSub = null;
    _torchSub?.cancel();
    _torchSub = null;

    unawaited(_releaseEngine());
    unawaited(_disableWakelock());

    if (!_connectionStateController.isClosed) {
      _connectionStateController.close();
    }
  }

  // ---------------------------------------------------------------------------
  // منطق الخصوصية والاستماع لـ Firestore
  // ---------------------------------------------------------------------------

  void _listenForBlindApprovalAndTorch(String requestId) {
    _requestSub?.cancel();
    _emitState(CallConnectionState.waitingApproval);

    _requestSub = _repo.streamHelpRequest(requestId).listen(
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
          );
          return;
        }

        if (model.status == HelpRequestStatus.ended ||
            model.status == HelpRequestStatus.cancelled ||
            model.status == HelpRequestStatus.timeout) {
          await leaveCall();
        }
      },
      onError: (Object e) {
        debugPrint('LiveHelpCallService request stream error: $e');
      },
    );

    _torchSub?.cancel();
    _torchSub = FirebaseFirestore.instance
        .collection('help_requests')
        .doc(requestId)
        .snapshots()
        .listen(
      (snap) async {
        if (_isDisposed || _isLeaving || !_isBlindUser || !snap.exists) return;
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
  }

  // ---------------------------------------------------------------------------
  // تهيئة وتشغيل Agora مع Cloud Proxy (TLS/TCP 443) بدون VPN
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

  Future<void> _configureCloudProxy(
    RtcEngine engine, {
    required bool forceTcp443,
  }) async {
    try {
      // وفق توثيق Agora: نعيد الضبط إلى noneProxy قبل التبديل إلى tcpProxy.
      await engine.setCloudProxy(CloudProxyType.noneProxy);
      if (forceTcp443) {
        await engine.setCloudProxy(CloudProxyType.tcpProxy);
        _usingTcpCloudProxy = true;
        debugPrint(
          'Agora Cloud Proxy: switched to CloudProxyType.tcpProxy (TLS/TCP port 443)',
        );
      } else {
        _usingTcpCloudProxy = false;
        debugPrint(
          'Agora Cloud Proxy: configured automatic mode (CloudProxyType.noneProxy with TLS 443 fallback)',
        );
      }
    } catch (e) {
      debugPrint('Agora setCloudProxy(forceTcp443=$forceTcp443) failed: $e');
    }
  }

  void _armConnectionWatchdogs(String channelId) {
    _cancelWatchdogs();
    if (!_usingTcpCloudProxy) {
      _proxyFallbackTimer = Timer(_directStallFallbackDelay, () {
        if (_isDisposed ||
            _isLeaving ||
            _currentState == CallConnectionState.connected ||
            _usingTcpCloudProxy) {
          return;
        }
        debugPrint(
          'Agora direct/UDP connection stalled after '
          '${_directStallFallbackDelay.inSeconds}s on channel=$channelId — '
          'falling back to CloudProxyType.tcpProxy (TLS/TCP 443).',
        );
        unawaited(_fallbackToTcpCloudProxy(reason: 'direct_stall_timeout'));
      });
    } else {
      _relayTimeoutTimer = Timer(_relayTimeoutDuration, () {
        if (_isDisposed ||
            _isLeaving ||
            _currentState == CallConnectionState.connected) {
          return;
        }
        debugPrint(
          'Agora TLS/TCP 443 Cloud Proxy relay timed out after '
          '${_relayTimeoutDuration.inSeconds}s on channel=$channelId.',
        );
        _recordFailure(
          CallFailureKind.networkRelayTimeout,
          'انتهت مهلة الاتصال عبر الوسيط السحابي الآمن (منفذ 443). '
          'تحقق من الاتصال بالإنترنت وتفعيل Cloud Proxy في لوحة أغورا.',
        );
      });
    }
  }

  /// التبديل التلقائي إلى Agora Force TCP Cloud Proxy (TLS/TCP 443) عند تعثر UDP/CGNAT.
  Future<void> _fallbackToTcpCloudProxy({required String reason}) async {
    if (_isDisposed ||
        _isLeaving ||
        _usingTcpCloudProxy ||
        _switchingToTcpProxy) {
      return;
    }
    final engine = _engine;
    final channelId = _activeChannelId;
    if (engine == null || channelId == null || channelId.isEmpty) return;

    _switchingToTcpProxy = true;
    _cancelWatchdogs();
    _emitState(CallConnectionState.reconnecting);
    debugPrint(
      'Agora fallbackToTcpCloudProxy triggered (reason=$reason, channel=$channelId)',
    );

    try {
      try {
        await engine.leaveChannel();
      } catch (_) {}

      await _configureCloudProxy(engine, forceTcp443: true);

      await engine.joinChannel(
        token: _activeToken,
        channelId: channelId,
        uid: 0,
        options: _activeMediaOptions,
      );
      _armConnectionWatchdogs(channelId);
    } catch (e) {
      debugPrint('Agora fallbackToTcpCloudProxy failed: $e');
      _recordFailure(
        CallFailureKind.networkRelayTimeout,
        'تعذر الاتصال عبر الوسيط السحابي (منفذ 443). تحقق من الشبكة وإعدادات أغورا.',
      );
    } finally {
      _switchingToTcpProxy = false;
    }
  }

  Future<void> _startBlindAgoraSession({
    required String channelId,
    required String appId,
    required String requestId,
  }) async {
    if (channelId.isEmpty) {
      _recordFailure(
        CallFailureKind.unknown,
        'تعذر بدء البث لعدم توفر معرّف القناة.',
      );
      return;
    }

    _activeChannelId = channelId;
    _emitState(CallConnectionState.connecting);
    try {
      final engine = await _createAndInitEngine(appId);
      if (engine == null) return;

      await engine.setChannelProfile(
        ChannelProfileType.channelProfileCommunication,
      );
      await _configureCloudProxy(engine, forceTcp443: false);
      await engine.enableAudio();
      await engine.setCameraCapturerConfiguration(
        const CameraCapturerConfiguration(
          cameraDirection: CameraDirection.cameraRear,
        ),
      );
      await engine.enableVideo();
      await engine.startPreview();

      await engine.joinChannel(
        token: _activeToken,
        channelId: channelId,
        uid: 0,
        options: _activeMediaOptions,
      );

      await _enableWakelock();
      _armConnectionWatchdogs(channelId);
    } catch (e) {
      debugPrint('LiveHelpCallService._startBlindAgoraSession failed: $e');
      _blindMediaStarted = false;
      await _releaseEngine();
      await _disableWakelock();
      _recordFailure(
        CallFailureKind.networkRelayTimeout,
        'تعذر تشغيل البث المباشر. تحقق من الاتصال بالإنترنت وإعدادات الخدمة.',
      );
    }
  }

  Future<void> _startHelperAgoraSession({
    required String channelId,
    required String appId,
  }) async {
    if (channelId.isEmpty) {
      _recordFailure(
        CallFailureKind.unknown,
        'تعذر الانضمام لعدم توفر معرّف القناة.',
      );
      return;
    }

    _activeChannelId = channelId;
    _emitState(CallConnectionState.connecting);
    try {
      final engine = await _createAndInitEngine(appId);
      if (engine == null) return;

      await engine.setChannelProfile(
        ChannelProfileType.channelProfileCommunication,
      );
      await _configureCloudProxy(engine, forceTcp443: false);
      await engine.enableAudio();
      await engine.enableVideo();
      await engine.enableLocalVideo(false);

      await engine.joinChannel(
        token: _activeToken,
        channelId: channelId,
        uid: 0,
        options: _activeMediaOptions,
      );

      await _enableWakelock();
      _armConnectionWatchdogs(channelId);
    } catch (e) {
      debugPrint('LiveHelpCallService._startHelperAgoraSession failed: $e');
      await _releaseEngine();
      await _disableWakelock();
      _recordFailure(
        CallFailureKind.networkRelayTimeout,
        'تعذر الاتصال بجلسة المساعدة المرئية. تحقق من الاتصال بالإنترنت.',
      );
    }
  }

  Future<RtcEngine?> _createAndInitEngine(String appId) async {
    await _releaseEngine();
    try {
      final engine = createAgoraRtcEngine();
      await engine.initialize(
        RtcEngineContext(
          appId: appId,
          channelProfile: ChannelProfileType.channelProfileCommunication,
        ),
      );

      engine.registerEventHandler(
        RtcEngineEventHandler(
          onJoinChannelSuccess: (RtcConnection connection, int elapsed) {
            debugPrint(
              'Agora onJoinChannelSuccess: channel=${connection.channelId} '
              'uid=${connection.localUid} elapsed=${elapsed}ms '
              'tcpCloudProxy=$_usingTcpCloudProxy',
            );
            if (_isDisposed || _isLeaving) return;
            _cancelWatchdogs();
            _lastFailureKind = CallFailureKind.none;
            _lastErrorMessage = null;
            _emitState(CallConnectionState.connected);
            if (_isBlindUser && !_announcedConnected) {
              _announcedConnected = true;
              final reqId = _activeRequestId;
              if (reqId != null && reqId.isNotEmpty) {
                unawaited(
                  _repo
                      .updateRequestStatus(reqId, HelpRequestStatus.connected)
                      .catchError((Object e) {
                    debugPrint('Failed to update status to connected: $e');
                  }),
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
              'Agora onProxyConnected: channel=$channel uid=$uid '
              'proxyType=$proxyType elapsed=${elapsed}ms',
            );
          },
          onUserJoined: (RtcConnection connection, int remoteUid, int elapsed) {
            debugPrint(
              'Agora onUserJoined: channel=${connection.channelId} '
              'remoteUid=$remoteUid elapsed=${elapsed}ms',
            );
            if (_isDisposed || _isLeaving) return;
            _remoteUid = remoteUid;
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
            if (_isDisposed || _isLeaving) return;
            if (_remoteUid == remoteUid) {
              _remoteUid = null;
            }
            _lastFailureKind = CallFailureKind.helperUnreachable;
            _lastErrorMessage =
                'تعذر الوصول إلى الطرف الآخر أو انقطع اتصاله بالجلسة.';
            if (_isBlindUser) {
              _tts.feedback(
                'انقطع الاتصال مع المساعد',
                kind: HapticKind.warning,
              );
            }
            _emitState(CallConnectionState.reconnecting);
          },
          onTokenPrivilegeWillExpire: (RtcConnection connection, String token) {
            debugPrint(
              'Agora onTokenPrivilegeWillExpire: channel=${connection.channelId} '
              '(App Certificate enabled without server token renewal)',
            );
          },
          onRequestToken: (RtcConnection connection) {
            debugPrint(
              'Agora onRequestToken: channel=${connection.channelId} '
              '(token required/expired)',
            );
            if (_isDisposed || _isLeaving) return;
            _recordFailure(
              CallFailureKind.authOrToken,
              'انتهت صلاحية رمز التوثيق للاتصال (Agora Token). '
              'يرجى التحقق من إعدادات الشهادة في لوحة أغورا.',
            );
          },
          onConnectionStateChanged: (
            RtcConnection connection,
            ConnectionStateType state,
            ConnectionChangedReasonType reason,
          ) {
            debugPrint(
              'Agora onConnectionStateChanged: channel=${connection.channelId} '
              'state=$state reason=$reason tcpProxy=$_usingTcpCloudProxy '
              'tokenEmpty=${_activeToken.isEmpty}',
            );
            if (_isDisposed || _isLeaving) return;
            if (_switchingToTcpProxy &&
                state == ConnectionStateType.connectionStateDisconnected) {
              // تجاهل حدث قطع الاتصال المؤقت أثناء التبديل إلى الوسيط السحابي 443.
              return;
            }

            if (_isAuthConnectionReason(reason)) {
              _recordFailure(
                CallFailureKind.authOrToken,
                'خطأ في توثيق خدمة الاتصال (مفتاح أو رمز أغورا غير صالح أو يتطلب Token). '
                'تحقق من إعدادات المشروع في لوحة أغورا.',
              );
              return;
            }

            switch (state) {
              case ConnectionStateType.connectionStateConnecting:
                _emitState(CallConnectionState.connecting);
                break;
              case ConnectionStateType.connectionStateConnected:
                _cancelWatchdogs();
                _emitState(CallConnectionState.connected);
                break;
              case ConnectionStateType.connectionStateReconnecting:
                _emitState(CallConnectionState.reconnecting);
                if (!_usingTcpCloudProxy &&
                    (reason ==
                            ConnectionChangedReasonType
                                .connectionChangedInterrupted ||
                        reason ==
                            ConnectionChangedReasonType.connectionChangedLost ||
                        reason ==
                            ConnectionChangedReasonType
                                .connectionChangedKeepAliveTimeout)) {
                  unawaited(_fallbackToTcpCloudProxy(reason: reason.name));
                } else if (_isBlindUser) {
                  _tts.feedback(
                    'انقطع الاتصال مع المساعد، جارٍ إعادة المحاولة',
                    kind: HapticKind.warning,
                  );
                }
                break;
              case ConnectionStateType.connectionStateDisconnected:
                _emitState(CallConnectionState.disconnected);
                break;
              case ConnectionStateType.connectionStateFailed:
                if (!_usingTcpCloudProxy) {
                  unawaited(_fallbackToTcpCloudProxy(reason: reason.name));
                  return;
                }
                _recordFailure(
                  CallFailureKind.networkRelayTimeout,
                  'تعذر الاتصال بالشبكة حتى عبر الوسيط السحابي (منفذ 443). '
                  'تحقق من الاتصال بالإنترنت وتفعيل Cloud Proxy في لوحة أغورا.',
                );
                break;
            }
          },
          onError: (ErrorCodeType err, String msg) {
            debugPrint(
              'Agora onError: code=$err msg="$msg" '
              'channel=$_activeChannelId tcpProxy=$_usingTcpCloudProxy '
              'tokenEmpty=${_activeToken.isEmpty}',
            );
            if (_isDisposed || _isLeaving) return;

            if (err == ErrorCodeType.errNoPermission ||
                err == ErrorCodeType.errVdmCameraNotAuthorized) {
              _recordFailure(
                CallFailureKind.permissionDenied,
                'أذونات الكاميرا أو الميكروفون مرفوضة. يرجى تفعيلها من إعدادات الهاتف.',
              );
              return;
            }

            if (err == ErrorCodeType.errInvalidAppId ||
                err == ErrorCodeType.errInvalidToken ||
                err == ErrorCodeType.errTokenExpired ||
                err == ErrorCodeType.errClientIsBannedByServer ||
                err == ErrorCodeType.errSetClientRoleNotAuthorized) {
              _recordFailure(
                CallFailureKind.authOrToken,
                'خطأ في مصادقة خدمة الاتصال (مفتاح App ID أو Token غير صالح). '
                'تحقق من إعدادات أغورا.',
              );
              return;
            }

            if (err == ErrorCodeType.errTimedout ||
                err == ErrorCodeType.errNetDown ||
                err == ErrorCodeType.errInitNetEngine ||
                err == ErrorCodeType.errNoServerResources) {
              if (!_usingTcpCloudProxy) {
                unawaited(_fallbackToTcpCloudProxy(reason: err.name));
                return;
              }
              _recordFailure(
                CallFailureKind.networkRelayTimeout,
                'تعذر الوصول لخوادم الاتصال عبر منفذ 443. '
                'تحقق من الاتصال بالإنترنت وتفعيل Cloud Proxy في لوحة أغورا.',
              );
              return;
            }

            _recordFailure(
              CallFailureKind.unknown,
              'تعذر الاتصال بالبث المباشر ($err). تحقق من الاتصال بالإنترنت.',
            );
          },
        ),
      );

      _engine = engine;
      return engine;
    } catch (e) {
      debugPrint('Agora initialize failed: $e');
      _recordFailure(
        CallFailureKind.unknown,
        'تعذر تهيئة خدمة البث المباشر حالياً.',
      );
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

  Future<void> _releaseEngine() async {
    final engine = _engine;
    _engine = null;
    if (engine == null) return;

    try {
      await engine.stopPreview();
    } catch (_) {}
    try {
      await engine.disableVideo();
    } catch (_) {}
    try {
      await engine.disableAudio();
    } catch (_) {}
    try {
      await engine.leaveChannel();
    } catch (_) {}
    try {
      await engine.release();
    } catch (e) {
      debugPrint('Agora engine release failed: $e');
    }
  }

  // ---------------------------------------------------------------------------
  // التحقق من المفتاح والأذونات و Wakelock
  // ---------------------------------------------------------------------------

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
    _recordFailure(
      CallFailureKind.authOrToken,
      'خدمة البث المرئي غير مهيأة حالياً. مفتاح أغورا غير متوفر.',
    );
  }

  Future<bool> _ensurePermissions({required bool requireCamera}) async {
    try {
      final micStatus = await Permission.microphone.request();
      if (!micStatus.isGranted) {
        _recordFailure(
          CallFailureKind.permissionDenied,
          'إذن الميكروفون مطلوب لإجراء المكالمة الصوتية. يرجى تفعيله من الإعدادات.',
        );
        return false;
      }

      if (requireCamera) {
        final camStatus = await Permission.camera.request();
        if (!camStatus.isGranted) {
          _recordFailure(
            CallFailureKind.permissionDenied,
            'إذن الكاميرا مطلوب لمشاركة الرؤية مع فرد العائلة. يرجى تفعيله من الإعدادات.',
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
      await WakelockPlus.enable();
    } catch (e) {
      debugPrint('WakelockPlus.enable failed: $e');
    }
  }

  Future<void> _disableWakelock() async {
    try {
      await WakelockPlus.disable();
    } catch (e) {
      debugPrint('WakelockPlus.disable failed: $e');
    }
  }
}
