import 'dart:async';

import 'package:flutter/material.dart';

import '../../../config/api_keys.dart';
import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../data/family_remote_repository.dart';
import '../data/services/live_help_call_service.dart';
import 'blind_active_call_screen.dart';
import 'widgets/family_ui_components.dart';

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
  String? _errorMessage;

  String get _helperName =>
      (widget.request.acceptedByName?.trim().isNotEmpty ?? false)
          ? widget.request.acceptedByName!.trim()
          : 'أحد أفراد العائلة';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _tts.haptic(HapticKind.success);
      _tts.speak(
        'استجاب $_helperName لطلبك. '
        'اضغط على زر الموافقة لفتح الكاميرا الخلفية وبدء المكالمة.',
      );
    });

    _sub = FamilyRemoteRepository.instance
        .streamHelpRequest(widget.request.requestId)
        .listen(
      (model) {
        if (!mounted || model == null) return;
        if (model.status == HelpRequestStatus.cancelled ||
            model.status == HelpRequestStatus.ended) {
          Navigator.of(context).pop();
        }
      },
      onError: (Object _) {
        if (!mounted) return;
        setState(() {
          _errorMessage = 'تعذر متابعة حالة الطلب حالياً.';
        });
      },
    );
  }

  Future<void> _approveAndStart() async {
    if (_submitting) return;
    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final appId = ApiKeys.agoraAppId;
      await _service.approveCameraSharing(widget.request.requestId);
      if (_service.callService.currentState == CallConnectionState.idle ||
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
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _errorMessage = 'تعذر بدء المكالمة. حاول مرة أخرى.';
      });
    }
  }

  Future<void> _rejectAndCancel() async {
    if (_submitting) return;
    setState(() => _submitting = true);
    await _service.cancelCurrentRequest();
    _tts.feedback(
      'تم رفض مشاركة الكاميرا وإلغاء الطلب.',
      kind: HapticKind.warning,
    );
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
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_rejectAndCancel());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('موافقة الخصوصية'),
          automaticallyImplyLeading: false,
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return SingleChildScrollView(
                padding: const EdgeInsets.all(FamilyDesign.pagePadding),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: constraints.maxHeight -
                        (FamilyDesign.pagePadding * 2),
                  ),
                  child: IntrinsicHeight(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Spacer(),
                        Semantics(
                          liveRegion: true,
                          child: FamilyCard(
                            borderColor:
                                AppColors.success.withValues(alpha: 0.45),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 24,
                            ),
                            child: Column(
                              children: [
                                const Icon(
                                  Icons.videocam_outlined,
                                  color: AppColors.success,
                                  size: 48,
                                ),
                                const SizedBox(height: 14),
                                Text(
                                  'استجاب $_helperName لطلبك',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.titleLarge,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'هل توافق على فتح الكاميرا الخلفية وبدء المكالمة الصوتية؟',
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodyMedium,
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_errorMessage != null) ...[
                          const SizedBox(height: FamilyDesign.itemGap),
                          FamilyErrorCard(message: _errorMessage!),
                        ],
                        const Spacer(),
                        const SizedBox(height: FamilyDesign.sectionGap),
                        FamilyActionButton(
                          icon: Icons.videocam_rounded,
                          label: 'موافقة وبدء مشاركة الكاميرا',
                          hint:
                              'يفتح الكاميرا الخلفية ويبدأ المكالمة الصوتية مع $_helperName',
                          tone: FamilyButtonTone.success,
                          minHeight: 72,
                          isLoading: _submitting,
                          haptic: HapticKind.success,
                          speakOnPress: '',
                          onPressed: _submitting ? null : _approveAndStart,
                        ),
                        const SizedBox(height: FamilyDesign.itemGap),
                        FamilyActionButton(
                          icon: Icons.close_rounded,
                          label: 'رفض وإلغاء الطلب',
                          hint: 'يرفض مشاركة الكاميرا ويلغي طلب المساعدة',
                          tone: FamilyButtonTone.danger,
                          minHeight: 60,
                          haptic: HapticKind.warning,
                          speakOnPress: '',
                          onPressed: _submitting ? null : _rejectAndCancel,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
