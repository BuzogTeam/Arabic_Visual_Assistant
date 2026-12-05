import 'package:flutter/material.dart';

import '../../../core/app_contracts.dart';
import '../../../theme/app_theme.dart';

/// الاسم العربي الافتراضي عند غياب اسم المُرسل أو المتصل.
const String kDefaultFamilyPersonName = 'أحد أفراد العائلة';

const List<String> _arabicWeekdays = <String>[
  'الاثنين', // DateTime.monday = 1
  'الثلاثاء', // DateTime.tuesday = 2
  'الأربعاء', // DateTime.wednesday = 3
  'الخميس', // DateTime.thursday = 4
  'الجمعة', // DateTime.friday = 5
  'السبت', // DateTime.saturday = 6
  'الأحد', // DateTime.sunday = 7
];

const List<String> _arabicMonths = <String>[
  'يناير',
  'فبراير',
  'مارس',
  'أبريل',
  'مايو',
  'يونيو',
  'يوليو',
  'أغسطس',
  'سبتمبر',
  'أكتوبر',
  'نوفمبر',
  'ديسمبر',
];

/// ينسّق التاريخ والوقت بالعربية مع اسم اليوم:
/// مثال: `السبت، 5 ديسمبر 2026 - 04:30 م`
String formatArabicDateTime(DateTime dateTime) {
  final local = dateTime.toLocal();
  final weekday = _arabicWeekdays[(local.weekday - 1).clamp(0, 6)];
  final month = _arabicMonths[(local.month - 1).clamp(0, 11)];
  final hour24 = local.hour;
  final hour12 = hour24 % 12 == 0 ? 12 : hour24 % 12;
  final hourStr = hour12.toString().padLeft(2, '0');
  final minuteStr = local.minute.toString().padLeft(2, '0');
  final period = hour24 >= 12 ? 'م' : 'ص';
  return '$weekday، ${local.day} $month ${local.year} - $hourStr:$minuteStr $period';
}

/// يبني رابط خرائط جوجل المعتمد لمشاركة وفتح الإحداثيات الحقيقية.
String buildGoogleMapsUrl(double latitude, double longitude) {
  return 'https://www.google.com/maps/search/?api=1&query=$latitude,$longitude';
}

/// ينسّق الإحداثيات الجغرافية لعرضها بشكل واضح وقابل للقراءة.
String formatCoordinatesText(double latitude, double longitude) {
  return '${latitude.toStringAsFixed(5)}, ${longitude.toStringAsFixed(5)}';
}

/// نافذة اعتبار الموقع المُشارك «موقع حديث» (60 دقيقة).
const Duration kRecentSharedLocationWindow = Duration(minutes: 60);

/// يعيد `true` إذا كان الموقع الجغرافي المُشارك خلال آخر 60 دقيقة (شاملاً الدقيقة 60).
bool isSharedLocationRecent(DateTime sentAt, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final diff = current.difference(sentAt);
  return diff <= kRecentSharedLocationWindow;
}

/// ينسّق العمر النسبي للوقت بالعربية (مثل: «منذ لحظات»، «منذ 15 دقيقة»، «منذ ساعتين»).
String formatArabicRelativeAge(DateTime timestamp, {DateTime? now}) {
  final current = now ?? DateTime.now();
  final diff = current.difference(timestamp);
  if (diff.isNegative || diff.inMinutes < 1) {
    return 'منذ لحظات';
  }
  final minutes = diff.inMinutes;
  if (minutes < 60) {
    if (minutes == 1) return 'منذ دقيقة';
    if (minutes == 2) return 'منذ دقيقتين';
    if (minutes <= 10) return 'منذ $minutes دقائق';
    return 'منذ $minutes دقيقة';
  }
  final hours = diff.inHours;
  if (hours < 24) {
    if (hours == 1) return 'منذ ساعة';
    if (hours == 2) return 'منذ ساعتين';
    if (hours <= 10) return 'منذ $hours ساعات';
    return 'منذ $hours ساعة';
  }
  final days = diff.inDays;
  if (days == 1) return 'منذ يوم';
  if (days == 2) return 'منذ يومين';
  if (days <= 10) return 'منذ $days أيام';
  return 'منذ $days يوماً';
}

/// يحوّل قيمة الحالة المخزنة في Firestore (بكل مرادفاتها المحتملة) إلى [HelpRequestStatus].
HelpRequestStatus parseHelpRequestStatus(dynamic raw) {
  final normalized = (raw?.toString() ?? '')
      .trim()
      .toLowerCase()
      .replaceAll('-', '_')
      .replaceAll(' ', '_');

  switch (normalized) {
    case 'ended':
    case 'completed':
    case 'complete':
    case 'finished':
    case 'done':
      return HelpRequestStatus.ended;
    case 'cancelled':
    case 'canceled':
    case 'aborted':
      return HelpRequestStatus.cancelled;
    case 'missed':
    case 'timeout':
    case 'timed_out':
    case 'timedout':
    case 'expired':
    case 'no_answer':
    case 'unanswered':
      return HelpRequestStatus.timeout;
    case 'declined':
    case 'rejected':
    case 'refused':
    case 'denied':
      return HelpRequestStatus.declined;
    case 'connected':
    case 'active':
    case 'ongoing':
    case 'in_progress':
    case 'live':
      return HelpRequestStatus.connected;
    case 'blindapproved':
    case 'blind_approved':
      return HelpRequestStatus.blindApproved;
    case 'accepted':
    case 'answered':
      return HelpRequestStatus.accepted;
    case 'pending':
    case 'ringing':
    case 'waiting':
    case 'calling':
    case '':
      return HelpRequestStatus.pending;
    default:
      for (final value in HelpRequestStatus.values) {
        if (value.name.toLowerCase() == normalized) {
          return value;
        }
      }
      return HelpRequestStatus.pending;
  }
}

/// الفئة البصرية لحالة مكالمة العون في السجل.
enum HelpCallBadgeTone {
  completed,
  cancelled,
  missed,
  declined,
  active,
  waiting,
}

/// توصيف عرض شارة الحالة في سجل مكالمات العون (النص العربي، الأيقونة، النغمة، وإمكانية الوصول).
class HelpCallStatusPresentation {
  const HelpCallStatusPresentation({
    required this.effectiveStatus,
    required this.label,
    required this.icon,
    required this.tone,
  });

  final HelpRequestStatus effectiveStatus;
  final String label;
  final IconData icon;
  final HelpCallBadgeTone tone;

  /// يختار لوناً واضحاً عالي التباين ومتوافقاً مع السمات الثلاث (فاتح / داكن / تباين عالٍ).
  Color resolveColor(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final extras = BasiraThemeExtras.of(context);
    final isLight = theme.brightness == Brightness.light;

    switch (tone) {
      case HelpCallBadgeTone.completed:
        return extras.success;
      case HelpCallBadgeTone.cancelled:
        return extras.isHighContrast ? scheme.onSurface : extras.subtleText;
      case HelpCallBadgeTone.missed:
        if (extras.isHighContrast) return BasiraBrandColors.highContrastAccent;
        return isLight ? const Color(0xFFB45309) : const Color(0xFFFBBF24);
      case HelpCallBadgeTone.declined:
        return isLight ? BasiraBrandColors.lightDangerText : scheme.error;
      case HelpCallBadgeTone.active:
        return scheme.primary;
      case HelpCallBadgeTone.waiting:
        if (extras.isHighContrast) return BasiraBrandColors.highContrastAccent;
        return isLight ? BasiraBrandColors.deepNightBlue : scheme.secondary;
    }
  }
}

/// يحسب الحالة الفعلية والعربية لطلب المساعدة مع مراعاة انتهاء المهلة للطلبات المعلّقة.
HelpCallStatusPresentation resolveHelpCallStatus(
  HelpRequestModel request, {
  DateTime? now,
}) {
  final current = now ?? DateTime.now();
  final effective = request.status == HelpRequestStatus.pending &&
          current.isAfter(request.expiresAt)
      ? HelpRequestStatus.timeout
      : request.status;

  switch (effective) {
    case HelpRequestStatus.ended:
      return const HelpCallStatusPresentation(
        effectiveStatus: HelpRequestStatus.ended,
        label: 'منتهية',
        icon: Icons.check_circle_outline_rounded,
        tone: HelpCallBadgeTone.completed,
      );
    case HelpRequestStatus.cancelled:
      return const HelpCallStatusPresentation(
        effectiveStatus: HelpRequestStatus.cancelled,
        label: 'ملغية',
        icon: Icons.cancel_outlined,
        tone: HelpCallBadgeTone.cancelled,
      );
    case HelpRequestStatus.timeout:
      return const HelpCallStatusPresentation(
        effectiveStatus: HelpRequestStatus.timeout,
        label: 'فائتة',
        icon: Icons.phone_missed_rounded,
        tone: HelpCallBadgeTone.missed,
      );
    case HelpRequestStatus.declined:
      return const HelpCallStatusPresentation(
        effectiveStatus: HelpRequestStatus.declined,
        label: 'مرفوضة',
        icon: Icons.block_rounded,
        tone: HelpCallBadgeTone.declined,
      );
    case HelpRequestStatus.connected:
    case HelpRequestStatus.blindApproved:
      return HelpCallStatusPresentation(
        effectiveStatus: effective,
        label: 'جارية',
        icon: Icons.videocam_rounded,
        tone: HelpCallBadgeTone.active,
      );
    case HelpRequestStatus.pending:
    case HelpRequestStatus.accepted:
      return HelpCallStatusPresentation(
        effectiveStatus: effective,
        label: 'قيد الانتظار',
        icon: Icons.ring_volume_rounded,
        tone: HelpCallBadgeTone.waiting,
      );
  }
}

/// يعيد `true` إذا كانت المكالمة ما تزال جارية أو قيد الانتظار/الرنين ولا يجوز حذفها.
bool isHelpRequestActiveOrRinging(
  HelpRequestModel request, {
  DateTime? now,
}) {
  final effective = resolveHelpCallStatus(request, now: now).effectiveStatus;
  return effective == HelpRequestStatus.pending ||
      effective == HelpRequestStatus.accepted ||
      effective == HelpRequestStatus.blindApproved ||
      effective == HelpRequestStatus.connected;
}

/// يعيد `true` فقط للسجلات المنتهية أو الملغية أو الفائتة أو المرفوضة القابلة للحذف.
bool canDeleteHelpCallHistoryEntry(
  HelpRequestModel request, {
  DateTime? now,
}) =>
    !isHelpRequestActiveOrRinging(request, now: now);

/// يحدّد اسم الشخص الظاهر في بطاقة السجل مع بديل عربي واضح عند غياب الاسم.
String resolveCallPersonName(
  HelpRequestModel request, {
  String? currentUid,
  Map<String, String> memberNames = const <String, String>{},
}) {
  String? clean(String? raw) {
    final trimmed = raw?.trim() ?? '';
    return trimmed.isNotEmpty ? trimmed : null;
  }

  final isViewingOwnOutgoingCall = currentUid != null &&
      currentUid.trim().isNotEmpty &&
      currentUid.trim() == request.blindUserId.trim();

  if (isViewingOwnOutgoingCall) {
    return clean(request.acceptedByName) ??
        clean(memberNames[request.acceptedByUserId ?? '']) ??
        clean(request.targetMemberName) ??
        clean(memberNames[request.targetMemberId ?? '']) ??
        kDefaultFamilyPersonName;
  }

  return clean(request.callerName) ??
      clean(memberNames[request.blindUserId]) ??
      clean(request.acceptedByName) ??
      kDefaultFamilyPersonName;
}
