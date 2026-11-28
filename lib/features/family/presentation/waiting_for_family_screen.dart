import 'dart:async';

import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../core/constants/app_constants.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../cloud_ai/presentation/cloud_ask_screen.dart';
import '../data/family_remote_repository.dart';
import 'blind_camera_consent_screen.dart';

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
  late String _currentRequestId;

  @override
  void initState() {
    super.initState();
    _currentRequestId = widget.requestId;
    _startWatchingRequest(_currentRequestId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final targetText = widget.targetMember != null
          ? 'إلى ${widget.targetMember!.name}'
          : 'إلى أفراد العائلة';
      _tts.speak('تم إرسال طلب المساعدة $targetText. يرجى الانتظار.');
    });
  }

  void _startWatchingRequest(String requestId) {
    _sub?.cancel();
    _waitingCueTimer?.cancel();
    _localTimeoutTimer?.cancel();

    setState(() {
      _timedOut = false;
      _navigatedToConsent = false;
    });

    // نغمة/اهتزاز انتظار هادئ كل 5 ثوانٍ لطمأنة الكفيف.
    _waitingCueTimer = Timer.periodic(const Duration(seconds: 5), (_) {
      if (!mounted || _timedOut || _navigatedToConsent) return;
      _tts.haptic(HapticKind.tap);
    });

    // مؤقت أمان لانتهاء المهلة بعد 45 ثانية.
    _localTimeoutTimer = Timer(const Duration(seconds: 45), () {
      if (!mounted || _timedOut || _navigatedToConsent) return;
      _handleTimeout();
    });

    _sub = FamilyRemoteRepository.instance
        .streamHelpRequest(requestId)
        .listen((model) {
      if (!mounted || model == null) return;

      if (model.status == HelpRequestStatus.accepted && !_navigatedToConsent) {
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
      } else if (model.status == HelpRequestStatus.cancelled) {
        _waitingCueTimer?.cancel();
        _localTimeoutTimer?.cancel();
        if (mounted) Navigator.of(context).pop();
      }
    });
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
    setState(() => _retrying = true);
    final result = await _service.sendQuickHelp(to: widget.targetMember);
    if (!mounted) return;
    setState(() => _retrying = false);

    final nextReq = _service.activeRequest;
    if (result.outcome == QuickHelpOutcome.sent && nextReq != null) {
      _currentRequestId = nextReq.requestId;
      _startWatchingRequest(_currentRequestId);
      _tts.feedback('جاري إعادة إرسال طلب المساعدة.', kind: HapticKind.tap);
    } else {
      _tts.feedback(result.message, kind: HapticKind.warning);
    }
  }

  Future<void> _askAiInstead() async {
    await _service.cancelCurrentRequest();
    if (!mounted) return;
    await Navigator.of(context).pushReplacement(
      MaterialPageRoute<void>(
        builder: (_) => const CloudAskScreen(),
      ),
    );
  }

  Future<void> _cancelAndExit() async {
    await _service.cancelCurrentRequest();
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('انتظار رد العائلة'),
        leading: Semantics(
          button: true,
          label: 'إلغاء والعودة',
          hint: 'يلغي الطلب ويعود للشاشة السابقة',
          excludeSemantics: true,
          child: IconButton(
            icon: const Icon(Icons.arrow_forward),
            iconSize: 32,
            onPressed: _cancelAndExit,
          ),
        ),
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppConstants.screenPadding),
          child: _timedOut
              ? _buildTimeoutBody(theme)
              : _buildWaitingBody(theme),
        ),
      ),
    );
  }

  Widget _buildWaitingBody(ThemeData theme) {
    final targetLabel = widget.targetMember != null
        ? 'بانتظار استجابة ${widget.targetMember!.name}…'
        : 'بانتظار استجابة أحد أفراد العائلة…';
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Spacer(),
        Semantics(
          liveRegion: true,
          label: targetLabel,
          child: InfoCard(
            borderColor: AppColors.yellow,
            child: Column(
              children: [
                const SizedBox(
                  width: 64,
                  height: 64,
                  child: CircularProgressIndicator(
                    strokeWidth: 6,
                    color: AppColors.yellow,
                  ),
                ),
                const SizedBox(height: AppConstants.spacing),
                Text(
                  targetLabel,
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
                const SizedBox(height: 8),
                Text(
                  'سيتم تنبيهك صوتياً فور قبول الطلب.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        BigActionButton(
          icon: Icons.cancel,
          label: 'إلغاء',
          hint: 'يلغي طلب المساعدة الحالي',
          background: AppColors.danger,
          foreground: AppColors.onAccent,
          speakOnPress: '',
          onPressed: _cancelAndExit,
        ),
      ],
    );
  }

  Widget _buildTimeoutBody(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Semantics(
          liveRegion: true,
          child: InfoCard(
            borderColor: AppColors.danger,
            child: Column(
              children: [
                const Icon(
                  Icons.access_time_filled,
                  color: AppColors.danger,
                  size: 56,
                ),
                const SizedBox(height: 12),
                Text(
                  'لم يستجب أحد من أفراد العائلة حالياً.',
                  textAlign: TextAlign.center,
                  style: theme.textTheme.titleLarge,
                ),
              ],
            ),
          ),
        ),
        const Spacer(),
        BigActionButton(
          icon: Icons.refresh,
          label: 'إعادة المحاولة',
          hint: 'يعيد إرسال طلب المساعدة إلى العائلة',
          background: AppColors.yellow,
          foreground: AppColors.onAccent,
          speakOnPress: '',
          onPressed: _retrying ? null : _retry,
        ),
        const SizedBox(height: AppConstants.spacing),
        BigActionButton(
          icon: Icons.auto_awesome,
          label: 'اسأل الذكاء الاصطناعي بدلاً من ذلك',
          hint: 'يفتح المساعد الذكي لوصف المشهد أو قراءة النصوص',
          background: AppColors.sky,
          foreground: AppColors.onAccent,
          onPressed: _askAiInstead,
        ),
        const SizedBox(height: AppConstants.spacing),
        BigActionButton(
          icon: Icons.close,
          label: 'إلغاء',
          hint: 'يعود إلى شاشة دائرة العائلة',
          background: AppColors.surfaceHigh,
          foreground: AppColors.danger,
          borderColor: AppColors.danger,
          speakOnPress: '',
          onPressed: _cancelAndExit,
        ),
      ],
    );
  }
}
