import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../cloud_ai/presentation/cloud_ask_screen.dart';
import '../data/family_remote_repository.dart';
import 'blind_camera_consent_screen.dart';
import 'widgets/family_ui_components.dart';

/// شاشة انتظار رد أحد أفراد العائلة (بمهلة 45 ثانية).
class WaitingForFamilyScreen extends StatefulWidget {
  const WaitingForFamilyScreen({
    super.key,
    required this.requestId,
    this.targetMember,
  });

  final String requestId;
  final FamilyMember? targetMember;

  @override
  State<WaitingForFamilyScreen> createState() => _WaitingForFamilyScreenState();
}

class _WaitingForFamilyScreenState extends State<WaitingForFamilyScreen> {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  StreamSubscription<HelpRequestModel?>? _sub;
  Timer? _waitingCueTimer;
  Timer? _localTimeoutTimer;

  bool _timedOut = false;
  bool _navigatedToConsent = false;
  bool _retrying = false;
  bool _cancelling = false;
  bool _switchingToAi = false;
  String? _streamError;
  late String _currentRequestId;

  @override
  void initState() {
    super.initState();
    _currentRequestId = widget.requestId;
    _startWatchingRequest(_currentRequestId, updateUi: false);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final targetText = widget.targetMember != null
          ? 'إلى ${widget.targetMember!.name}'
          : 'إلى أفراد العائلة';
      _tts.speak(
        'تم إرسال طلب المساعدة $targetText. يرجى الانتظار، '
        'أو اضغط على زر اسأل المساعد الذكي الآن للانتقال فوراً إلى المساعد الذكي.',
      );
    });
  }

  void _startWatchingRequest(String requestId, {bool updateUi = true}) {
    _sub?.cancel();
    _waitingCueTimer?.cancel();
    _localTimeoutTimer?.cancel();

    if (updateUi) {
      setState(() {
        _timedOut = false;
        _navigatedToConsent = false;
        _streamError = null;
      });
    } else {
      _timedOut = false;
      _navigatedToConsent = false;
      _streamError = null;
    }

    // نغمة/اهتزاز انتظار هادئ كل 5 ثوانٍ لطمأنة الكفيف.
    _waitingCueTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _timedOut || _navigatedToConsent) return;
      _tts.haptic(HapticKind.tap);
    });

    // مؤقت أمان احتياطي بعد 47 ثانية (بينما مؤقت FamilyHelpService الأساسي 45 ثانية).
    _localTimeoutTimer = Timer(const Duration(seconds: 47), () {
      if (!mounted || _timedOut || _navigatedToConsent) return;
      _handleTimeout();
    });

    _sub = FamilyRemoteRepository.instance
        .streamHelpRequest(requestId)
        .listen(
      (model) {
        if (!mounted || model == null) return;

        if (model.status == HelpRequestStatus.accepted &&
            !_navigatedToConsent) {
          _navigatedToConsent = true;
          _waitingCueTimer?.cancel();
          _localTimeoutTimer?.cancel();
          Navigator.of(context).pushReplacement(
            MaterialPageRoute<void>(
              builder: (_) => BlindCameraConsentScreen(request: model),
            ),
          );
        } else if (model.status == HelpRequestStatus.timeout && !_timedOut) {
          _handleTimeout();
        } else if ((model.status == HelpRequestStatus.cancelled ||
                model.status == HelpRequestStatus.ended ||
                model.status == HelpRequestStatus.declined) &&
            !_cancelling) {
          _cancelling = true;
          _waitingCueTimer?.cancel();
          _localTimeoutTimer?.cancel();
          _tts.feedback(
            model.status == HelpRequestStatus.declined
                ? 'اعتذر فرد العائلة عن تلبية الطلب حالياً.'
                : 'تم إغلاق طلب المساعدة.',
            kind: model.status == HelpRequestStatus.declined
                ? HapticKind.warning
                : HapticKind.tap,
          );
          if (mounted && Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          }
        }
      },
      onError: (Object _) {
        if (!mounted) return;
        _waitingCueTimer?.cancel();
        _localTimeoutTimer?.cancel();
        const errorMsg =
            'تعذر متابعة حالة الطلب حالياً. تحقق من الاتصال بالإنترنت وحاول مرة أخرى.';
        setState(() {
          _streamError = errorMsg;
        });
        _tts.feedback(errorMsg, kind: HapticKind.warning);
      },
    );
  }

  void _handleTimeout() {
    _waitingCueTimer?.cancel();
    _localTimeoutTimer?.cancel();
    setState(() {
      _timedOut = true;
    });
    _tts.haptic(HapticKind.warning);
    _tts.speak('لم يستجب أحد من أفراد العائلة حالياً.');
  }

  Future<void> _retry() async {
    if (_retrying) return;
    setState(() {
      _retrying = true;
      _streamError = null;
    });
    final result = await _service.sendQuickHelp(to: widget.targetMember);
    if (!mounted) return;
    setState(() => _retrying = false);

    final nextReq = _service.activeRequest;
    if (result.outcome == QuickHelpOutcome.sent && nextReq != null) {
      _currentRequestId = nextReq.requestId;
      _startWatchingRequest(_currentRequestId);
      _tts.feedback('جاري إعادة إرسال طلب المساعدة.', kind: HapticKind.tap);
    } else {
      setState(() => _streamError = result.message);
      _tts.feedback(result.message, kind: HapticKind.warning);
    }
  }

  Future<void> _askAiInstead() async {
    if (_switchingToAi || _cancelling) return;
    setState(() {
      _switchingToAi = true;
      _cancelling = true;
    });
    _sub?.cancel();
    _waitingCueTimer?.cancel();
    _localTimeoutTimer?.cancel();
    await _service.cancelCurrentRequest(requestId: _currentRequestId);
    if (!mounted) return;
    _tts.haptic(HapticKind.tap);
    unawaited(
      _tts.speak('تم إلغاء طلب العائلة والانتقال إلى المساعد الذكي.'),
    );
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const CloudAskScreen(),
      ),
    );
  }

  Future<void> _cancelAndExit() async {
    if (_cancelling) return;
    _cancelling = true;
    _sub?.cancel();
    _waitingCueTimer?.cancel();
    _localTimeoutTimer?.cancel();
    await _service.cancelCurrentRequest(requestId: _currentRequestId);
    _tts.feedback('تم إلغاء طلب المساعدة.', kind: HapticKind.tap);
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _sub?.cancel();
    _waitingCueTimer?.cancel();
    _localTimeoutTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          unawaited(_cancelAndExit());
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: const Text('انتظار رد العائلة'),
          leading: FamilyBackButton(
            label: 'إلغاء والعودة',
            hint: 'يلغي الطلب ويعود للشاشة السابقة',
            onPressed: _cancelAndExit,
          ),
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
                    child: _streamError != null
                        ? _buildErrorBody()
                        : _timedOut
                            ? _buildTimeoutBody(theme)
                            : _buildWaitingBody(theme),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _buildErrorBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Spacer(),
        FamilyErrorCard(
          message: _streamError!,
          onRetry: _retrying ? null : _retry,
        ),
        const Spacer(),
        const SizedBox(height: FamilyDesign.itemGap),
        FamilyActionButton(
          icon: Icons.auto_awesome_rounded,
          label: 'اسأل المساعد الذكي الآن',
          hint: 'يلغي طلب العائلة المعلق وينقلك فوراً إلى المساعد الذكي',
          tone: FamilyButtonTone.primary,
          isLoading: _switchingToAi,
          speakOnPress: '',
          onPressed: _switchingToAi ? null : _askAiInstead,
        ),
        const SizedBox(height: FamilyDesign.itemGap),
        FamilyActionButton(
          icon: Icons.close_rounded,
          label: 'إلغاء والعودة',
          hint: 'يعود إلى شاشة دائرة العائلة',
          tone: FamilyButtonTone.danger,
          speakOnPress: '',
          onPressed: _switchingToAi ? null : _cancelAndExit,
        ),
      ],
    );
  }

  Widget _buildWaitingBody(ThemeData theme) {
    final scheme = theme.colorScheme;
    final targetLabel = widget.targetMember != null
        ? 'بانتظار استجابة ${widget.targetMember!.name}…'
        : 'بانتظار استجابة أحد أفراد العائلة…';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Spacer(),
        Semantics(
          liveRegion: true,
          label:
              '$targetLabel يمكنك الضغط على زر اسأل المساعد الذكي الآن في أي لحظة.',
          excludeSemantics: true,
          child: FamilyCard(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 28),
            child: Column(
              children: [
                SizedBox(
                  width: 56,
                  height: 56,
                  child: CircularProgressIndicator(
                    strokeWidth: 5,
                    color: scheme.primary,
                  ),
                ),
                const SizedBox(height: 20),
                Text(
                  targetLabel,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  'سيتم تنبيهك صوتياً فور قبول الطلب، أو يمكنك سؤال المساعد الذكي فوراً.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        const SizedBox(height: FamilyDesign.sectionGap),
        FamilyActionButton(
          icon: Icons.auto_awesome_rounded,
          label: 'اسأل المساعد الذكي الآن',
          subtitle: 'يلغي الاتصال المعلق ويبدأ وصف المشهد فوراً',
          hint: 'يلغي طلب العائلة المعلق وينقلك فوراً إلى المساعد الذكي',
          tone: FamilyButtonTone.primary,
          isLoading: _switchingToAi,
          speakOnPress: '',
          onPressed: _switchingToAi ? null : _askAiInstead,
        ),
        const SizedBox(height: FamilyDesign.itemGap),
        FamilyActionButton(
          icon: Icons.close_rounded,
          label: 'إلغاء الطلب',
          hint: 'يلغي طلب المساعدة الحالي',
          tone: FamilyButtonTone.danger,
          speakOnPress: '',
          onPressed: _switchingToAi ? null : _cancelAndExit,
        ),
      ],
    );
  }

  Widget _buildTimeoutBody(ThemeData theme) {
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Spacer(),
        Semantics(
          liveRegion: true,
          child: MergeSemantics(
            child: FamilyCard(
              borderColor: scheme.error.withValues(alpha: 0.5),
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
              child: Column(
                children: [
                  ExcludeSemantics(
                    child: Icon(
                      Icons.access_time_rounded,
                      color: scheme.error,
                      size: 48,
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'لم يستجب أحد من أفراد العائلة حالياً',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.titleLarge,
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'يمكنك إعادة إرسال الطلب أو استخدام المساعد الذكي فوراً.',
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ),
            ),
          ),
        ),
        const Spacer(),
        const SizedBox(height: FamilyDesign.sectionGap),
        FamilyActionButton(
          icon: Icons.auto_awesome_rounded,
          label: 'اسأل المساعد الذكي الآن',
          hint: 'يفتح المساعد الذكي لوصف المشهد أو قراءة النصوص فوراً',
          tone: FamilyButtonTone.primary,
          isLoading: _switchingToAi,
          speakOnPress: '',
          onPressed: _switchingToAi ? null : _askAiInstead,
        ),
        const SizedBox(height: FamilyDesign.itemGap),
        FamilyActionButton(
          icon: Icons.refresh_rounded,
          label: 'إعادة المحاولة',
          hint: 'يعيد إرسال طلب المساعدة إلى العائلة',
          tone: FamilyButtonTone.secondary,
          isLoading: _retrying,
          speakOnPress: '',
          onPressed: (_retrying || _switchingToAi) ? null : _retry,
        ),
        const SizedBox(height: FamilyDesign.itemGap),
        FamilyActionButton(
          icon: Icons.close_rounded,
          label: 'إلغاء',
          hint: 'يعود إلى شاشة دائرة العائلة',
          tone: FamilyButtonTone.danger,
          speakOnPress: '',
          onPressed: _switchingToAi ? null : _cancelAndExit,
        ),
      ],
    );
  }
}
