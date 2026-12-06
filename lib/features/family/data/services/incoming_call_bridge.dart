import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// حدث قادم من شاشة المكالمة الواردة الأصلية على أندرويد (قبول / اعتذار / انتهاء المهلة).
class IncomingCallEvent {
  const IncomingCallEvent({
    required this.action,
    required this.requestId,
    this.callerName = 'أحد أفراد العائلة',
    this.channelId = '',
  });

  /// `accept`, `decline`, `timeout`, or `open`
  final String action;
  final String requestId;
  final String callerName;
  final String channelId;

  factory IncomingCallEvent.fromMap(Map<Object?, Object?> raw) {
    final caller = raw['callerName']?.toString().trim();
    final rawChannel = raw['channelName']?.toString().trim();
    final fallbackChannel = raw['channelId']?.toString().trim();
    final agoraChannel = raw['agoraChannelId']?.toString().trim();
    final resolvedChannel = (rawChannel != null && rawChannel.isNotEmpty)
        ? rawChannel
        : (fallbackChannel != null && fallbackChannel.isNotEmpty)
            ? fallbackChannel
            : (agoraChannel ?? '');
    return IncomingCallEvent(
      action: raw['action']?.toString().trim() ?? 'open',
      requestId: raw['requestId']?.toString().trim() ?? '',
      callerName: (caller != null && caller.isNotEmpty)
          ? caller
          : 'أحد أفراد العائلة',
      channelId: resolvedChannel,
    );
  }
}

/// جسر التواصل مع شاشة المكالمة الواردة الأصلية (Android FullScreenIntent).
class IncomingCallBridge {
  IncomingCallBridge._();
  static final IncomingCallBridge instance = IncomingCallBridge._();

  static const MethodChannel _channel = MethodChannel(
    'com.example.arabic_visual_assistant/incoming_call',
  );

  final StreamController<IncomingCallEvent> _eventsController =
      StreamController<IncomingCallEvent>.broadcast();

  bool _initialized = false;
  IncomingCallEvent? _bufferedEvent;
  String? _activeCallChannel;
  bool _isNavigatingToCall = false;

  Stream<IncomingCallEvent> get events => _eventsController.stream;

  /// القناة النشطة حالياً في شاشة مكالمة Agora لمنع فتحها مرتين.
  String? get activeCallChannel => _activeCallChannel;

  /// هل يجري حالياً الانتقال إلى شاشة مكالمة Agora؟
  bool get isNavigatingToCall => _isNavigatingToCall;

  /// حارس برمجي يمنع فتح شاشة مكالمة Agora مرتين لنفس الغرفة.
  bool tryBeginCallNavigation(String channelName) {
    final clean = channelName.trim();
    if (_isNavigatingToCall) {
      debugPrint(
        'IncomingCallBridge: blocked duplicate call navigation '
        '(already navigating, channel=$clean)',
      );
      return false;
    }
    if (clean.isNotEmpty && _activeCallChannel == clean) {
      debugPrint(
        'IncomingCallBridge: blocked duplicate call navigation '
        '(channel already active: $clean)',
      );
      return false;
    }
    _isNavigatingToCall = true;
    return true;
  }

  /// يثبّت اسم الغرفة النشطة بعد فتح شاشة المكالمة وينهِي حالة الانتقال.
  void markCallScreenOpened(String channelName) {
    final clean = channelName.trim();
    if (clean.isNotEmpty) {
      _activeCallChannel = clean;
    }
    _isNavigatingToCall = false;
  }

  /// يلغي حالة الانتقال المؤقتة دون المساس بأي غرفة نشطة حالياً.
  void cancelPendingNavigation() {
    _isNavigatingToCall = false;
  }

  /// يحرّر الحارس عند مغادرة شاشة المكالمة أو إلغاء الانتقال.
  void releaseCallNavigation([String? channelName]) {
    final clean = channelName?.trim();
    _isNavigatingToCall = false;
    if (clean == null || clean.isEmpty || _activeCallChannel == clean) {
      _activeCallChannel = null;
    }
  }

  /// يستهلك أي حدث وصل مبكراً قبل الاشتراك في البث (مثل لحظة الإقلاع البارد).
  IncomingCallEvent? takeBufferedEvent() {
    final event = _bufferedEvent;
    _bufferedEvent = null;
    return event;
  }

  void init() {
    if (_initialized || kIsWeb) return;
    _initialized = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'onCallAction' && call.arguments is Map) {
        final event = IncomingCallEvent.fromMap(
          call.arguments as Map<Object?, Object?>,
        );
        if (event.requestId.isNotEmpty || event.channelId.isNotEmpty) {
          if (_eventsController.hasListener && !_eventsController.isClosed) {
            _eventsController.add(event);
          } else {
            _bufferedEvent = event;
          }
        }
      }
    });
  }

  /// يجلب أي إجراء معلق (مثل الضغط على قبول المكالمة من شاشة القفل أثناء إغلاق التطبيق).
  Future<IncomingCallEvent?> consumePendingAction() async {
    final buffered = takeBufferedEvent();
    if (buffered != null) return buffered;
    if (kIsWeb) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('getPendingCallAction');
      if (raw is Map) {
        final event = IncomingCallEvent.fromMap(raw);
        return (event.requestId.isNotEmpty || event.channelId.isNotEmpty)
            ? event
            : null;
      }
    } catch (e) {
      debugPrint('IncomingCallBridge.consumePendingAction failed: $e');
    }
    return null;
  }

  /// يُظهر إشعار المكالمة الواردة بملء الشاشة عند الحاجة.
  Future<void> showIncomingCall({
    required String requestId,
    required String callerName,
    String channelId = '',
    String familyId = '',
  }) async {
    if (kIsWeb || requestId.trim().isEmpty) return;
    try {
      await _channel.invokeMethod<void>('showIncomingCall', <String, dynamic>{
        'requestId': requestId.trim(),
        'callerName': callerName.trim().isNotEmpty
            ? callerName.trim()
            : 'أحد أفراد العائلة',
        'channelId': channelId.trim(),
        'familyId': familyId.trim(),
      });
    } catch (e) {
      debugPrint('IncomingCallBridge.showIncomingCall failed: $e');
    }
  }

  /// يُسكت الرنين ويزيل إشعار المكالمة الواردة فوراً (عند القبول أو الإلغاء أو انتهاء المهلة).
  Future<void> dismissIncomingCall([String? requestId]) async {
    if (kIsWeb) return;
    try {
      await _channel.invokeMethod<void>(
        'dismissIncomingCall',
        <String, dynamic>{'requestId': requestId ?? ''},
      );
    } catch (e) {
      debugPrint('IncomingCallBridge.dismissIncomingCall failed: $e');
    }
  }

  /// يتحقق على أندرويد 14+ (API 34+) مما إذا كان إذن `USE_FULL_SCREEN_INTENT` مفعّلاً
  /// لإيقاظ الشاشة وعرض المكالمات الواردة فوق شاشة القفل.
  Future<bool> canUseFullScreenIntent() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return true;
    try {
      final allowed = await _channel.invokeMethod<bool>(
        'canUseFullScreenIntent',
      );
      return allowed ?? true;
    } on MissingPluginException {
      return true;
    } catch (e) {
      debugPrint('IncomingCallBridge.canUseFullScreenIntent failed: $e');
      return true;
    }
  }

  /// يفتح شاشة إعدادات النظام الخاصة بتفعيل ظهور المكالمات فوق شاشة القفل (أندرويد 14+).
  Future<bool> openFullScreenIntentSettings() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return false;
    try {
      final opened = await _channel.invokeMethod<bool>(
        'openFullScreenIntentSettings',
      );
      return opened ?? false;
    } on MissingPluginException {
      return false;
    } catch (e) {
      debugPrint('IncomingCallBridge.openFullScreenIntentSettings failed: $e');
      return false;
    }
  }
}
