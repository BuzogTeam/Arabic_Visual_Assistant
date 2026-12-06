import 'dart:async';

import 'package:flutter/material.dart';

import '../../../config/api_keys.dart';
import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../services/local_audio_alert_service.dart';
import '../../../theme/app_theme.dart';
import '../data/family_remote_repository.dart';
import '../data/services/fcm_call_notification_service.dart';
import '../data/services/incoming_call_bridge.dart';
import 'helper_live_video_screen.dart';
import 'widgets/family_ui_components.dart';

/// شاشة/حوار استلام طلب المساعدة لفرد العائلة.
class IncomingHelpRequestSheet extends StatefulWidget {
  const IncomingHelpRequestSheet({
    super.key,
    required this.request,
    this.blindUserName = 'أحد أفراد العائلة',
  });

  final HelpRequestModel request;
  final String blindUserName;

  static Future<void> show(
    BuildContext context, {
    required HelpRequestModel request,
    String blindUserName = 'أحد أفراد العائلة',
  }) async {
    final reqId = request.requestId.trim();
    if (reqId.isNotEmpty &&
        !FamilyHelpService.instance.tryAcquireIncomingSheetLock(reqId)) {
      return;
    }
    try {
      final scheme = Theme.of(context).colorScheme;
      await showModalBottomSheet<void>(
        context: context,
        useRootNavigator: true,
        isScrollControlled: true,
        backgroundColor: scheme.surface,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        builder: (_) => IncomingHelpRequestSheet(
          request: request,
          blindUserName: blindUserName,
        ),
      );
    } finally {
      if (reqId.isNotEmpty) {
        FamilyHelpService.instance.releaseIncomingSheetLock(reqId);
      }
    }
  }

  @override
  State<IncomingHelpRequestSheet> createState() =>
      _IncomingHelpRequestSheetState();
}

class _IncomingHelpRequestSheetState extends State<IncomingHelpRequestSheet> {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;
  final LocalAudioAlertService _audioAlert =
      LocalAudioAlertService(isEmergencyCallAlert: true);

  StreamSubscription<HelpRequestModel?>? _sub;
  StreamSubscription<HelpRequestModel>? _globalUpdateSub;
  Timer? _autoDismissTimer;
  late HelpRequestModel _current;
  bool _busy = false;
  bool _acceptedByMe = false;
  bool _navigatedToVideo = false;
  String? _takenByOtherName;
  String? _closedMessage;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _current = widget.request;
    unawaited(
      IncomingCallBridge.instance.dismissIncomingCall(_current.requestId),
    );
    _acceptedByMe = _current.acceptedByUserId != null &&
        _current.acceptedByUserId == _service.uid;

    if (_isClosedStatus(_current.status)) {
      _closedMessage = _closedMessageFor(_current.status);
    } else if (_current.status == HelpRequestStatus.pending &&
        DateTime.now().isAfter(_current.expiresAt)) {
      _closedMessage = _closedMessageFor(HelpRequestStatus.timeout);
    } else if (_current.status == HelpRequestStatus.accepted &&
        !_acceptedByMe) {
      _takenByOtherName = _current.acceptedByName ?? 'فرد آخر';
    } else if (_current.status == HelpRequestStatus.pending && !_acceptedByMe) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        if (!mounted ||
            _acceptedByMe ||
            _takenByOtherName != null ||
            _closedMessage != null) {
          return;
        }
        _tts.haptic(HapticKind.danger);
        await _audioAlert.playAlert(
          'assets/audio/mixkit-urgent-simple-tone-loop-2976.wav',
        );
        if (mounted &&
            !_acceptedByMe &&
            _takenByOtherName == null &&
            _closedMessage == null) {
          await _tts.speak(
            'نداء مساعدة عاجل من ${widget.blindUserName}. اضغط قبول المساعدة للاستجابة.',
          );
        }
      });
    }

    _globalUpdateSub = _service.incomingRequestUpdates
        .where((m) => m.requestId == widget.request.requestId)
        .listen(_handleIncomingModelUpdate);

    try {
      _sub = FamilyRemoteRepository.instance
          .streamHelpRequest(widget.request.requestId)
          .listen(
        (model) {
          if (model != null) {
            _handleIncomingModelUpdate(model);
          }
        },
        onError: (Object _) {
          if (!mounted) return;
          const msg = 'تعذر تحديث حالة الطلب. تحقق من الاتصال بالإنترنت.';
          setState(() {
            _errorMessage = msg;
          });
          _tts.feedback(msg, kind: HapticKind.warning);
        },
      );
    } catch (e) {
      debugPrint('IncomingHelpRequestSheet streamHelpRequest skipped: $e');
    }
  }

  void _handleIncomingModelUpdate(HelpRequestModel model) {
    if (!mounted) return;
    final wasAlreadyDismissing =
        _closedMessage != null || _takenByOtherName != null;
    final isClosed = _isClosedStatus(model.status);
    final takenByOther = (model.status == HelpRequestStatus.accepted ||
            model.status == HelpRequestStatus.blindApproved ||
            model.status == HelpRequestStatus.connected) &&
        model.acceptedByUserId != null &&
        model.acceptedByUserId!.trim().isNotEmpty &&
        model.acceptedByUserId != _service.uid;

    setState(() {
      _current = model;
      _errorMessage = null;
      if (isClosed) {
        _closedMessage = _closedMessageFor(model.status);
      } else if (takenByOther) {
        _acceptedByMe = false;
        _takenByOtherName = model.acceptedByName ?? 'فرد آخر';
      }
    });

    if (isClosed) {
      unawaited(_audioAlert.stop());
      unawaited(_tts.stop());
      unawaited(
        IncomingCallBridge.instance.dismissIncomingCall(model.requestId),
      );
      unawaited(
        FcmCallNotificationService.instance
            .syncHelpRequestStatusToNotificationBar(
          requestId: model.requestId,
          status: model.status,
          peerName: widget.blindUserName,
        ),
      );
      if (!wasAlreadyDismissing) {
        _scheduleAutoDismiss();
      }
    } else if (takenByOther) {
      unawaited(_audioAlert.stop());
      unawaited(_tts.stop());
      unawaited(
        IncomingCallBridge.instance.dismissIncomingCall(model.requestId),
      );
      unawaited(
        FcmCallNotificationService.instance
            .dismissIncomingCallNotification(model.requestId),
      );
      if (!wasAlreadyDismissing) {
        _scheduleAutoDismiss();
      }
    }

    if (_acceptedByMe &&
        (model.status == HelpRequestStatus.blindApproved ||
            model.status == HelpRequestStatus.connected) &&
        !_navigatedToVideo) {
      _openLiveVideo(model);
    }
  }

  void _scheduleAutoDismiss() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = Timer(const Duration(milliseconds: 900), () {
      if (mounted) {
        _safeCloseSheet();
      }
    });
  }

  bool _isClosedStatus(HelpRequestStatus status) =>
      status == HelpRequestStatus.cancelled ||
      status == HelpRequestStatus.timeout ||
      status == HelpRequestStatus.ended ||
      status == HelpRequestStatus.declined;

  String _closedMessageFor(HelpRequestStatus status) {
    switch (status) {
      case HelpRequestStatus.cancelled:
        return 'تم إلغاء طلب المساعدة.';
      case HelpRequestStatus.timeout:
        return 'انتهت مهلة طلب المساعدة.';
      case HelpRequestStatus.ended:
        return 'انتهت جلسة المساعدة.';
      case HelpRequestStatus.declined:
        return 'تم رفض طلب المساعدة.';
      default:
        return 'الطلب لم يعد نشطاً.';
    }
  }

  Future<void> _acceptRequest() async {
    if (_busy) return;
    unawaited(_audioAlert.stop());
    setState(() {
      _busy = true;
      _errorMessage = null;
    });

    final result = await _service.acceptHelpRequest(_current.requestId);
    if (!mounted) return;

    if (result == null) {
      var spokenFeedback = '';
      setState(() {
        _busy = false;
        _acceptedByMe = false;
        if (_isClosedStatus(_current.status)) {
          _closedMessage = _closedMessageFor(_current.status);
          spokenFeedback = _closedMessage!;
        } else if (DateTime.now().isAfter(_current.expiresAt)) {
          _closedMessage = _closedMessageFor(HelpRequestStatus.timeout);
          spokenFeedback = _closedMessage!;
        } else if (_current.acceptedByUserId != null &&
            _current.acceptedByUserId != _service.uid) {
          _takenByOtherName = _current.acceptedByName ?? 'فرد آخر';
          spokenFeedback =
              'تقدم $_takenByOtherName لمساعدة ${widget.blindUserName}';
        } else {
          _errorMessage =
              'تعذر قبول الطلب حالياً. تحقق من الاتصال بالإنترنت وحاول مرة أخرى.';
          spokenFeedback = _errorMessage!;
        }
      });
      _tts.feedback(spokenFeedback, kind: HapticKind.warning);
      return;
    }

    setState(() {
      _busy = false;
      _current = result;
      _acceptedByMe = true;
    });
    _tts.feedback(
      'تم قبول الطلب، بانتظار الموافقة على فتح الكاميرا.',
      kind: HapticKind.success,
    );

    if (result.status == HelpRequestStatus.blindApproved ||
        result.status == HelpRequestStatus.connected) {
      await _openLiveVideo(result);
    }
  }

  Future<void> _openLiveVideo(HelpRequestModel model) async {
    if (_navigatedToVideo) return;
    final channel = model.agoraChannelId.trim();
    if (!IncomingCallBridge.instance.tryBeginCallNavigation(channel)) {
      return;
    }
    _navigatedToVideo = true;

    unawaited(
      _service.callService.joinAsFamilyHelper(
        channelId: channel,
        appId: ApiKeys.agoraAppId,
        requestId: model.requestId,
        peerName: widget.blindUserName,
      ),
    );

    if (!mounted) {
      IncomingCallBridge.instance.cancelPendingNavigation();
      // إذا أُغلق الـ Sheet أثناء الانضمام نحرّر محرك Agora فوراً لمنع تسرب الموارد.
      await _service.endLiveCall();
      return;
    }
    IncomingCallBridge.instance.markCallScreenOpened(channel);
    final navigator = Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) {
      navigator.pop();
    }
    try {
      await navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => HelperLiveVideoScreen(
            request: model,
            blindUserName: widget.blindUserName,
          ),
        ),
      );
    } finally {
      if (!_service.hasActiveCall) {
        IncomingCallBridge.instance.releaseCallNavigation(channel);
      }
    }
  }

  bool _popped = false;

  void _declineAndCloseSheet() {
    if (_popped || !mounted) return;
    final myUid = _service.uid;
    final isDirectToMe = myUid != null &&
        myUid.isNotEmpty &&
        _current.targetMemberId == myUid &&
        _current.status == HelpRequestStatus.pending;
    if (isDirectToMe) {
      unawaited(
        FamilyRemoteRepository.instance
            .updateRequestStatus(_current.requestId, HelpRequestStatus.declined)
            .catchError((Object e) {
          debugPrint('decline direct request failed: $e');
        }),
      );
    }
    unawaited(
      FcmCallNotificationService.instance
          .dismissIncomingCallNotification(_current.requestId),
    );
    _safeCloseSheet();
  }

  void _safeCloseSheet() {
    if (_popped || !mounted) return;
    _popped = true;
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    unawaited(_audioAlert.stop());
    final navigator = Navigator.of(context, rootNavigator: true);
    if (navigator.canPop()) {
      navigator.pop();
    }
  }

  Future<void> _cancelAcceptedAndClose() async {
    if (_busy || _popped) return;
    if (_acceptedByMe && !_navigatedToVideo && _closedMessage == null) {
      setState(() => _busy = true);
      try {
        await FamilyRemoteRepository.instance.updateRequestStatus(
          _current.requestId,
          HelpRequestStatus.cancelled,
        );
      } catch (e) {
        debugPrint('cancelAcceptedAndClose failed: $e');
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _acceptedByMe = false;
      });
    }
    _safeCloseSheet();
  }

  @override
  void dispose() {
    _autoDismissTimer?.cancel();
    _autoDismissTimer = null;
    _globalUpdateSub?.cancel();
    _globalUpdateSub = null;
    _sub?.cancel();
    unawaited(_audioAlert.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final requestType =
        _current.targetMemberId != null ? 'طلب مساعدة مباشر' : 'طلب مساعدة عام';

    return PopScope(
      canPop: !_busy && !_acceptedByMe,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _acceptedByMe && !_busy) {
          unawaited(_cancelAcceptedAndClose());
        }
      },
      child: SafeArea(
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          FamilyDesign.pagePadding,
          12,
          FamilyDesign.pagePadding,
          FamilyDesign.pagePadding + MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // مقبض السحب العلوي
            Center(
              child: Container(
                width: 40,
                height: 4,
                margin: const EdgeInsets.only(bottom: 16),
                decoration: BoxDecoration(
                  color: scheme.outline,
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
            ),

            if (_errorMessage != null) ...[
              FamilyErrorCard(message: _errorMessage!),
              const SizedBox(height: FamilyDesign.itemGap),
            ],

            if (_closedMessage != null) ...[
              Semantics(
                liveRegion: true,
                child: MergeSemantics(
                  child: FamilyCard(
                    backgroundColor: extras.surfaceElevated,
                    child: Column(
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            Icons.info_outline_rounded,
                            color: extras.subtleText,
                            size: 44,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          _closedMessage!,
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: FamilyDesign.itemGap),
              FamilyActionButton(
                icon: Icons.check_rounded,
                label: 'حسناً',
                hint: 'يغلق هذه النافذة',
                tone: FamilyButtonTone.secondary,
                onPressed: _safeCloseSheet,
              ),
            ] else if (_takenByOtherName != null) ...[
              Semantics(
                liveRegion: true,
                child: MergeSemantics(
                  child: FamilyCard(
                    backgroundColor: extras.surfaceElevated,
                    child: Column(
                      children: [
                        ExcludeSemantics(
                          child: Icon(
                            Icons.check_circle_outline_rounded,
                            color: extras.success,
                            size: 44,
                          ),
                        ),
                        const SizedBox(height: 12),
                        Text(
                          'تقدم $_takenByOtherName لمساعدة ${widget.blindUserName}',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleLarge,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: FamilyDesign.itemGap),
              FamilyActionButton(
                icon: Icons.check_rounded,
                label: 'حسناً',
                hint: 'يغلق هذه النافذة',
                tone: FamilyButtonTone.secondary,
                onPressed: _safeCloseSheet,
              ),
            ] else if (_acceptedByMe) ...[
              Semantics(
                liveRegion: true,
                child: MergeSemantics(
                  child: FamilyCard(
                    backgroundColor: extras.surfaceElevated,
                    borderColor: extras.success.withValues(alpha: 0.6),
                    child: Column(
                      children: [
                        ExcludeSemantics(
                          child: SizedBox(
                            width: 44,
                            height: 44,
                            child: CircularProgressIndicator(
                              strokeWidth: 4,
                              color: extras.success,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'بانتظار موافقة صاحب الطلب على فتح الكاميرا…',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.titleLarge,
                        ),
                        const SizedBox(height: 6),
                        Text(
                          'سيبدأ البث المرئي تلقائياً فور موافقته.',
                          textAlign: TextAlign.center,
                          style: theme.textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(height: FamilyDesign.itemGap),
              FamilyActionButton(
                icon: Icons.close_rounded,
                label: 'إلغاء الاستجابة',
                hint: 'يلغي قبولك للطلب ويبلغ صاحب الطلب قبل الإغلاق',
                tone: FamilyButtonTone.danger,
                isLoading: _busy,
                onPressed: _busy ? null : _cancelAcceptedAndClose,
              ),
            ] else ...[
              MergeSemantics(
                child: FamilyCard(
                  backgroundColor: extras.surfaceElevated,
                  child: Column(
                    children: [
                      ExcludeSemantics(
                        child: Icon(
                          Icons.sos_rounded,
                          color: scheme.primary,
                          size: 44,
                        ),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        widget.blindUserName,
                        textAlign: TextAlign.center,
                        style: theme.textTheme.headlineMedium,
                      ),
                      const SizedBox(height: 8),
                      FamilyStatusBadge(
                        label: requestType,
                        color: scheme.primary,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: FamilyDesign.itemGap),
              FamilyActionButton(
                icon: Icons.check_circle_outline_rounded,
                label: 'قبول المساعدة',
                hint: 'يقبل طلب المساعدة وينتظر موافقة الكفيف على الكاميرا',
                tone: FamilyButtonTone.success,
                isLoading: _busy,
                speakOnPress: '',
                onPressed: _busy ? null : _acceptRequest,
              ),
              const SizedBox(height: FamilyDesign.itemGap),
              FamilyActionButton(
                icon: Icons.close_rounded,
                label: 'اعتذار',
                hint: 'يرفض الاستجابة لهذا الطلب ويغلق النافذة',
                tone: FamilyButtonTone.secondary,
                onPressed: _busy ? null : _declineAndCloseSheet,
              ),
            ],
          ],
        ),
      ),
    ),
    );
  }
}
