import 'dart:async';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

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

/// نسخة مؤقتة للتسليم (بدون Agora) تحافظ على واجهة الاستدعاء والحالة وتدعم النطق والأذونات.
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

  StreamSubscription<HelpRequestModel?>? _requestSub;
  StreamSubscription<DocumentSnapshot<Map<String, dynamic>>>? _torchSub;

  CallConnectionState _currentState = CallConnectionState.idle;
  String? _activeRequestId;
  String? _activeChannelId;
  String _helperDisplayName = 'فرد العائلة';
  bool _isBlindUser = false;
  bool _isMuted = false;
  bool _isTorchOn = false;
  bool _isLeaving = false;
  bool _isDisposed = false;
  int? _remoteUid;

  Stream<CallConnectionState> get connectionStateStream =>
      _connectionStateController.stream;

  CallConnectionState get currentState => _currentState;

  /// غير متاح في النسخة المؤقتة بعد استبعاد Agora.
  Object? get engine => null;

  int? get remoteUid => _remoteUid;
  bool get isMuted => _isMuted;
  bool get isTorchOn => _isTorchOn;

  void _emitState(CallConnectionState state) {
    _currentState = state;
    if (!_isDisposed && !_connectionStateController.isClosed) {
      _connectionStateController.add(state);
    }
  }

  Future<void> joinAsBlindUser({
    required String channelId,
    required String appId,
    String? requestId,
    String? helperName,
  }) async {
    if (_isDisposed) return;
    _isBlindUser = true;
    _isLeaving = false;
    _activeChannelId = channelId;
    _activeRequestId = requestId;
    if (helperName != null && helperName.trim().isNotEmpty) {
      _helperDisplayName = helperName.trim();
    }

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

  Future<void> joinAsFamilyHelper({
    required String channelId,
    required String appId,
    String? requestId,
  }) async {
    if (_isDisposed) return;
    _isBlindUser = false;
    _isLeaving = false;
    _activeChannelId = channelId;
    _activeRequestId = requestId;

    final hasPermissions = await _ensurePermissions(requireCamera: false);
    if (!hasPermissions) return;

    await _enableWakelock();
    _emitState(CallConnectionState.connected);
    await _tts.feedback(
      'تم الانضمام إلى جلسة المساعدة مع $_helperDisplayName.',
      kind: HapticKind.success,
    );
  }

  Future<void> toggleMute(bool mute) async {
    _isMuted = mute;
  }

  Future<void> setTorchEnabled(bool enabled) async {
    _isTorchOn = enabled;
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

    await _requestSub?.cancel();
    _requestSub = null;
    await _torchSub?.cancel();
    _torchSub = null;

    await _disableWakelock();

    final reqId = _activeRequestId;
    _activeRequestId = null;
    _activeChannelId = null;
    _remoteUid = null;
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
  }

  void dispose() {
    if (_isDisposed) return;
    _isDisposed = true;
    _isLeaving = true;

    _requestSub?.cancel();
    _requestSub = null;
    _torchSub?.cancel();
    _torchSub = null;

    unawaited(_disableWakelock());

    if (!_connectionStateController.isClosed) {
      _connectionStateController.close();
    }
  }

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

        if (model.status == HelpRequestStatus.blindApproved ||
            model.status == HelpRequestStatus.connected) {
          await _enableWakelock();
          try {
            await _repo.updateRequestStatus(requestId, HelpRequestStatus.connected);
          } catch (e) {
            debugPrint('Failed to update status to connected: $e');
          }
          _emitState(CallConnectionState.connected);
          await _tts.feedback(
            'تمت الموافقة على الجلسة مع $_helperDisplayName.',
            kind: HapticKind.success,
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
        _isTorchOn = desiredTorch;
      },
      onError: (Object e) {
        debugPrint('LiveHelpCallService torch stream error: $e');
      },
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
