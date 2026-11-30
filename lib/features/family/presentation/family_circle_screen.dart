import 'package:flutter/material.dart';

import '../../../core/constants/app_constants.dart';
import '../../../core/services/family_help_service.dart';
import '../../../core/services/tts_haptic_service.dart';
import '../../../core/theme/app_colors.dart';
import '../../../core/widgets/accessible_widgets.dart';

/// شاشة دائرة العون العائلي (أفراد العائلة فقط في نسخة MVP).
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
            ? 'دائرة العائلة. لم تضف أحداً بعد. اضغط على إضافة فرد من العائلة.'
            : 'دائرة العائلة. لديك $n من أفراد العائلة. '
                'اضغط على اطلب مساعدة عاجلة لإرسال رسالة بموقعك.',
      );
    });
  }

  Future<void> _requestHelp() async {
    if (_sending) return;
    setState(() {
      _sending = true;
      _status = 'جارٍ تجهيز طلب المساعدة وتحديد موقعك…';
    });
    final result = await _service.sendQuickHelp();
    if (!mounted) return;
    setState(() {
      _sending = false;
      _status = result.message;
    });
    _tts.haptic(result.status == HelpRequestStatus.opened
        ? HapticKind.success
        : HapticKind.warning);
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

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final members = _service.members;
        return Scaffold(
          appBar: AppBar(
            title: const Text('دائرة العائلة'),
            leading: Semantics(
              button: true,
              label: 'رجوع إلى الشاشة الرئيسية',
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
                BigActionButton(
                  icon: Icons.sos,
                  label: 'اطلب مساعدة عاجلة',
                  subtitle: 'رسالة جاهزة مع موقعك',
                  hint: 'يجهّز رسالة مساعدة مع موقعك لأول فرد في العائلة',
                  background: AppColors.danger,
                  speakOnPress: '',
                  haptic: HapticKind.danger,
                  onPressed: _sending ? null : _requestHelp,
                ),
                if (_status.isNotEmpty) ...[
                  const SizedBox(height: AppConstants.spacing),
                  InfoCard(
                    borderColor: AppColors.sky,
                    child: Text(_status, style: theme.textTheme.bodyLarge),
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
                      'لم تضف أحداً بعد. أضف فرداً من العائلة ليتمكن من مساعدتك.',
                      style: theme.textTheme.bodyLarge,
                    ),
                  ),
                for (final m in members) ...[
                  _MemberCard(
                    member: m,
                    onCall: () async {
                      final ok = await _service.callMember(m);
                      if (!ok) {
                        _tts.feedback('تعذر إجراء الاتصال.', kind: HapticKind.warning);
                      }
                    },
                    onMessage: () async {
                      final r = await _service.sendQuickHelp(to: m);
                      _tts.feedback(r.message,
                          kind: r.success == HelpRequestStatus.opened
                              ? HapticKind.success
                              : HapticKind.warning);
                    },
                    onRemove: () => _confirmRemove(m),
                  ),
                  const SizedBox(height: AppConstants.spacing),
                ],
                BigActionButton(
                  icon: Icons.person_add,
                  label: 'إضافة فرد من العائلة',
                  background: AppColors.yellow,
                  onPressed: _addMemberDialog,
                ),
                const SizedBox(height: AppConstants.spacing),
                // رمز الدعوة العائلي (بدون تعقيد شبكة متطوعين عامة).
                InfoCard(
                  borderColor: AppColors.yellow,
                  child: Semantics(
                    label: 'رمز الدعوة العائلي ${_service.inviteCode.split("").join(" ")}',
                    excludeSemantics: true,
                    child: Column(
                      children: [
                        Text('رمز الدعوة العائلي', style: theme.textTheme.titleMedium),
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
                  label: 'شارك رمز الدعوة',
                  hint: 'يشارك الرمز مع فرد من العائلة ليدعمك',
                  background: AppColors.sky,
                  onPressed: _service.shareInvite,
                ),
                const SizedBox(height: AppConstants.spacing),
                BigActionButton(
                  icon: Icons.group_add,
                  label: 'الانضمام برمز عائلي',
                  background: AppColors.surfaceHigh,
                  foreground: AppColors.sky,
                  borderColor: AppColors.sky,
                  onPressed: _joinDialog,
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
    required this.onCall,
    required this.onMessage,
    required this.onRemove,
  });

  final FamilyMember member;
  final VoidCallback onCall;
  final VoidCallback onMessage;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return InfoCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            label: '${member.name}، رقم ${member.phone}',
            excludeSemantics: true,
            child: Text(member.name, style: theme.textTheme.titleLarge),
          ),
          const SizedBox(height: AppConstants.spacing),
          BigActionButton(
            icon: Icons.call,
            label: 'اتصل بـ ${member.name}',
            background: AppColors.yellow,
            onPressed: onCall,
          ),
          const SizedBox(height: AppConstants.spacing),
          BigActionButton(
            icon: Icons.sms,
            label: 'أرسل طلب مساعدة إلى ${member.name}',
            background: AppColors.sky,
            onPressed: onMessage,
          ),
          const SizedBox(height: AppConstants.spacing),
          BigActionButton(
            icon: Icons.delete,
            label: 'حذف ${member.name}',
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
