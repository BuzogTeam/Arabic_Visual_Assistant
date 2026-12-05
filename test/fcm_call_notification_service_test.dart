import 'package:arabic_visual_assistant/config/api_keys.dart';
import 'package:arabic_visual_assistant/core/app_contracts.dart';
import 'package:arabic_visual_assistant/features/family/data/family_remote_repository.dart';
import 'package:arabic_visual_assistant/features/family/data/services/fcm_call_notification_service.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

class _ShownNotification {
  const _ShownNotification({
    required this.id,
    required this.title,
    required this.body,
    required this.details,
    required this.payload,
  });

  final int id;
  final String title;
  final String body;
  final NotificationDetails details;
  final String? payload;
}

void main() {
  group('CallNotificationPayload parsing & serialization', () {
    test('parses incoming, active, cancelled, ended, and missed states', () {
      expect(
        CallNotificationPayload.fromMap(const <String, dynamic>{
          'type': 'incoming_call',
          'requestId': 'req_1',
          'callerName': 'سالم',
          'agoraChannelId': 'ch_abc',
        }).state,
        CallNotificationState.incoming,
      );
      expect(
        CallNotificationPayload.fromMap(const <String, dynamic>{
          'type': 'call_active',
          'requestId': 'req_1',
        }).state,
        CallNotificationState.active,
      );
      expect(
        CallNotificationPayload.fromMap(const <String, dynamic>{
          'type': 'call_cancelled',
          'requestId': 'req_1',
        }).state,
        CallNotificationState.cancelled,
      );
      expect(
        CallNotificationPayload.fromMap(const <String, dynamic>{
          'type': 'call_ended',
          'requestId': 'req_1',
        }).state,
        CallNotificationState.ended,
      );
      expect(
        CallNotificationPayload.fromMap(const <String, dynamic>{
          'type': 'timeout',
          'requestId': 'req_1',
        }).state,
        CallNotificationState.missed,
      );
    });

    test('round-trips JSON payload cleanly', () {
      const original = CallNotificationPayload(
        state: CallNotificationState.incoming,
        requestId: 'req_42',
        callerName: 'محمد',
        channelName: 'ch_42',
        familyId: 'fam_9',
        rawType: 'incoming_call',
      );
      final parsed =
          CallNotificationPayload.fromPayloadJson(original.toPayloadJson());
      expect(parsed, isNotNull);
      expect(parsed!.state, CallNotificationState.incoming);
      expect(parsed.requestId, 'req_42');
      expect(parsed.callerName, 'محمد');
      expect(parsed.channelName, 'ch_42');
      expect(parsed.familyId, 'fam_9');
    });
  });

  group('FcmCallNotificationService token sync & Android notification bar', () {
    test('syncFcmTokenForUser saves token and deduplicates unchanged writes',
        () async {
      final saved = <({String uid, String token})>[];
      var currentToken = 'fcm_token_v1';

      final service = FcmCallNotificationService(
        tokenFetcher: () async => currentToken,
        tokenSaver: (uid, token) async {
          saved.add((uid: uid, token: token));
        },
        showNotificationOverride: (_, __, ___, ____, _____) async {},
        cancelNotificationOverride: (_) async {},
      );

      final first = await service.syncFcmTokenForUser('user_123');
      expect(first, 'fcm_token_v1');
      expect(saved, hasLength(1));
      expect(saved.first.uid, 'user_123');
      expect(saved.first.token, 'fcm_token_v1');

      // Same uid & same token -> deduplicated
      await service.syncFcmTokenForUser('user_123');
      expect(saved, hasLength(1));

      // Token refresh -> saved immediately
      currentToken = 'fcm_token_v2';
      final refreshed = await service.syncFcmTokenForUser(
        'user_123',
        explicitToken: 'fcm_token_v2',
      );
      expect(refreshed, 'fcm_token_v2');
      expect(saved, hasLength(2));
      expect(saved.last.token, 'fcm_token_v2');

      service.dispose();
    });

    test(
      'background FCM incoming call displays max-priority fullScreenIntent call notification',
      () async {
        final shown = <_ShownNotification>[];
        final cancelled = <int>[];

        final service = FcmCallNotificationService(
          showNotificationOverride: (id, title, body, details, payload) async {
            shown.add(
              _ShownNotification(
                id: id,
                title: title,
                body: body,
                details: details,
                payload: payload,
              ),
            );
          },
          cancelNotificationOverride: (id) async {
            cancelled.add(id);
          },
        );

        const message = RemoteMessage(
          data: <String, dynamic>{
            'type': 'incoming_call',
            'requestId': 'req_emergency_1',
            'callerName': 'خالد',
            'agoraChannelId': 'ch_emg_1',
            'familyId': 'fam_1',
          },
        );

        await service.handleRemoteMessage(message, fromBackground: true);

        expect(shown, hasLength(1));
        final notif = shown.first;
        expect(
          notif.id,
          FcmCallNotificationService.incomingNotificationIdFor(
            'req_emergency_1',
          ),
        );
        expect(notif.title, 'اتصال عون وارد من خالد');
        expect(notif.body, 'يطلب مساعدتك المرئية المباشرة الآن');

        final android = notif.details.android!;
        expect(
          android.channelId,
          FcmCallNotificationService.incomingCallChannelId,
        );
        expect(android.importance, Importance.max);
        expect(android.priority, Priority.max);
        expect(android.category, AndroidNotificationCategory.call);
        expect(android.fullScreenIntent, isTrue);
        expect(android.ongoing, isTrue);
        expect(android.playSound, isTrue);
        expect(android.enableVibration, isTrue);
        expect(android.actions, hasLength(2));

        service.dispose();
      },
    );

    test(
      'call status lifecycle updates Android notification bar for incoming -> active -> ended, cancelled, and missed',
      () async {
        final shown = <_ShownNotification>[];
        final cancelled = <int>[];

        final service = FcmCallNotificationService(
          showNotificationOverride: (id, title, body, details, payload) async {
            shown.add(
              _ShownNotification(
                id: id,
                title: title,
                body: body,
                details: details,
                payload: payload,
              ),
            );
          },
          cancelNotificationOverride: (id) async {
            cancelled.add(id);
          },
        );

        // 1) Incoming -> Active -> Ended
        await service.showIncomingCallNotification(
          requestId: 'req_100',
          callerName: 'فاطمة',
          channelId: 'ch_100',
        );
        expect(shown.last.title, 'اتصال عون وارد من فاطمة');

        await service.syncHelpRequestStatusToNotificationBar(
          requestId: 'req_100',
          status: HelpRequestStatus.connected,
          peerName: 'فاطمة',
        );
        expect(
          cancelled,
          contains(
            FcmCallNotificationService.incomingNotificationIdFor('req_100'),
          ),
        );
        expect(shown.last.title, 'مكالمة عون جارية');
        expect(shown.last.body, 'مكالمة مرئية نشطة مع فاطمة');
        expect(shown.last.details.android!.ongoing, isTrue);
        expect(shown.last.details.android!.silent, isTrue);

        await service.syncHelpRequestStatusToNotificationBar(
          requestId: 'req_100',
          status: HelpRequestStatus.ended,
          peerName: 'فاطمة',
        );
        expect(
          cancelled,
          contains(
            FcmCallNotificationService.activeNotificationIdFor('req_100'),
          ),
        );
        expect(shown.last.title, 'انتهت مكالمة العون');
        expect(shown.last.body, 'انتهت مكالمة العون مع فاطمة');
        expect(shown.last.details.android!.ongoing, isFalse);

        // Duplicate ended event for same requestId is deduplicated
        final countBeforeDuplicate = shown.length;
        await service.syncHelpRequestStatusToNotificationBar(
          requestId: 'req_100',
          status: HelpRequestStatus.ended,
        );
        expect(shown.length, countBeforeDuplicate);

        // 2) Cancelled call (preserves cached caller name)
        await service.showIncomingCallNotification(
          requestId: 'req_200',
          callerName: 'يوسف',
        );
        await service.handleRemoteMessage(
          const RemoteMessage(
            data: <String, dynamic>{
              'type': 'call_cancelled',
              'requestId': 'req_200',
            },
          ),
          fromBackground: true,
        );
        expect(
          cancelled,
          contains(
            FcmCallNotificationService.incomingNotificationIdFor('req_200'),
          ),
        );
        expect(shown.last.title, 'تم إلغاء مكالمة العون');
        expect(shown.last.body, 'تم إلغاء طلب العون من يوسف');

        // 3) Missed / timeout call
        await service.showIncomingCallNotification(
          requestId: 'req_300',
          callerName: 'نورة',
        );
        await service.syncHelpRequestStatusToNotificationBar(
          requestId: 'req_300',
          status: HelpRequestStatus.timeout,
        );
        expect(shown.last.title, 'مكالمة عون فائتة');
        expect(shown.last.body, 'فاتتك مكالمة عون من نورة');
        expect(
          shown.last.details.android!.category,
          AndroidNotificationCategory.missedCall,
        );

        service.dispose();
      },
    );

    test(
      'default PUSH_DISPATCH_URL points to Render /send-push and builds data-only JSON payload without duplicate OS notification fields',
      () {
        expect(
          ApiKeys.pushDispatchUrl,
          'https://baseer-agora-token.onrender.com/send-push',
        );
        expect(
          FamilyRemoteRepository.defaultPushDispatchUrl,
          ApiKeys.pushDispatchUrl,
        );

        final incomingBody = FamilyRemoteRepository.buildPushDispatchBody(
          targetExternalIds: const <String>['helper_1'],
          targetFcmTokens: const <String>['tok_a', 'tok_a', '  ', 'tok_b'],
          title: 'اتصال عون وارد من خالد',
          message: 'يطلب مساعدتك المرئية المباشرة الآن',
          collapseId: 'req_1',
          requestId: 'req_1',
          notificationType: 'incoming_call',
          callerName: 'خالد',
          agoraChannelId: 'ch_req_1',
          familyId: 'fam_1',
        );

        expect(incomingBody['tokens'], <String>['tok_a', 'tok_b']);
        expect(incomingBody['fcmTokens'], <String>['tok_a', 'tok_b']);
        expect(
          incomingBody['android_channel_id'],
          FcmCallNotificationService.incomingCallChannelId,
        );
        expect(incomingBody['dataOnly'], isTrue);
        // No top-level notification/title/body to avoid OS duplicate notification in background
        expect(incomingBody.containsKey('notification'), isFalse);
        expect(incomingBody.containsKey('title'), isFalse);
        expect(incomingBody.containsKey('body'), isFalse);

        final data = incomingBody['data'] as Map<String, String>;
        expect(data['requestId'], 'req_1');
        expect(data['type'], 'incoming_call');
        expect(data['callerName'], 'خالد');
        expect(data['agoraChannelId'], 'ch_req_1');
        expect(
          data['android_channel_id'],
          FcmCallNotificationService.incomingCallChannelId,
        );

        // Status alerts use callStatusChannelId (never the ringing incoming channel!)
        final cancelledBody = FamilyRemoteRepository.buildPushDispatchBody(
          targetExternalIds: const <String>['helper_1'],
          targetFcmTokens: const <String>['tok_a'],
          title: 'تم إلغاء مكالمة العون',
          message: 'تم إلغاء طلب العون',
          collapseId: 'req_1',
          requestId: 'req_1',
          notificationType: 'call_cancelled',
        );
        expect(
          cancelledBody['android_channel_id'],
          FcmCallNotificationService.callStatusChannelId,
        );

        // Location alerts use locationShareChannelId
        final locBody = FamilyRemoteRepository.buildPushDispatchBody(
          targetExternalIds: const <String>['helper_1'],
          targetFcmTokens: const <String>['tok_a'],
          title: 'موقع جغرافي جديد',
          message: 'شارك موقعه',
          collapseId: 'loc_1',
          requestId: 'loc_1',
          notificationType: 'location_share',
        );
        expect(
          locBody['android_channel_id'],
          FcmCallNotificationService.locationShareChannelId,
        );
      },
    );

    test(
      'background handler suppresses duplicate local notification when OS already displayed RemoteMessage.notification, while still dismissing ringing calls',
      () async {
        final shown = <_ShownNotification>[];
        final cancelled = <int>[];

        final service = FcmCallNotificationService(
          showNotificationOverride: (id, title, body, details, payload) async {
            shown.add(
              _ShownNotification(
                id: id,
                title: title,
                body: body,
                details: details,
                payload: payload,
              ),
            );
          },
          cancelNotificationOverride: (id) async {
            cancelled.add(id);
          },
        );

        // Incoming message with RemoteNotification already rendered by Android OS in background -> no duplicate!
        await service.handleRemoteMessage(
          const RemoteMessage(
            notification: RemoteNotification(
              title: 'اتصال عون وارد من خالد',
              body: 'يطلب مساعدتك الآن',
            ),
            data: <String, dynamic>{
              'type': 'incoming_call',
              'requestId': 'req_dup_1',
              'callerName': 'خالد',
              'agoraChannelId': 'ch_dup_1',
            },
          ),
          fromBackground: true,
        );
        expect(shown, isEmpty);

        // Cancelled message with RemoteNotification -> dismisses incoming notification without showing duplicate status banner
        await service.handleRemoteMessage(
          const RemoteMessage(
            notification: RemoteNotification(
              title: 'تم إلغاء مكالمة العون',
              body: 'تم إلغاء الطلب',
            ),
            data: <String, dynamic>{
              'type': 'call_cancelled',
              'requestId': 'req_dup_1',
            },
          ),
          fromBackground: true,
        );
        expect(shown, isEmpty);
        expect(
          cancelled,
          contains(
            FcmCallNotificationService.incomingNotificationIdFor('req_dup_1'),
          ),
        );

        service.dispose();
      },
    );
  });
}
