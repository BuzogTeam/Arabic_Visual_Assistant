import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../theme/app_theme.dart';
import '../data/family_remote_repository.dart';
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
  bool _popped = false;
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
        if ((model.status == HelpRequestStatus.cancelled ||
                model.status == HelpRequestStatus.ended ||
                model.status == HelpRequestStatus.timeout) &&
            !_popped) {
          _popped = true;
          _tts.feedback(
            'تم إلغاء طلب المساعدة أو انتهت الجلسة.',
            kind: HapticKind.warning,
          );
          if (Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        }
      },
      onError: (Object _) {
        if (!mounted) return;
        const msg = 'تعذر متابعة حالة الطلب حالياً.';
        setState(() {
          _errorMessage = msg;
        });
        _tts.feedback(msg, kind: HapticKind.warning);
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
      await _service.approveCameraSharing(
        widget.request.requestId,
        request: widget.request,
      );

      if (!mounted) return;
      await Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) => BlindActiveCallScreen(request: widget.request),
        ),
      );
    } catch (_) {
      if (!mounted) return;
      const msg = 'تعذر بدء المكالمة. حاول مرة أخرى.';
      setState(() {
        _submitting = false;
        _errorMessage = msg;
      });
      _tts.feedback(msg, kind: HapticKind.warning);
    }
  }

  Future<void> _rejectAndCancel() async {
    if (_submitting || _popped) return;
    _popped = true;
    setState(() => _submitting = true);
    await _service.cancelCurrentRequest();
    _tts.feedback(
      'تم رفض مشاركة الكاميرا وإلغاء الطلب.',
      kind: HapticKind.warning,
    );
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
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
                    minHeight: math.max(
                      0.0,
                      constraints.maxHeight - (FamilyDesign.pagePadding * 2),
                    ),
                  ),
                  child: IntrinsicHeight(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Spacer(),
                        Semantics(
                          liveRegion: true,
                          child: MergeSemantics(
                            child: FamilyCard(
                              borderColor: BasiraThemeExtras.of(context)
                                  .success
                                  .withValues(alpha: 0.6),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 24,
                              ),
                              child: Column(
                                children: [
                                  ExcludeSemantics(
                                    child: Icon(
                                      Icons.videocam_outlined,
                                      color:
                                          BasiraThemeExtras.of(context).success,
                                      size: 48,
                                    ),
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
                        ),
                        if (_errorMessage != null) ...[
                          const SizedBox(height: FamilyDesign.itemGap),
                          FamilyErrorCard(message: _errorMessage!),
                        ],
                        const Spacer(),
                        const SizedBox(height: FamilyDesign.sectionGap),
                        FamilyActionButton(
                          icon: Icons.videocam_rounded,
                          label: 'موافق، افتح الكاميرا',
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
