import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';
import 'family_helper_dashboard_screen.dart';
import 'waiting_for_family_screen.dart';

/// شاشة العون العائلي الرئيسية للكفيف.
class FamilyCircleScreen extends StatefulWidget {
  const FamilyCircleScreen({super.key});

  @override
  State<FamilyCircleScreen> createState() => _FamilyCircleScreenState();
}

class _FamilyCircleScreenState extends State<FamilyCircleScreen> {
  final FamilyHelpService _service = FamilyHelpService.instance;
  final TtsHapticService _tts = TtsHapticService.instance;
  bool _sending = false;
  String _status = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final n = _service.members.length;
      _tts.speak(
        n == 0
            ? 'دائرة العون العائلي. اضغط على طلب مساعدة عامة من العائلة، أو أضف فرداً من العائلة.'
            : 'دائرة العون العائلي. لديك $n من أفراد العائلة. '
                'اضغط على طلب مساعدة عامة من العائلة، أو اختر فرداً لطلب مساعدة مباشر.',
      );
    });
  }

  Future<void> _requestGeneralHelp() async {
    await _sendHelpRequest();
  }

  Future<void> _requestDirectHelp(FamilyMember member) async {
    await _sendHelpRequest(target: member);
  }

  Future<void> _sendHelpRequest({FamilyMember? target}) async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _status = target == null
          ? 'جارٍ إرسال طلب مساعدة عامة إلى العائلة…'
          : 'جارٍ إرسال طلب مساعدة مباشر إلى ${target.name}…';
    });

    final result = await _service.sendQuickHelp(to: target);
    if (!mounted) return;

    setState(() {
      _sending = false;
      _status = result.message;
    });

    final activeReq = _service.activeRequest;
    if (result.outcome == QuickHelpOutcome.sent && activeReq != null) {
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

    _tts.haptic(
      result.outcome == QuickHelpOutcome.sent
          ? HapticKind.success
          : HapticKind.warning,
    );
    _tts.speak(result.message);
  }

  Future<void> _addMemberDialog() async {
    final nameCtrl = TextEditingController();
    final phoneCtrl = TextEditingController();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('إضافة فرد من العائلة'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                autofocus: true,
                textInputAction: TextInputAction.next,
                style: const TextStyle(fontSize: AppConstants.fontBodyLarge),
                decoration: const InputDecoration(labelText: 'الاسم'),
              ),
              const SizedBox(height: AppConstants.spacing),
              TextField(
                controller: phoneCtrl,
                keyboardType: TextInputType.phone,
                style: const TextStyle(fontSize: AppConstants.fontBodyLarge),
                decoration: const InputDecoration(labelText: 'رقم الهاتف'),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );

    final name = nameCtrl.text.trim();
    final phone = phoneCtrl.text.trim();
    nameCtrl.dispose();
    phoneCtrl.dispose();

    if (saved != true) return;
    if (name.isEmpty || phone.isEmpty) {
      _tts.feedback('الاسم ورقم الهاتف مطلوبان.', kind: HapticKind.warning);
      return;
    }
    await _service.addMember(name: name, phone: phone);
    _tts.feedback('تمت إضافة $name إلى دائرة العائلة.', kind: HapticKind.success);
  }

  Future<void> _joinDialog() async {
    final ctrl = TextEditingController();
    final go = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('الانضمام برمز عائلي'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          textCapitalization: TextCapitalization.characters,
          style: const TextStyle(fontSize: AppConstants.fontBodyLarge),
          decoration: const InputDecoration(labelText: 'رمز الدعوة'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('انضمام'),
          ),
        ],
      ),
    );
    final code = ctrl.text;
    ctrl.dispose();
    if (go != true) return;

    final ok = await _service.joinWithCode(code);
    if (!mounted) return;
    _tts.feedback(
      ok ? 'تم حفظ رمز الدائرة العائلية.' : 'الرمز غير صحيح. حاول مرة أخرى.',
      kind: ok ? HapticKind.success : HapticKind.warning,
    );
  }

  Future<void> _confirmRemove(FamilyMember m) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('حذف ${m.name}؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await _service.removeMember(m.id);
      _tts.feedback('تم حذف ${m.name}.', kind: HapticKind.warning);
    }
  }

  void _openHelperDashboard() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const FamilyHelperDashboardScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final members = _service.members;
        return Scaffold(
          appBar: AppBar(
            title: const Text('دائرة العون العائلي'),
            leading: Semantics(
              button: true,
              label: 'رجوع إلى الشاشة الرئيسية',
              hint: 'العودة إلى القائمة الرئيسية',
              excludeSemantics: true,
              child: IconButton(
                icon: const Icon(Icons.arrow_forward),
                iconSize: 32,
                onPressed: () {
                  _tts.haptic(HapticKind.tap);
                  Navigator.of(context).pop();
                },
              ),
            ),
          ),
          body: SafeArea(
            child: ListView(
              padding: const EdgeInsets.all(AppConstants.screenPadding),
              children: [
                // زر ضخم في أعلى الشاشة لطلب المساعدة العامة
                BigActionButton(
                  icon: Icons.sos,
                  label: 'طلب مساعدة عامة من العائلة',
                  subtitle: 'يرسل نداءً فورياً لجميع أفراد العائلة المتاحين',
                  hint: 'اضغط لإرسال طلب مساعدة عامة لجميع أفراد العائلة',
                  background: AppColors.danger,
                  foreground: AppColors.onAccent,
                  speakOnPress: '',
                  haptic: HapticKind.danger,
                  onPressed: _sending ? null : _requestGeneralHelp,
                ),
                if (_status.isNotEmpty) ...[
                  const SizedBox(height: AppConstants.spacing),
                  Semantics(
                    liveRegion: true,
                    child: InfoCard(
                      borderColor: AppColors.sky,
                      child: Text(_status, style: theme.textTheme.bodyLarge),
                    ),
                  ),
                ],
                const SizedBox(height: AppConstants.spacing),
                Semantics(
                  header: true,
                  child: Text('أفراد العائلة', style: theme.textTheme.titleLarge),
                ),
                const SizedBox(height: 8),
                if (members.isEmpty)
                  InfoCard(
                    child: Text(
                      'لم تضف أحداً بعد. أضف فرداً من العائلة أو شارك رابط الدعوة.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                for (final m in members) ...[
                  _MemberCard(
                    member: m,
                    onDirectHelp: () => _requestDirectHelp(m),
                    onCall: () async {
                      final ok = await _service.callMember(m);
                      if (!ok) {
                        _tts.feedback('تعذر إجراء الاتصال.',
                            kind: HapticKind.warning);
                      }
                    },
                    onRemove: () => _confirmRemove(m),
                  ),
                  const SizedBox(height: AppConstants.spacing),
                ],
                BigActionButton(
                  icon: Icons.person_add,
                  label: 'إضافة فرد من العائلة',
                  hint: 'يفتح نافذة لإضافة اسم ورقم هاتف فرد من العائلة',
                  background: AppColors.yellow,
                  onPressed: _addMemberDialog,
                ),
                const SizedBox(height: AppConstants.spacing),
                InfoCard(
                  borderColor: AppColors.yellow,
                  child: Semantics(
                    label:
                        'رمز الدعوة العائلي ${_service.inviteCode.split("").join(" ")}',
                    excludeSemantics: true,
                    child: Column(
                      children: [
                        Text('رمز الدعوة العائلي',
                            style: theme.textTheme.titleMedium),
                        const SizedBox(height: 8),
                        Text(
                          _service.inviteCode,
                          style: const TextStyle(
                            fontSize: 36,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 6,
                            color: AppColors.yellow,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: AppConstants.spacing),
                BigActionButton(
                  icon: Icons.share,
                  label: 'مشاركة رابط الدعوة',
                  hint: 'يولّد رابط الدعوة ويشاركه مع أفراد العائلة',
                  background: AppColors.sky,
                  onPressed: _service.shareInvite,
                ),
                const SizedBox(height: AppConstants.spacing),
                BigActionButton(
                  icon: Icons.group_add,
                  label: 'الانضمام برمز عائلي',
                  hint: 'للانضمام إلى دائرة عائلة باستخدام رمز الدعوة',
                  background: AppColors.surfaceHigh,
                  foreground: AppColors.sky,
                  borderColor: AppColors.sky,
                  onPressed: _joinDialog,
                ),
                const SizedBox(height: AppConstants.spacing),
                BigActionButton(
                  icon: Icons.volunteer_activism,
                  label: 'واجهة فرد العائلة (المتطوع)',
                  subtitle: 'استقبال طلبات المساعدة وتقديم الدعم المرئي',
                  hint: 'يفتح لوحة تحكم فرد العائلة لاستقبال الطلبات',
                  background: AppColors.surfaceHigh,
                  foreground: AppColors.yellow,
                  borderColor: AppColors.yellow,
                  onPressed: _openHelperDashboard,
                ),
                if (!_service.isBackendConfigured) ...[
                  const SizedBox(height: AppConstants.spacing),
                  Text(
                    AppConstants.todoFamilyBackendMissing,
                    style: theme.textTheme.bodyMedium,
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _MemberCard extends StatelessWidget {
  const _MemberCard({
    required this.member,
    required this.onDirectHelp,
    required this.onCall,
    required this.onRemove,
  });

  final FamilyMember member;
  final VoidCallback onDirectHelp;
  final VoidCallback onCall;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InfoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            button: true,
            label: 'طلب مساعدة مباشر من ${member.name}',
            hint: 'اضغط لإرسال طلب مساعدة مباشر إلى ${member.name}',
            excludeSemantics: true,
            onTap: onDirectHelp,
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: onDirectHelp,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Row(
                  children: [
                    const Icon(Icons.person, color: AppColors.yellow, size: 32),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(member.name, style: theme.textTheme.titleLarge),
                          Text(
                            'اضغط لإرسال طلب مساعدة مباشر',
                            style: theme.textTheme.bodyMedium,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: AppConstants.spacing),
          BigActionButton(
            icon: Icons.sos,
            label: 'طلب مساعدة مباشر من ${member.name}',
            hint: 'يرسل طلب مساعدة مباشر إلى ${member.name}',
            background: AppColors.sky,
            foreground: AppColors.onAccent,
            speakOnPress: '',
            onPressed: onDirectHelp,
          ),
          const SizedBox(height: AppConstants.spacing),
          BigActionButton(
            icon: Icons.call,
            label: 'اتصال هاتفي بـ ${member.name}',
            hint: 'يتصل هاتفياً بـ ${member.name}',
            background: AppColors.yellow,
            onPressed: onCall,
          ),
          const SizedBox(height: AppConstants.spacing),
          BigActionButton(
            icon: Icons.delete,
            label: 'حذف ${member.name}',
            hint: 'يحذف ${member.name} من قائمة العائلة',
            background: AppColors.surfaceHigh,
            foreground: AppColors.danger,
            borderColor: AppColors.danger,
            onPressed: onRemove,
          ),
        ],
      ),
    );
  }
}
