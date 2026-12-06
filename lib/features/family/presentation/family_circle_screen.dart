 import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/services/family_help_service.dart';
import '../../../core/services/offline_voice_command_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/widgets/accessible_widgets.dart';
import '../../../core/widgets/voice_command_scope.dart';
import '../../../services/voice_command_router.dart';
import '../../../theme/app_theme.dart';
import '../data/family_remote_repository.dart';
import 'family_helper_dashboard_screen.dart';
import 'help_call_history_screen.dart';
import 'waiting_for_family_screen.dart';
import 'widgets/family_ui_components.dart';

/// شاشة العون العائلي الرئيسية للكفيف.
class FamilyCircleScreen extends StatefulWidget {
  const FamilyCircleScreen({
    super.key,
    this.announceOnOpen,
    this.autoSendHelp = false,
  });

  /// عند فتح الشاشة بالأمر الصوتي: جملة تُنطق ثم يبدأ الاستماع مباشرة.
  final String? announceOnOpen;

  /// عند الفتح بأمر طوارئ/اتصال صوتي ("مساعدة" / "اتصل" / "مكالمة"): يُرسل طلب المساعدة مباشرةً.
  final bool autoSendHelp;

  @override
  State<FamilyCircleScreen> createState() => _FamilyCircleScreenState();
}

class _FamilyCircleScreenState extends State<FamilyCircleScreen>
    with WidgetsBindingObserver {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;

  bool _sending = false;
  Timer? _snackBarDismissTimer;
  LocationAcquisitionStatus? _locationIssueStatus;
  String? _locationIssueMessage;

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _snackBarDismissTimer?.cancel();
    _snackBarDismissTimer = null;
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // ضمان حفظ رمز الدعوة في Firestore وتشغيل البث اللحظي لأعضاء الدائرة فور فتح الشاشة
    // دون المساس برابط فرد العائلة إذا كان هذا الجهاز منضماً فعلياً لدائرة عائلية.
    if (!_service.isLinkedFamilyHelper) {
      unawaited(_service.ensureCloudInviteCode());
    }
    // إيقاظ خفيف غير حاجب لخادم Render المجاني قبل إرسال أي نداء طوارئ.
    unawaited(FamilyRemoteRepository.instance.warmUpPushServer());
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      if (widget.autoSendHelp) {
        await _requestGeneralHelp();
        return;
      }
      final announce = widget.announceOnOpen;
      if (announce != null) {
        // فُتحت بالأمر الصوتي: ننطق الإرشاد كاملاً ثم نفتح الميكروفون بلا إعادة "تفضل".
        await _tts.speakAndWait(announce);
        if (!mounted) return;
        OfflineVoiceCommandService.instance.activate(skipPrompt: true);
        return;
      }
      final n = _service.members.length;
      _tts.speak(
        n == 0
            ? 'دائرة العون العائلي. اضغط على طلب مساعدة عامة من العائلة، أو أضف فرداً من العائلة.'
            : 'دائرة العون العائلي. لديك $n من أفراد العائلة. '
                'اضغط على طلب مساعدة عامة من العائلة، أو اختر فرداً لطلب مساعدة مباشر.',
      );
    });
  }

  /// يعرض رسالة حالة أو تأكيد أو خطأ عائمة تختفي تلقائياً بعد 4 ثوانٍ مع إمكانية الإغلاق اليدوي.
  void _showFeedbackSnackBar(
    String message, {
    bool isError = false,
    bool isSuccess = false,
  }) {
    final trimmed = message.trim();
    if (trimmed.isEmpty || !mounted) return;

    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final accentColor = isError
        ? (theme.brightness == Brightness.light
            ? BasiraBrandColors.lightDangerText
            : scheme.error)
        : isSuccess
            ? extras.success
            : scheme.primary;
    final icon = isError
        ? Icons.error_outline_rounded
        : isSuccess
            ? Icons.check_circle_outline_rounded
            : Icons.info_outline_rounded;

    final messenger = ScaffoldMessenger.maybeOf(context);
    if (messenger == null) return;
    _snackBarDismissTimer?.cancel();
    messenger.hideCurrentSnackBar();
    final controller = messenger.showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 4),
        dismissDirection: DismissDirection.horizontal,
        showCloseIcon: true,
        closeIconColor: scheme.onSurface,
        backgroundColor: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: accentColor,
            width: extras.interactiveBorderWidth,
          ),
        ),
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        content: Row(
          children: [
            ExcludeSemantics(
              child: Icon(icon, color: accentColor, size: 22),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                trimmed,
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: scheme.onSurface,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      ),
    );
    // يضمن الإخفاء التلقائي بعد 4 ثوانٍ حتى عند تفعيل قارئ الشاشة TalkBack
    // مع بقاء زر الإغلاق اليدوي والسحب متاحَين في أي لحظة.
    _snackBarDismissTimer = Timer(const Duration(seconds: 4), () {
      if (mounted) {
        controller.close();
      }
    });
  }

  Future<void> _requestGeneralHelp() => _sendHelpRequest();

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && _locationIssueStatus != null) {
      unawaited(_refreshLocationIssueOnResume());
    }
  }

  Future<void> _refreshLocationIssueOnResume() async {
    final ready = await _service.isLocationReadyNow();
    if (!mounted || !ready) return;
    setState(() {
      _locationIssueStatus = null;
      _locationIssueMessage = null;
    });
  }

  Future<void> _resolveLocationIssue() async {
    final status = _locationIssueStatus;
    if (status == null) return;
    final grantedNow = await _service.resolveLocationPermissionIssue(status);
    if (!mounted) return;
    if (grantedNow) {
      setState(() {
        _locationIssueStatus = null;
        _locationIssueMessage = null;
      });
      const msg = 'تم تفعيل إذن الموقع. يمكنك الآن الضغط على إرسال موقعي الحالي.';
      _showFeedbackSnackBar(msg, isSuccess: true);
      await _tts.feedback(msg, kind: HapticKind.success);
    }
  }

  /// أمر "أرسل موقعي": جلب الموقع الجغرافي الحقيقي وانتظار حفظه في Firestore قبل إعلان النجاح.
  Future<void> _sendMyLocation() async {
    if (_sending) return;
    setState(() => _sending = true);
    _showFeedbackSnackBar('جارٍ تحديد موقعك الجغرافي وحفظه لعائلتك…');
    unawaited(_tts.speak('جارٍ تحديد موقعك الحالي لإرساله إلى العائلة.'));

    final result = await _service.sendMyLocation();
    if (!mounted) return;

    final isSuccess = result.outcome == QuickHelpOutcome.sent;
    final locStatus = result.locationStatus;
    final isLocationGuardIssue = !isSuccess &&
        (locStatus == LocationAcquisitionStatus.serviceDisabled ||
            locStatus == LocationAcquisitionStatus.permissionDenied ||
            locStatus == LocationAcquisitionStatus.permissionPermanentlyDenied);

    setState(() {
      _sending = false;
      if (isSuccess) {
        _locationIssueStatus = null;
        _locationIssueMessage = null;
      } else if (isLocationGuardIssue) {
        _locationIssueStatus = locStatus;
        _locationIssueMessage = result.message;
      }
    });
    _showFeedbackSnackBar(
      result.message,
      isSuccess: isSuccess,
      isError: !isSuccess,
    );

    await _tts.feedback(
      result.message,
      kind: isSuccess ? HapticKind.success : HapticKind.warning,
    );
  }

  /// أمر صوتي "اتصال": الاتصال بأول فرد في دائرة العائلة.
  Future<void> _callFirstMember() async {
    final members = _service.members;
    if (members.isEmpty) {
      const msg = 'لا يوجد أفراد في دائرة العائلة. أضف فرداً أولاً.';
      _showFeedbackSnackBar(msg, isError: true);
      _tts.feedback(msg, kind: HapticKind.warning);
      return;
    }
    final member = members.first;
    _tts.haptic(HapticKind.tap);
    await _tts.speakAndWait('جارٍ الاتصال بـ ${member.name}',
        timeout: const Duration(seconds: 6));
    final ok = await _service.callMember(member);
    if (!ok && mounted) {
      const msg = 'تعذر إجراء الاتصال.';
      _showFeedbackSnackBar(msg, isError: true);
      _tts.feedback(msg, kind: HapticKind.warning);
    }
  }

  Future<void> _sendSmsToMember(FamilyMember member) async {
    final phone = member.phone.trim();
    if (phone.isEmpty) {
      const msg = 'لا يوجد رقم هاتف محفوظ لإرسال رسالة نصية.';
      _showFeedbackSnackBar(msg, isError: true);
      _tts.feedback(msg, kind: HapticKind.warning);
      return;
    }

    _tts.haptic(HapticKind.tap);
    unawaited(_tts.speak('جارٍ تجهيز رسالة استغاثة مع موقعك إلى ${member.name}'));

    String mapsLink = '';
    try {
      final enabled = await Geolocator.isLocationServiceEnabled();
      final perm = await Geolocator.checkPermission();
      if (enabled &&
          (perm == LocationPermission.always ||
              perm == LocationPermission.whileInUse)) {
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.medium,
            timeLimit: Duration(seconds: 4),
          ),
        );
        mapsLink =
            '\nموقعي الحالي: https://www.google.com/maps/search/?api=1&query=${pos.latitude},${pos.longitude}';
      }
    } catch (_) {
      // إذا تعذّر الموقع نُرسل رسالة الاستغاثة مباشرةً دون تعطيل
    }

    final uri = Uri(
      scheme: 'sms',
      path: phone,
      queryParameters: <String, String>{
        'body': 'أحتاج إلى مساعدتك الآن عبر تطبيق بصيرة.$mapsLink',
      },
    );

    var ok = false;
    try {
      ok = await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      ok = false;
    }

    if (!ok && mounted) {
      const msg = 'تعذّر فتح تطبيق الرسائل النصية.';
      _showFeedbackSnackBar(msg, isError: true);
      _tts.feedback(msg, kind: HapticKind.warning);
    }
  }

  Future<void> _requestDirectHelp(FamilyMember member) =>
      _sendHelpRequest(target: member);

  Future<void> _sendHelpRequest({FamilyMember? target}) async {
    if (_sending) return;
    setState(() => _sending = true);
    _showFeedbackSnackBar(
      target == null
          ? 'جارٍ إرسال طلب مساعدة عامة إلى العائلة…'
          : 'جارٍ إرسال طلب مساعدة مباشر إلى ${target.name}…',
    );

    final result = await _service.sendQuickHelp(to: target);
    if (!mounted) return;

    setState(() => _sending = false);

    final activeReq = _service.activeRequest;
    if (result.outcome == QuickHelpOutcome.sent && activeReq != null) {
      ScaffoldMessenger.maybeOf(context)?.hideCurrentSnackBar();
      _tts.haptic(HapticKind.success);
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => WaitingForFamilyScreen(
            requestId: activeReq.requestId,
            targetMember: target,
          ),
        ),
      );
      return;
    }

    final isSent = result.outcome == QuickHelpOutcome.sent;
    _showFeedbackSnackBar(
      result.message,
      isSuccess: isSent,
      isError: !isSent,
    );
    _tts.haptic(isSent ? HapticKind.success : HapticKind.warning);
    _tts.speak(result.message);
  }

  Future<void> _copyInviteCode() async {
    final code = await _service.ensureCloudInviteCode();
    if (code.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    _tts.feedback(
      'تم نسخ رمز الدعوة العائلي ${code.split("").join(" ")}',
      kind: HapticKind.success,
    );
    _showFeedbackSnackBar(
      'تم نسخ رمز الدعوة العائلي: $code',
      isSuccess: true,
    );
  }

  Future<void> _shareInviteCode() async {
    _tts.haptic(HapticKind.tap);
    unawaited(_tts.speak('جارٍ فتح نافذة مشاركة رمز الدعوة العائلي.'));
    await _service.shareInvite();
  }

  Future<void> _addMemberDialog() async {
    final result = await showDialog<({String name, String phone})>(
      context: context,
      useRootNavigator: true,
      builder: (_) => const _AddMemberDialog(),
    );

    if (!mounted || result == null) return;
    await _service.addMember(name: result.name, phone: result.phone);
    if (!mounted) return;
    final msg = 'تمت إضافة ${result.name} إلى دائرة العون بنجاح';
    _showFeedbackSnackBar(msg, isSuccess: true);
    _tts.feedback(msg, kind: HapticKind.success);
  }

  Future<void> _joinDialog() async {
    final code = await showDialog<String>(
      context: context,
      useRootNavigator: true,
      builder: (_) => const _JoinCodeDialog(title: 'الانضمام برمز عائلي'),
    );

    if (!mounted || code == null) return;

    final result = await _service.joinWithCodeDetailed(code);
    if (!mounted) return;

    final String msg;
    final bool ok = result.isSuccess;
    if (ok) {
      final name = (result.memberName?.trim().isNotEmpty ?? false)
          ? result.memberName!.trim()
          : 'فرد العائلة';
      msg = 'تمت إضافة $name إلى دائرة العون بنجاح';
    } else {
      msg = result.errorMessage ??
          _service.lastError ??
          'رمز الدعوة غير صحيح. تأكد من كتابته وحاول مرة أخرى.';
    }

    _showFeedbackSnackBar(msg, isSuccess: ok, isError: !ok);
    _tts.feedback(
      msg,
      kind: ok ? HapticKind.success : HapticKind.warning,
    );
  }

  Future<void> _confirmRemove(FamilyMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      useRootNavigator: true,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final scheme = theme.colorScheme;
        final extras = BasiraThemeExtras.of(ctx);
        return AlertDialog(
          backgroundColor: scheme.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
            side: BorderSide(color: FamilyDesign.subtleBorder(ctx)),
          ),
          title: Text('حذف ${m.name}؟'),
          content: Text(
            'سيتم إزالة ${m.name} من قائمة أفراد العائلة المحفوظين محلياً.',
            style: theme.textTheme.bodyMedium,
          ),
          actions: [
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: extras.subtleText,
                minimumSize: const Size(64, FamilyDesign.minTapTarget),
              ),
              onPressed: () =>
                  Navigator.of(ctx, rootNavigator: true).pop(false),
              child: const Text('إلغاء'),
            ),
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: scheme.error,
                minimumSize: const Size(64, FamilyDesign.minTapTarget),
              ),
              onPressed: () =>
                  Navigator.of(ctx, rootNavigator: true).pop(true),
              child: const Text('حذف'),
            ),
          ],
        );
      },
    );
    if (!mounted || ok != true) return;
    await _service.removeMember(m.id);
    if (!mounted) return;
    final msg = 'تم حذف ${m.name}.';
    _showFeedbackSnackBar(msg);
    _tts.feedback(msg, kind: HapticKind.warning);
  }

  void _openHelperDashboard() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const FamilyHelperDashboardScreen(),
      ),
    );
  }

  void _openCallHistory() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const HelpCallHistoryScreen(),
      ),
    );
  }

  static const List<VoiceGuideItem> _contextualGuideItems = <VoiceGuideItem>[
    VoiceGuideItem(
      phrase: 'مساعدة عامة / استغاثة',
      description: 'إرسال نداء استغاثة فوري لجميع أفراد العائلة',
      intent: VoiceCommandIntent.familyGeneralSos,
    ),
    VoiceGuideItem(
      phrase: 'أرسل موقعي',
      aliases: <String>['شارك موقعي'],
      description: 'إرسال رابط موقعك الجغرافي الحالي إلى العائلة',
      intent: VoiceCommandIntent.familySendLocation,
    ),
    VoiceGuideItem(
      phrase: 'اتصل بالعائلة',
      aliases: <String>['اتصال', 'مكالمة'],
      description: 'الاتصال السريع بأحد أفراد العائلة',
      intent: VoiceCommandIntent.familyCall,
    ),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return VoiceCommandScope(
      screenId: VoiceScreenId.familyCircle,
      screenTitle: 'دائرة العون العائلي',
      handlers: <VoiceCommandIntent, VoiceCommandCallback>{
        VoiceCommandIntent.familyGeneralSos: () => _requestGeneralHelp(),
        VoiceCommandIntent.familySendLocation: () => _sendMyLocation(),
        VoiceCommandIntent.familyCall: () {
          if (_service.members.isNotEmpty &&
              _service.members.first.phone.trim().isNotEmpty) {
            _callFirstMember();
          } else {
            _requestGeneralHelp();
          }
        },
      },
      guideItems: _contextualGuideItems,
      helpText:
          'أنت في دائرة العون العائلي. يمكنك أن تقول: مساعدة عامة أو استغاثة، '
          'أرسل موقعي، اتصل بالعائلة، أو أوامر التنقل مثل استكشاف المحيط، المساعد الذكي، الإعدادات، رجوع، وتوقف لإيقاف الصوت فوراً.',
      child: ListenableBuilder(
        listenable: _service,
        builder: (context, _) {
          final members = _service.members;
          final isLoading = _service.isLoading;

          return Scaffold(
            appBar: AppBar(
              title: const Text('دائرة العون العائلي'),
              leading: FamilyBackButton(
                label: 'رجوع إلى الشاشة الرئيسية',
                hint: 'العودة إلى القائمة الرئيسية',
                onPressed: () => Navigator.of(context).pop(),
              ),
              actions: [
                Semantics(
                  button: true,
                  label: 'سجل مكالمات العون',
                  hint: 'يفتح سجل مكالمات العون الكامل',
                  excludeSemantics: true,
                  child: IconButton(
                    constraints: const BoxConstraints(
                      minWidth: FamilyDesign.minTapTarget,
                      minHeight: FamilyDesign.minTapTarget,
                    ),
                    icon: Icon(
                      Icons.history_rounded,
                      color: scheme.onSurface,
                      size: 26,
                    ),
                    tooltip: 'سجل مكالمات العون',
                    onPressed: () {
                      _tts.haptic(HapticKind.tap);
                      _openCallHistory();
                    },
                  ),
                ),
              ],
            ),
            body: SafeArea(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(
                  FamilyDesign.pagePadding,
                  FamilyDesign.pagePadding,
                  FamilyDesign.pagePadding,
                  176,
                ),
                children: [
                  // الإجراء الأساسي: طلب مساعدة عامة
                  FamilyActionButton(
                    icon: Icons.sos_rounded,
                    label: 'طلب مساعدة عامة من العائلة',
                    subtitle: 'يرسل نداءً فورياً لجميع أفراد العائلة المتاحين',
                    hint: 'اضغط لإرسال طلب مساعدة عامة لجميع أفراد العائلة',
                    tone: FamilyButtonTone.primary,
                    isLoading: _sending,
                    speakOnPress: '',
                    haptic: HapticKind.danger,
                    onPressed: _sending ? null : _requestGeneralHelp,
                  ),
                  const SizedBox(height: FamilyDesign.itemGap),
                  // إجراء إرسال الموقع الحالي للعائلة (يعمل باللمس أو بأمر "أرسل موقعي")
                  FamilyActionButton(
                    icon: Icons.my_location_rounded,
                    label: 'إرسال موقعي الحالي',
                    subtitle: 'يشارك موقعك الجغرافي الحقيقي مع عائلتك فوراً',
                    hint: 'اضغط لإرسال موقعك الحالي إلى العائلة',
                    tone: FamilyButtonTone.secondary,
                    minHeight: FamilyDesign.secondaryButtonHeight,
                    speakOnPress: '',
                    onPressed: _sending ? null : _sendMyLocation,
                  ),
                  if (_locationIssueStatus != null) ...[
                    const SizedBox(height: FamilyDesign.itemGap),
                    PermissionWarningBanner(
                      icon: _locationIssueStatus ==
                              LocationAcquisitionStatus.serviceDisabled
                          ? Icons.location_off_rounded
                          : Icons.location_disabled_rounded,
                      title: _locationIssueStatus ==
                              LocationAcquisitionStatus.serviceDisabled
                          ? 'خدمة الموقع (GPS) غير مفعّلة'
                          : 'إذن الموقع غير مفعّل',
                      subtitle: _locationIssueMessage,
                      actionLabel: _locationIssueStatus ==
                              LocationAcquisitionStatus.serviceDisabled
                          ? 'تفعيل خدمة الموقع'
                          : 'تفعيل إذن الموقع',
                      actionHint: _locationIssueStatus ==
                              LocationAcquisitionStatus.serviceDisabled
                          ? 'يفتح إعدادات الموقع في الجهاز لتفعيل GPS'
                          : 'يطلب تفعيل إذن الموقع أو يفتح إعدادات التطبيق',
                      onAction: _resolveLocationIssue,
                    ),
                  ],

                  const SizedBox(height: FamilyDesign.sectionGap),

                  // قسم أفراد العائلة
                  FamilySectionHeader(
                    title: 'أفراد العائلة (${members.length})',
                    trailing: Semantics(
                      button: true,
                      label: 'إضافة فرد من العائلة',
                      excludeSemantics: true,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          foregroundColor: scheme.primary,
                          minimumSize:
                              const Size(48, FamilyDesign.minTapTarget),
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                        ),
                        onPressed: _addMemberDialog,
                        icon: const Icon(Icons.person_add_alt_1, size: 20),
                        label: const Text('إضافة'),
                      ),
                    ),
                  ),
                  const SizedBox(height: FamilyDesign.itemGap),

                  if (isLoading)
                    const FamilyLoadingCard(
                      message: 'جارٍ تحميل قائمة أفراد العائلة…',
                    )
                  else if (members.isEmpty)
                    FamilyEmptyCard(
                      icon: Icons.group_outlined,
                      title: 'لا يوجد أفراد في دائرة العائلة بعد',
                      subtitle:
                          'أضف أحد أفراد عائلتك للتواصل السريع، أو شارك رمز الدعوة للانضمام.',
                      action: FamilyActionButton(
                        icon: Icons.person_add_alt_1,
                        label: 'إضافة فرد من العائلة',
                        hint: 'يفتح نافذة لإضافة اسم ورقم هاتف فرد من العائلة',
                        tone: FamilyButtonTone.secondary,
                        minHeight: FamilyDesign.secondaryButtonHeight,
                        onPressed: _addMemberDialog,
                      ),
                    )
                  else
                    for (final m in members) ...[
                      _MemberCard(
                        key: ValueKey<String>(m.id),
                        member: m,
                        busy: _sending,
                        onDirectHelp: () => _requestDirectHelp(m),
                        onSms: () => _sendSmsToMember(m),
                        onCall: () async {
                          final ok = await _service.callMember(m);
                          if (!mounted) return;
                          if (!ok) {
                            const msg = 'تعذر إجراء الاتصال.';
                            _showFeedbackSnackBar(msg, isError: true);
                            _tts.feedback(msg, kind: HapticKind.warning);
                          }
                        },
                        onRemove: () => _confirmRemove(m),
                      ),
                      const SizedBox(height: FamilyDesign.itemGap),
                    ],

                  const SizedBox(height: FamilyDesign.sectionGap),

                  // قسم رمز الدعوة والانضمام
                  const FamilySectionHeader(title: 'رمز الدعوة العائلي'),
                  const SizedBox(height: FamilyDesign.itemGap),
                  FamilyCard(
                    borderColor: BasiraThemeExtras.of(context).isHighContrast
                        ? scheme.primary
                        : scheme.secondary.withValues(alpha: 0.6),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Semantics(
                          label:
                              'رمز الدعوة العائلي ${_service.inviteCode.split("").join(" ")}',
                          excludeSemantics: true,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 16,
                              vertical: 16,
                            ),
                            decoration: BoxDecoration(
                              color:
                                  BasiraThemeExtras.of(context).surfaceElevated,
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color:
                                    BasiraThemeExtras.of(context).isHighContrast
                                        ? scheme.primary
                                        : scheme.outline,
                                width: BasiraThemeExtras.of(context)
                                    .interactiveBorderWidth,
                              ),
                            ),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                _service.inviteCode.isEmpty
                                    ? '------'
                                    : _service.inviteCode,
                                textDirection: TextDirection.ltr,
                                style: TextStyle(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w900,
                                  letterSpacing: 7,
                                  color: scheme.primary,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Text(
                          'شارك هذا الرمز مع أحد أفراد عائلتك ليتمكن من الانضمام ومساعدتك عند الحاجة.',
                          style: theme.textTheme.bodyMedium?.copyWith(
                            fontSize: 15,
                          ),
                        ),
                        const SizedBox(height: FamilyDesign.itemGap),
                        Row(
                          children: [
                            Expanded(
                              child: FamilyActionButton(
                                icon: Icons.copy_rounded,
                                label: 'نسخ الرمز',
                                hint: 'ينسخ رمز الدعوة إلى الحافظة',
                                tone: FamilyButtonTone.primary,
                                minHeight: FamilyDesign.secondaryButtonHeight,
                                speakOnPress: '',
                                onPressed: _copyInviteCode,
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: FamilyActionButton(
                                icon: Icons.share_outlined,
                                label: 'مشاركة الرمز',
                                hint: 'يشارك رابط ورمز الدعوة مع أفراد العائلة',
                                tone: FamilyButtonTone.secondary,
                                minHeight: FamilyDesign.secondaryButtonHeight,
                                speakOnPress: '',
                                onPressed: _shareInviteCode,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 10),
                        FamilyActionButton(
                          icon: Icons.group_add_outlined,
                          label: 'الانضمام برمز عائلي',
                          hint: 'للانضمام إلى دائرة عائلة باستخدام رمز الدعوة',
                          tone: FamilyButtonTone.secondary,
                          minHeight: FamilyDesign.secondaryButtonHeight,
                          onPressed: _joinDialog,
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: FamilyDesign.sectionGap),

                  // قسم وضع فرد العائلة (المتطوع)
                  const FamilySectionHeader(title: 'وضع فرد العائلة'),
                  const SizedBox(height: FamilyDesign.itemGap),
                  FamilyActionButton(
                    icon: Icons.volunteer_activism_outlined,
                    label: 'فتح لوحة فرد العائلة',
                    subtitle: 'استقبال طلبات المساعدة وتقديم الدعم المرئي',
                    hint: 'يفتح لوحة تحكم فرد العائلة لاستقبال الطلبات',
                    tone: FamilyButtonTone.secondary,
                    onPressed: _openHelperDashboard,
                  ),

                  if (!_service.isBackendConfigured) ...[
                    const SizedBox(height: FamilyDesign.itemGap),
                    FamilyCard(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            Icons.cloud_off_outlined,
                            size: 20,
                            color: BasiraThemeExtras.of(context).subtleText,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'الوضع المحلي مفعّل حالياً: يتم إرسال طلبات المساعدة عبر الرسائل النصية والاتصال المباشر.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                fontSize: 15,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({
    super.key,
    required this.member,
    required this.busy,
    required this.onDirectHelp,
    required this.onSms,
    required this.onCall,
    required this.onRemove,
  });

  final FamilyMember member;
  final bool busy;
  final VoidCallback onDirectHelp;
  final VoidCallback onSms;
  final VoidCallback onCall;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final initial =
        member.name.trim().isNotEmpty ? member.name.trim().substring(0, 1) : 'ع';

    return FamilyCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              ExcludeSemantics(
                child: CircleAvatar(
                  radius: 22,
                  backgroundColor: extras.surfaceElevated,
                  foregroundColor: scheme.primary,
                  child: Text(
                    initial,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: MergeSemantics(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        member.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 6),
                      if (member.isCloud)
                        FamilyStatusBadge(
                          label: member.isAvailable
                              ? 'متصل بالدائرة • متاح'
                              : 'متصل بالدائرة • غير متاح',
                          color: member.isAvailable
                              ? extras.success
                              : extras.subtleText,
                        )
                      else ...[
                        FamilyStatusBadge(
                          label: 'اتصال هاتفي',
                          icon: Icons.phone_outlined,
                          color: theme.brightness == Brightness.light
                              ? scheme.secondary
                              : extras.subtleText,
                        ),
                        if (member.phone.trim().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            member.phone,
                            textDirection: TextDirection.ltr,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              fontSize: 15,
                            ),
                          ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
              Semantics(
                button: true,
                label: 'حذف ${member.name}',
                hint: 'يحذف ${member.name} من قائمة العائلة',
                excludeSemantics: true,
                child: IconButton(
                  constraints: const BoxConstraints(
                    minWidth: FamilyDesign.minTapTarget,
                    minHeight: FamilyDesign.minTapTarget,
                  ),
                  icon: Icon(
                    Icons.delete_outline,
                    color: scheme.error,
                    size: 24,
                  ),
                  tooltip: 'حذف ${member.name}',
                  onPressed: onRemove,
                ),
              ),
            ],
          ),
          if (member.isCloud) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: FamilyActionButton(
                    icon: Icons.sos_rounded,
                    label: 'طلب مساعدة',
                    hint: 'يرسل طلب مساعدة مباشر إلى ${member.name}',
                    tone: FamilyButtonTone.primary,
                    minHeight: FamilyDesign.secondaryButtonHeight,
                    speakOnPress: '',
                    onPressed: busy ? null : onDirectHelp,
                  ),
                ),
                if (member.phone.trim().isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    flex: 2,
                    child: FamilyActionButton(
                      icon: Icons.call_outlined,
                      label: 'اتصال',
                      hint: 'يتصل هاتفياً بـ ${member.name}',
                      tone: FamilyButtonTone.secondary,
                      minHeight: FamilyDesign.secondaryButtonHeight,
                      onPressed: onCall,
                    ),
                  ),
                ],
              ],
            ),
          ] else if (member.phone.trim().isNotEmpty) ...[
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: FamilyActionButton(
                    icon: Icons.sms_outlined,
                    label: 'رسالة نصية',
                    hint: 'يفتح رسالة نصية استغاثة إلى ${member.name}',
                    tone: FamilyButtonTone.primary,
                    minHeight: FamilyDesign.secondaryButtonHeight,
                    speakOnPress: '',
                    onPressed: onSms,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: FamilyActionButton(
                    icon: Icons.call_outlined,
                    label: 'اتصال',
                    hint: 'يتصل هاتفياً بـ ${member.name}',
                    tone: FamilyButtonTone.secondary,
                    minHeight: FamilyDesign.secondaryButtonHeight,
                    onPressed: onCall,
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// حوار إضافة فرد عائلة بـ State مستقل يضمن تحرير TextEditingController
/// في dispose() بعد اكتمال إغلاق مسار الحوار (لمنع _dependents.isEmpty).
class _AddMemberDialog extends StatefulWidget {
  const _AddMemberDialog();

  @override
  State<_AddMemberDialog> createState() => _AddMemberDialogState();
}

class _AddMemberDialogState extends State<_AddMemberDialog> {
  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _phoneCtrl = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _phoneCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    final name = _nameCtrl.text.trim();
    final phone = _phoneCtrl.text.trim();
    if (name.isEmpty || phone.isEmpty) {
      setState(() {
        _errorText = 'يرجى إدخال الاسم ورقم الهاتف.';
      });
      TtsHapticService.instance.feedback(
        'الاسم ورقم الهاتف مطلوبان.',
        kind: HapticKind.warning,
      );
      return;
    }
    Navigator.of(context, rootNavigator: true)
        .pop<({String name, String phone})>((name: name, phone: phone));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
        side: BorderSide(color: FamilyDesign.subtleBorder(context)),
      ),
      title: const Text('إضافة فرد من العائلة'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _nameCtrl,
              autofocus: true,
              textInputAction: TextInputAction.next,
              style: theme.textTheme.bodyLarge,
              decoration: const InputDecoration(labelText: 'الاسم'),
            ),
            const SizedBox(height: FamilyDesign.itemGap),
            TextField(
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              textDirection: TextDirection.ltr,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              style: theme.textTheme.bodyLarge,
              decoration: const InputDecoration(labelText: 'رقم الهاتف'),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _errorText!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.error,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: BasiraThemeExtras.of(context).subtleText,
            minimumSize: const Size(64, FamilyDesign.minTapTarget),
          ),
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          child: const Text('إلغاء'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(96, FamilyDesign.minTapTarget),
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
            ),
          ),
          onPressed: _submit,
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}

/// حوار إدخال رمز الدعوة بـ State مستقل يضمن تحرير TextEditingController
/// داخل dispose() بعد اكتمال إغلاق مسار الحوار.
class _JoinCodeDialog extends StatefulWidget {
  const _JoinCodeDialog({required this.title});

  final String title;

  @override
  State<_JoinCodeDialog> createState() => _JoinCodeDialogState();
}

class _JoinCodeDialogState extends State<_JoinCodeDialog> {
  final TextEditingController _ctrl = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  void _submit() {
    final code = FamilyHelpService.normalizeInviteCode(_ctrl.text);
    if (code.length < 4) {
      setState(() {
        _errorText = 'يرجى إدخال رمز دعوة صحيح (4 أحرف أو أرقام على الأقل).';
      });
      TtsHapticService.instance.feedback(
        'الرمز قصير جداً. أدخل رمزاً صحيحاً.',
        kind: HapticKind.warning,
      );
      return;
    }
    Navigator.of(context, rootNavigator: true).pop<String>(code);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return AlertDialog(
      backgroundColor: scheme.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(FamilyDesign.cardRadius),
        side: BorderSide(color: FamilyDesign.subtleBorder(context)),
      ),
      title: Text(widget.title),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: _ctrl,
              autofocus: true,
              obscureText: false,
              autocorrect: false,
              enableSuggestions: false,
              textDirection: TextDirection.ltr,
              textCapitalization: TextCapitalization.characters,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _submit(),
              style: theme.textTheme.titleLarge?.copyWith(
                color: scheme.onSurface,
                fontSize: 22,
                fontWeight: FontWeight.w800,
                letterSpacing: 3,
              ),
              decoration: const InputDecoration(
                labelText: 'رمز الدعوة',
                hintText: 'مثال: A7K9M2',
                prefixIcon: Icon(Icons.vpn_key_rounded),
              ),
            ),
            if (_errorText != null) ...[
              const SizedBox(height: 10),
              Semantics(
                liveRegion: true,
                child: Text(
                  _errorText!,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: scheme.error,
                    fontSize: 15,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: BasiraThemeExtras.of(context).subtleText,
            minimumSize: const Size(64, FamilyDesign.minTapTarget),
          ),
          onPressed: () => Navigator.of(context, rootNavigator: true).pop(),
          child: const Text('إلغاء'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            minimumSize: const Size(96, FamilyDesign.minTapTarget),
            backgroundColor: scheme.primary,
            foregroundColor: scheme.onPrimary,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(FamilyDesign.buttonRadius),
            ),
          ),
          onPressed: _submit,
          child: const Text('انضمام'),
        ),
      ],
    );
  }
}
