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
import '../data/services/live_help_call_service.dart';
import 'blind_active_call_screen.dart';

/// شاشة موافقة الخصوصية للكفيف (تظهر تلقائياً عند قبول فرد العائلة للطلب).
class BlindCameraConsentScreen extends StatefulWidget {
  const BlindCameraConsentScreen({
    super.key,
    required this.request,
  });

  final HelpRequestModel request;

  @override
  State<BlindCameraConsentScreen> createState() =>
      _BlindCameraConsentScreenState();
}

class _BlindCameraConsentScreenState extends State<BlindCameraConsentScreen> {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  StreamSubscription<HelpRequestModel?>? _sub;
  bool _submitting = false;

  String get _helperName =>
      (widget.request.acceptedByName?.trim().isNotEmpty ?? false)
          ? widget.request.acceptedByName!.trim()
          : 'أحد أفراد العائلة';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tts.haptic(HapticKind.success);
      _tts.speak(
        'استجاب $_helperName لطلبك. '
        'اضغط على الزر الأخضر في الأسفل للموافقة على فتح الكاميرا الخلفية وبدء المكالمة.',
      );
    });

    _sub = FamilyRemoteRepository.instance
        .streamHelpRequest(widget.request.requestId)
        .listen((model) {
      if (!mounted || model == null) return;
      if (model.status == HelpRequestStatus.cancelled ||
          model.status == HelpRequestStatus.ended) {
        Navigator.of(context).pop();
      }
    });
  }

  Future<void> _approveAndStart() async {
    if (_submitting) return;
    setState(() => _submitting = true);

    // قراءة agoraAppId مباشرة من lib/config/api_keys.dart عند بدء البث.
    final appId = ApiKeys.agoraAppId;
    await _service.approveCameraSharing(widget.request.requestId);
    if (_service.callService.currentState ==
            CallConnectionState.idle ||
        _service.callService.currentState ==
            CallConnectionState.disconnected ||
        _service.callService.currentState == CallConnectionState.failed) {
      await _service.callService.joinAsBlindUser(
        channelId: widget.request.agoraChannelId,
        appId: appId,
        requestId: widget.request.requestId,
        helperName: _helperName,
      );
    }

    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => BlindActiveCallScreen(request: widget.request),
      ),
    );
  }

  Future<void> _rejectAndCancel() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    await _service.cancelCurrentRequest();
    _tts.feedback('تم رفض مشاركة الكاميرا وإلغاء الطلب.',
        kind: HapticKind.warning);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: AppBar(
        title: const Text('موافقة الخصوصية'),
        automaticallyImplyLeading: false,
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppConstants.screenPadding),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Semantics(
                liveRegion: true,
                child: InfoCard(
                  borderColor: AppColors.success,
                  child: Text(
                    'استجاب $_helperName لطلبك.\n'
                    'هل توافق على فتح الكاميرا الخلفية وبدء المكالمة؟',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge,
                  ),
                ),
              ),
              const SizedBox(height: AppConstants.spacing),
              Expanded(
                flex: 3,
                child: BigActionButton(
                  expand: true,
                  icon: Icons.videocam,
                  label: 'موافقة وبدء مشاركة الكاميرا',
                  hint: 'يفتح الكاميرا الخلفية ويبدأ المكالمة الصوتية مع $_helperName',
                  background: AppColors.success,
                  foreground: AppColors.onAccent,
                  haptic: HapticKind.success,
                  speakOnPress: '',
                  onPressed: _submitting ? null : _approveAndStart,
                ),
              ),
              const SizedBox(height: AppConstants.spacing),
              Expanded(
                flex: 2,
                child: BigActionButton(
                  expand: true,
                  icon: Icons.close,
                  label: 'رفض وإلغاء الطلب',
                  hint: 'يرفض مشاركة الكاميرا ويلغي طلب المساعدة',
                  background: AppColors.danger,
                  foreground: AppColors.onAccent,
                  haptic: HapticKind.warning,
                  speakOnPress: '',
                  onPressed: _submitting ? null : _rejectAndCancel,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
