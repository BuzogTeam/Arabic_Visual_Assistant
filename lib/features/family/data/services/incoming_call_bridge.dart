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
    return IncomingCallEvent(
      action: raw['action']?.toString().trim() ?? 'open',
      requestId: raw['requestId']?.toString().trim() ?? '',
      callerName: (caller != null && caller.isNotEmpty)
          ? caller
          : 'أحد أفراد العائلة',
      channelId: raw['channelId']?.toString().trim() ?? '',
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

  Stream<IncomingCallEvent> get events => _eventsController.stream;

  void init() {
    if (_initialized || kIsWeb) return;
    _initialized = true;
    _channel.setMethodCallHandler((MethodCall call) async {
      if (call.method == 'onCallAction' && call.arguments is Map) {
        final event = IncomingCallEvent.fromMap(
          call.arguments as Map<Object?, Object?>,
        );
        if (event.requestId.isNotEmpty && !_eventsController.isClosed) {
          _eventsController.add(event);
        }
      }
    });
  }

  /// يجلب أي إجراء معلق (مثل الضغط على قبول المكالمة من شاشة القفل أثناء إغلاق التطبيق).
  Future<IncomingCallEvent?> consumePendingAction() async {
    if (kIsWeb) return null;
    try {
      final raw = await _channel.invokeMethod<dynamic>('getPendingCallAction');
      if (raw is Map) {
        final event = IncomingCallEvent.fromMap(raw);
        return event.requestId.isNotEmpty ? event : null;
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
}
