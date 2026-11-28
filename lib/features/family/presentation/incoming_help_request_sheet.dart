import 'dart:async';

import 'package:flutter/material.dart';

import '../../../config/api_keys.dart';
import '../../../core/app_contracts.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../data/family_remote_repository.dart';
import 'helper_live_video_screen.dart';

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
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.background,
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

  StreamSubscription<HelpRequestModel?>? _sub;
  late HelpRequestModel _current;
  bool _busy = false;
  bool _acceptedByMe = false;
  bool _navigatedToVideo = false;
  String? _takenByOtherName;

  @override
  void initState() {
    super.initState();
    _current = widget.request;
    _acceptedByMe =
        _current.acceptedByUserId != null &&
        _current.acceptedByUserId == _service.uid;
    if (_current.status == HelpRequestStatus.accepted && !_acceptedByMe) {
      _takenByOtherName = _current.acceptedByName ?? 'فرد آخر';
    }

    _sub = FamilyRemoteRepository.instance
        .streamHelpRequest(widget.request.requestId)
        .listen((model) {
      if (!mounted || model == null) return;
      setState(() {
        _current = model;
        if (model.status == HelpRequestStatus.accepted &&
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
    });
  }

  Future<void> _acceptRequest() async {
    if (_busy) return;
    setState(() => _busy = true);
    final result = await _service.acceptHelpRequest(_current.requestId);
    if (!mounted) return;

    if (result == null) {
      setState(() {
        _busy = false;
        _acceptedByMe = false;
        _takenByOtherName = _current.acceptedByName ?? 'فرد آخر';
      });
      _tts.feedback(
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

    // قراءة agoraAppId مباشرة من lib/config/api_keys.dart عند بدء البث.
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
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final requestType =
        _current.targetMemberId != null ? 'طلب مساعدة مباشر' : 'طلب مساعدة عام';

    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(AppConstants.screenPadding),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_takenByOtherName != null) ...[
              Semantics(
                liveRegion: true,
                child: InfoCard(
                  borderColor: AppColors.sky,
                  child: Column(
                    children: [
                      const Icon(Icons.check_circle,
                          color: AppColors.sky, size: 48),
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
              const SizedBox(height: AppConstants.spacing),
              BigActionButton(
                icon: Icons.check,
                label: 'حسناً',
                hint: 'يغلق هذه النافذة',
                background: AppColors.sky,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ] else if (_acceptedByMe) ...[
              Semantics(
                liveRegion: true,
                child: InfoCard(
                  borderColor: AppColors.success,
                  child: Column(
                    children: [
                      const SizedBox(
                        width: 48,
                        height: 48,
                        child: CircularProgressIndicator(
                          strokeWidth: 5,
                          color: AppColors.success,
                        ),
                      ),
                      const SizedBox(height: AppConstants.spacing),
                      Text(
                        'في انتظار موافقة الكفيف على فتح الكاميرا...',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'سيبدأ البث المرئي تلقائياً فور موافقته.',
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: AppConstants.spacing),
              BigActionButton(
                icon: Icons.close,
                label: 'إغلاق',
                hint: 'يغلق نافذة الانتظار',
                background: AppColors.surfaceHigh,
                foreground: AppColors.danger,
                borderColor: AppColors.danger,
                onPressed: () => Navigator.of(context).pop(),
              ),
            ] else ...[
              InfoCard(
                borderColor: AppColors.yellow,
                child: Column(
                  children: [
                    const Icon(
                      Icons.sos,
                      color: AppColors.yellow,
                      size: 48,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      widget.blindUserName,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.headlineMedium,
                    ),
                    const SizedBox(height: 6),
                    Text(
                      requestType,
                      textAlign: TextAlign.center,
                      style: theme.textTheme.titleMedium?.copyWith(
                        color: AppColors.sky,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppConstants.spacing),
              BigActionButton(
                icon: Icons.check_circle,
                label: 'قبول المساعدة',
                hint: 'يقبل طلب المساعدة وينتظر موافقة الكفيف على الكاميرا',
                background: AppColors.success,
                foreground: AppColors.onAccent,
                speakOnPress: '',
                onPressed: _busy ? null : _acceptRequest,
              ),
              const SizedBox(height: AppConstants.spacing),
              BigActionButton(
                icon: Icons.cancel,
                label: 'اعتذار',
                hint: 'يرفض الاستجابة لهذا الطلب ويغلق النافذة',
                background: AppColors.surfaceHigh,
                foreground: AppColors.danger,
                borderColor: AppColors.danger,
                onPressed: _busy ? null : () => Navigator.of(context).pop(),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
