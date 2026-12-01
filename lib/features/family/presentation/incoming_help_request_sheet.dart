import 'dart:async';

import 'package:flutter/material.dart';

import '../../../config/api_keys.dart';
import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../services/local_audio_alert_service.dart';
import '../data/family_remote_repository.dart';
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
  }) {
    final scheme = Theme.of(context).colorScheme;
    return showModalBottomSheet<void>(
      context: context,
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
  }

  @override
  State<IncomingHelpRequestSheet> createState() =>
      _IncomingHelpRequestSheetState();
}

class _IncomingHelpRequestSheetState extends State<IncomingHelpRequestSheet> {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;
  final LocalAudioAlertService _audioAlert = LocalAudioAlertService();

  StreamSubscription<HelpRequestModel?>? _sub;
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
    _acceptedByMe = _current.acceptedByUserId != null &&
        _current.acceptedByUserId == _service.uid;

    if (_isClosedStatus(_current.status)) {
      _closedMessage = _closedMessageFor(_current.status);
    } else if (_current.status == HelpRequestStatus.accepted &&
        !_acceptedByMe) {
      _takenByOtherName = _current.acceptedByName ?? 'فرد آخر';
    } else if (_current.status == HelpRequestStatus.pending && !_acceptedByMe) {
      WidgetsBinding.instance.addPostFrameCallback((_) async {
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

    _sub = FamilyRemoteRepository.instance
        .streamHelpRequest(widget.request.requestId)
        .listen(
      (model) {
        if (!mounted || model == null) return;
        setState(() {
          _current = model;
          _errorMessage = null;
          if (_isClosedStatus(model.status)) {
            _closedMessage = _closedMessageFor(model.status);
          } else if (model.status == HelpRequestStatus.accepted &&
              model.acceptedByUserId != _service.uid) {
            _acceptedByMe = false;
            _takenByOtherName = model.acceptedByName ?? 'فرد آخر';
          }
        });

        if (_acceptedByMe &&
            (model.status == HelpRequestStatus.blindApproved ||
                model.status == HelpRequestStatus.connected) &&
            !_navigatedToVideo) {
          _openLiveVideo(model);
        }
      },
      onError: (Object _) {
        if (!mounted) return;
        setState(() {
          _errorMessage = 'تعذر تحديث حالة الطلب. تحقق من الاتصال بالإنترنت.';
        });
      },
    );
  }

  bool _isClosedStatus(HelpRequestStatus status) =>
      status == HelpRequestStatus.cancelled ||
      status == HelpRequestStatus.timeout ||
      status == HelpRequestStatus.ended;

  String _closedMessageFor(HelpRequestStatus status) {
    switch (status) {
      case HelpRequestStatus.cancelled:
        return 'تم إلغاء طلب المساعدة.';
      case HelpRequestStatus.timeout:
        return 'انتهت مهلة طلب المساعدة.';
      case HelpRequestStatus.ended:
        return 'انتهت جلسة المساعدة.';
      default:
        return 'الطلب لم يعد نشطاً.';
    }
  }

  Future<void> _acceptRequest() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _errorMessage = null;
    });

    final result = await _service.acceptHelpRequest(_current.requestId);
    if (!mounted) return;

    if (result == null) {
      setState(() {
        _busy = false;
        _acceptedByMe = false;
        if (_isClosedStatus(_current.status)) {
          _closedMessage = _closedMessageFor(_current.status);
        } else {
          _takenByOtherName = _current.acceptedByName ?? 'فرد آخر';
        }
      });
      _tts.feedback(
        _closedMessage ??
            'تقدم $_takenByOtherName لمساعدة ${widget.blindUserName}',
        kind: HapticKind.warning,
      );
      return;
    }

    setState(() {
      _busy = false;
      _current = result;
      _acceptedByMe = true;
    });
    _tts.feedback(
      'تم قبول الطلب. في انتظار موافقة الكفيف على فتح الكاميرا.',
      kind: HapticKind.success,
    );

    if (result.status == HelpRequestStatus.blindApproved ||
        result.status == HelpRequestStatus.connected) {
      await _openLiveVideo(result);
    }
  }

  Future<void> _openLiveVideo(HelpRequestModel model) async {
    if (_navigatedToVideo) return;
    _navigatedToVideo = true;

    await _service.callService.joinAsFamilyHelper(
      channelId: model.agoraChannelId,
      appId: ApiKeys.agoraAppId,
      requestId: model.requestId,
    );

    if (!mounted) return;
    final navigator = Navigator.of(context);
    navigator.pop();
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (_) => HelperLiveVideoScreen(
          request: model,
          blindUserName: widget.blindUserName,
        ),
      ),
    );
  }

  @override
  void dispose() {
    _sub?.cancel();
    unawaited(_audioAlert.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final requestType =
        _current.targetMemberId != null ? 'طلب مساعدة مباشر' : 'طلب مساعدة عام';

    return SafeArea(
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
                  color: AppColors.border,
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
                child: FamilyCard(
                  backgroundColor: AppColors.background,
                  child: Column(
                    children: [
                      const Icon(
                        Icons.info_outline_rounded,
                        color: AppColors.textSecondary,
                        size: 44,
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
              const SizedBox(height: FamilyDesign.itemGap),
              FamilyActionButton(
                icon: Icons.check_rounded,
                label: 'حسناً',
                hint: 'يغلق هذه النافذة',
                tone: FamilyButtonTone.secondary,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ] else if (_takenByOtherName != null) ...[
              Semantics(
                liveRegion: true,
                child: FamilyCard(
                  backgroundColor: AppColors.background,
                  child: Column(
                    children: [
                      const Icon(
                        Icons.check_circle_outline_rounded,
                        color: AppColors.success,
                        size: 44,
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
              const SizedBox(height: FamilyDesign.itemGap),
              FamilyActionButton(
                icon: Icons.check_rounded,
                label: 'حسناً',
                hint: 'يغلق هذه النافذة',
                tone: FamilyButtonTone.secondary,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ] else if (_acceptedByMe) ...[
              Semantics(
                liveRegion: true,
                child: FamilyCard(
                  backgroundColor: AppColors.background,
                  borderColor: AppColors.success.withValues(alpha: 0.45),
                  child: Column(
                    children: [
                      const SizedBox(
                        width: 44,
                        height: 44,
                        child: CircularProgressIndicator(
                          strokeWidth: 4,
                          color: AppColors.success,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        'في انتظار موافقة الكفيف على فتح الكاميرا…',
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
              const SizedBox(height: FamilyDesign.itemGap),
              FamilyActionButton(
                icon: Icons.close_rounded,
                label: 'إغلاق',
                hint: 'يغلق نافذة الانتظار',
                tone: FamilyButtonTone.secondary,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ] else ...[
              FamilyCard(
                backgroundColor: AppColors.background,
                child: Column(
                  children: [
                    Icon(
                      Icons.sos_rounded,
                      color: scheme.primary,
                      size: 44,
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
                onPressed: _busy ? null : () => Navigator.of(context).pop(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
