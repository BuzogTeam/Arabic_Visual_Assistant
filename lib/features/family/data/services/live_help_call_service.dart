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

/// خدمة البث المباشر (كاميرا الكفيف الخلفية + صوت ثنائي الاتجاه عبر Agora).
///
/// تلتزم بضوابط الخصوصية الصارمة:
/// - لا تفتح الكاميرا الخلفية للكفيف إلا بعد تحوّل حالة الطلب في Firestore
///   إلى [HelpRequestStatus.blindApproved].
/// - تحرّر الكاميرا ومحرك Agora بالكامل داخل [leaveCall] و[dispose]
///   لعدم التعارض مع `camera_helper.dart`.
class LiveHelpCallService {
  LiveHelpCallService({
    TtsHapticService? tts,
    FamilyRemoteRepository? repository,
  })  : _tts = tts ?? TtsHapticService.instance,
        _repo = repository ?? FamilyRemoteRepository.instance;

  final TtsHapticService _tts;
  final FamilyRemoteRepository _repo;

  final StreamController<CallConnectionState> _connectionStateController =
      StreamController<CallConnectionState>.broadcast();

  RtcEngine? _engine;
  StreamSubscription<HelpRequestModel?>? _requestSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _torchSub;

  CallConnectionState _currentState = CallConnectionState.idle;
  String? _activeRequestId;
  String? _activeChannelId;
  String _effectiveAppId = '';
  String _helperDisplayName = 'فرد العائلة';
  bool _isBlindUser = false;
  bool _isMuted = false;
  bool _isTorchOn = false;
  bool _isLeaving = false;
  bool _isDisposed = false;
  bool _blindMediaStarted = false;
  bool _announcedConnected = false;
  int? _remoteUid;

  /// بث تغيّرات حالة الاتصال.
  Stream<CallConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  /// الحالة الحالية للاتصال.
  CallConnectionState get currentState => _currentState;

  /// محرك Agora الحالي (لاستخدامه مع `AgoraVideoView` في واجهة المساعد).
  RtcEngine? get engine => _engine;

  /// معرّف الطرف الآخر في القناة (إن وُجد).
  int? get remoteUid => _remoteUid;

  /// هل الميكروفون مكتوم حالياً؟
  bool get isMuted => _isMuted;

  /// هل الفلاش مفعّل حالياً؟
  bool get isTorchOn => _isTorchOn;

  void _emitState(CallConnectionState state) {
    _currentState = state;
    if (!_isDisposed && !_connectionStateController.isClosed) {
      _connectionStateController.add(state);
    }
  }

  /// انضمام الكفيف إلى جلسة المساعدة المباشرة.
  ///
  /// لا تفتح الكاميرا الخلفية إلا بعد تحوّل حالة الطلب في Firestore إلى
  /// [HelpRequestStatus.blindApproved] (أو [HelpRequestStatus.connected]).
  Future<void> joinAsBlindUser({
    required String channelId,
    required String appId,
    String? requestId,
    String? helperName,
  }) async {
    if (_isDisposed) return;
    _isBlindUser = true;
    _isLeaving = false;
    _blindMediaStarted = false;
    _announcedConnected = false;
    _activeChannelId = channelId;
    _activeRequestId = requestId;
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

    // في حال عدم تمرير requestId مباشرةً، لا نفتح الكاميرا إلا عند وجود موافقة صريحة.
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
  }) async {
    if (_isDisposed) return;
    _isBlindUser = false;
    _isLeaving = false;
    _announcedConnected = false;
    _activeChannelId = channelId;
    _activeRequestId = requestId;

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

  /// يستمع لتغيّر حالة الطلب في Firestore على جهاز المرافق لإنهاء المكالمة تلقائياً
  /// فور إنهاء أو إلغاء الجلسة من طرف الكفيف (بدلاً من البقاء في حالة reconnecting).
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

  /// كتم أو إلغاء كتم الميكروفون المحلي.
  Future<void> toggleMute(bool mute) async {
    _isMuted = mute;
    try {
      await _engine?.muteLocalAudioStream(mute);
    } catch (e) {
      debugPrint('LiveHelpCallService.toggleMute failed: $e');
    }
  }

  /// التحكم في فلاش الكاميرا الخلفية (مباشرةً لدى الكفيف أو عبر Firestore لدى المساعد).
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

  /// إنهاء المكالمة وتحرير جميع الموارد وتحديث Firestore إلى `ended`.
  Future<void> leaveCall() async {
    if (_isLeaving) return;
    _isLeaving = true;

    try {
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

  /// تحرير جميع الموارد والكاميرا لمنع تسرب الذاكرة أو التعارض مع `camera_helper.dart`.
  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _isLeaving = true;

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

        // مرحلة الانتظار (accepted): ممنوع فتح الكاميرا قبل blindApproved.
        if (model.status == HelpRequestStatus.pending ||
            model.status == HelpRequestStatus.accepted) {
          if (_currentState != CallConnectionState.waitingApproval) {
            _emitState(CallConnectionState.waitingApproval);
          }
          return;
        }

        // مرحلة الموافقة: افتح الكاميرا الخلفية وابدأ البث.
        if ((model.status == HelpRequestStatus.blindApproved ||
                model.status == HelpRequestStatus.connected) &&
            !_blindMediaStarted) {
          _blindMediaStarted = true;
          final channel =
              model.agoraChannelId.isNotEmpty ? model.agoraChannelId : (_activeChannelId ?? '');
          await _startBlindAgoraSession(
            channelId: channel,
            appId: _effectiveAppId,
            requestId: requestId,
          );
          return;
        }

        // إنهاء الجلسة من الطرف الآخر.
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

    // الاستماع لأمر الفلاش من فرد العائلة عبر مستند الطلب في Firestore.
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
  // تهيئة وتشغيل Agora بأمان داخل try/catch
  // ---------------------------------------------------------------------------

  Future<void> _startBlindAgoraSession({
    required String channelId,
    required String appId,
    required String requestId,
  }) async {
    if (channelId.isEmpty) {
      _emitState(CallConnectionState.failed);
      await _tts.feedback(
        'تعذر بدء البث لعدم توفر معرّف القناة.',
        kind: HapticKind.warning,
      );
      return;
    }

    _emitState(CallConnectionState.connecting);
    try {
      final engine = await _createAndInitEngine(appId);
      if (engine == null) return;

      await engine.setChannelProfile(
        ChannelProfileType.channelProfileCommunication,
      );
      await engine.enableAudio();
      await engine.setCameraCapturerConfiguration(
        const CameraCapturerConfiguration(
          cameraDirection: CameraDirection.cameraRear,
        ),
      );
      await engine.enableVideo();
      await engine.startPreview();

      await engine.joinChannel(
        token: '',
        channelId: channelId,
        uid: 0,
        options: const ChannelMediaOptions(
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          publishCameraTrack: true,
          publishMicrophoneTrack: true,
          autoSubscribeAudio: true,
          autoSubscribeVideo: false,
        ),
      );

      await _enableWakelock();
      // ننتظر رد النداء الفعلي onJoinChannelSuccess قبل بث connected والنطق للمستخدم.
    } catch (e) {
      debugPrint('LiveHelpCallService._startBlindAgoraSession failed: $e');
      _blindMediaStarted = false;
      await _releaseEngine();
      await _disableWakelock();
      _emitState(CallConnectionState.failed);
      await _tts.feedback(
        'تعذر تشغيل البث المباشر. تأكد من الاتصال بالإنترنت وإعدادات الخدمة.',
        kind: HapticKind.warning,
      );
    }
  }

  Future<void> _startHelperAgoraSession({
    required String channelId,
    required String appId,
  }) async {
    if (channelId.isEmpty) {
      _emitState(CallConnectionState.failed);
      return;
    }

    _emitState(CallConnectionState.connecting);
    try {
      final engine = await _createAndInitEngine(appId);
      if (engine == null) return;

      await engine.setChannelProfile(
        ChannelProfileType.channelProfileCommunication,
      );
      await engine.enableAudio();
      await engine.enableVideo();
      // تعطيل الكاميرا المحلية للمساعد صراحةً حتى لا تُفتح كاميرا جهازه دون داعٍ.
      await engine.enableLocalVideo(false);

      // المساعد يستقبل فيديو الكفيف فقط ويتحدث عبر الميكروفون دون بث كاميرته.
      await engine.joinChannel(
        token: '',
        channelId: channelId,
        uid: 0,
        options: const ChannelMediaOptions(
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          publishCameraTrack: false,
          publishMicrophoneTrack: true,
          autoSubscribeAudio: true,
          autoSubscribeVideo: true,
        ),
      );

      await _enableWakelock();
      // ننتظر رد النداء الفعلي onJoinChannelSuccess قبل بث connected.
    } catch (e) {
      debugPrint('LiveHelpCallService._startHelperAgoraSession failed: $e');
      await _releaseEngine();
      await _disableWakelock();
      _emitState(CallConnectionState.failed);
      await _tts.feedback(
        'تعذر الاتصال بجلسة المساعدة المرئية.',
        kind: HapticKind.warning,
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
            if (_isDisposed || _isLeaving) return;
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
          onUserJoined: (RtcConnection connection, int remoteUid, int elapsed) {
            if (_isDisposed || _isLeaving) return;
            _remoteUid = remoteUid;
            _emitState(CallConnectionState.connected);
          },
          onUserOffline: (
            RtcConnection connection,
            int remoteUid,
            UserOfflineReasonType reason,
          ) {
            if (_isDisposed || _isLeaving) return;
            if (_remoteUid == remoteUid) {
              _remoteUid = null;
            }
            if (_isBlindUser) {
              _tts.feedback(
                'انقطع الاتصال مع المساعد',
                kind: HapticKind.warning,
              );
            }
            _emitState(CallConnectionState.reconnecting);
          },
          onConnectionStateChanged: (
            RtcConnection connection,
            ConnectionStateType state,
            ConnectionChangedReasonType reason,
          ) {
            if (_isDisposed || _isLeaving) return;
            switch (state) {
              case ConnectionStateType.connectionStateConnecting:
                _emitState(CallConnectionState.connecting);
                break;
              case ConnectionStateType.connectionStateConnected:
                _emitState(CallConnectionState.connected);
                break;
              case ConnectionStateType.connectionStateReconnecting:
                _emitState(CallConnectionState.reconnecting);
                if (_isBlindUser) {
                  _tts.feedback(
                    'انقطع الاتصال مع المساعد',
                    kind: HapticKind.warning,
                  );
                }
                break;
              case ConnectionStateType.connectionStateDisconnected:
                _emitState(CallConnectionState.disconnected);
                break;
              case ConnectionStateType.connectionStateFailed:
                _emitState(CallConnectionState.failed);
                if (_isBlindUser) {
                  _tts.feedback(
                    'انقطع الاتصال مع المساعد',
                    kind: HapticKind.warning,
                  );
                }
                break;
            }
          },
          onError: (ErrorCodeType err, String msg) {
            debugPrint('Agora onError($err): $msg');
            if (_isDisposed || _isLeaving) return;
            _emitState(CallConnectionState.failed);
            unawaited(
              _tts.feedback(
                'تعذر الاتصال بالبث المباشر. تأكد من الاتصال بالإنترنت وإعدادات الخدمة.',
                kind: HapticKind.warning,
              ),
            );
          },
        ),
      );

      _engine = engine;
      return engine;
    } catch (e) {
      debugPrint('Agora initialize failed: $e');
      _emitState(CallConnectionState.failed);
      await _tts.feedback(
        'تعذر تهيئة خدمة البث المباشر حالياً.',
        kind: HapticKind.warning,
      );
      return null;
    }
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
    _emitState(CallConnectionState.failed);
    await _tts.feedback(
      'خدمة البث المرئي غير مهيأة حالياً. مفتاح أغورا غير متوفر.',
      kind: HapticKind.warning,
    );
  }

  Future<bool> _ensurePermissions({required bool requireCamera}) async {
    try {
      final micStatus = await Permission.microphone.request();
      if (!micStatus.isGranted) {
        _emitState(CallConnectionState.failed);
        await _tts.feedback(
          'إذن الميكروفون مطلوب لإجراء المكالمة الصوتية. يرجى تفعيله من الإعدادات.',
          kind: HapticKind.warning,
        );
        return false;
      }

      if (requireCamera) {
        final camStatus = await Permission.camera.request();
        if (!camStatus.isGranted) {
          _emitState(CallConnectionState.failed);
          await _tts.feedback(
            'إذن الكاميرا مطلوب لمشاركة الرؤية مع فرد العائلة. يرجى تفعيله من الإعدادات.',
            kind: HapticKind.warning,
          );
          return false;
        }
      }

      return true;
    } catch (e) {
      debugPrint('LiveHelpCallService._ensurePermissions failed: $e');
      _emitState(CallConnectionState.failed);
      await _tts.feedback(
        'تعذر التحقق من أذونات الكاميرا والميكروفون.',
        kind: HapticKind.warning,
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
