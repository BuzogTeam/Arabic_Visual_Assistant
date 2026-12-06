import 'dart:convert';
import 'dart:io';

import 'package:arabic_visual_assistant/config/api_keys.dart';
import 'package:arabic_visual_assistant/core/app_contracts.dart';
import 'package:arabic_visual_assistant/features/family/data/family_remote_repository.dart';
import 'package:arabic_visual_assistant/features/family/data/services/fcm_call_notification_service.dart';
import 'package:arabic_visual_assistant/features/family/data/services/incoming_call_bridge.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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

      // force: true (e.g. toggling «متاح للمساعدة» ON) -> re-syncs immediately
      await service.syncFcmTokenForUser('user_123', force: true);
      expect(saved, hasLength(2));

      // Token refresh -> saved immediately
      currentToken = 'fcm_token_v2';
      final refreshed = await service.syncFcmTokenForUser(
        'user_123',
        explicitToken: 'fcm_token_v2',
      );
      expect(refreshed, 'fcm_token_v2');
      expect(saved, hasLength(3));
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
          'basira_incoming_call_v3',
        );
        expect(
          android.channelId,
          FcmCallNotificationService.incomingCallChannelId,
        );
        expect(android.importance, Importance.high);
        expect(android.priority, Priority.max);
        expect(android.category, AndroidNotificationCategory.call);
        expect(android.fullScreenIntent, isTrue);
        expect(android.visibility, NotificationVisibility.public);
        expect(android.ongoing, isTrue);
        expect(android.playSound, isTrue);
        expect(android.enableVibration, isTrue);
        expect(android.actions, hasLength(2));
        expect(android.actions![0].id, FcmCallNotificationService.actionAcceptCall);
        expect(android.actions![0].title, 'رد');
        expect(android.actions![0].showsUserInterface, isTrue);
        expect(android.actions![1].id, FcmCallNotificationService.actionDeclineCall);
        expect(android.actions![1].title, 'رفض');
        expect(android.actions![1].showsUserInterface, isFalse);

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
      'default PUSH_DISPATCH_URL points to Render /send-push and sends high-priority data-only payloads for calls (omitting notification)',
      () {
        expect(
          ApiKeys.pushDispatchUrl,
          'https://baseer-agora-token.onrender.com/send-push',
        );
        expect(
          ApiKeys.pushHealthUrl,
          'https://baseer-agora-token.onrender.com/health',
        );
        expect(
          FamilyRemoteRepository.defaultPushDispatchUrl,
          ApiKeys.pushDispatchUrl,
        );
        expect(
          FamilyRemoteRepository.pushDispatchTimeout,
          const Duration(seconds: 45),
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
        expect(incomingBody['priority'], 'high');
        expect(
          incomingBody['android_channel_id'],
          FcmCallNotificationService.incomingCallChannelId,
        );
        // MUST omit notification block for incoming calls so native BasiraFirebaseMessagingService
        // intercepts onMessageReceived even when terminated and displays Accept/Decline + lock-screen UI!
        expect(incomingBody.containsKey('notification'), isFalse);

        final data = incomingBody['data'] as Map<String, String>;
        expect(data['requestId'], 'req_1');
        expect(data['type'], 'incoming_call');
        expect(data['status'], 'pending');
        expect(data['callerName'], 'خالد');
        expect(data['channelName'], 'ch_req_1');
        expect(data['agoraChannelId'], 'ch_req_1');
        expect(data['title'], 'اتصال عون وارد من خالد');
        expect(data['body'], 'يطلب مساعدتك المرئية المباشرة الآن');
        expect(
          data['android_channel_id'],
          FcmCallNotificationService.incomingCallChannelId,
        );

        // Call status updates are also data-only (never ringing channel, stops lock-screen ringing natively)
        final cancelledBody = FamilyRemoteRepository.buildPushDispatchBody(
          targetExternalIds: const <String>['helper_1'],
          targetFcmTokens: const <String>['tok_a'],
          title: 'تم إلغاء مكالمة العون',
          message: 'تم إلغاء طلب العون',
          collapseId: 'req_1',
          requestId: 'req_1',
          notificationType: 'call_cancelled',
        );
        expect(cancelledBody.containsKey('notification'), isFalse);
        expect(
          cancelledBody['android_channel_id'],
          FcmCallNotificationService.callStatusChannelId,
        );
        expect(
          (cancelledBody['data'] as Map<String, String>)['status'],
          'cancelled',
        );

        // Non-call location alerts keep notification block and use locationShareChannelId
        final locBody = FamilyRemoteRepository.buildPushDispatchBody(
          targetExternalIds: const <String>['helper_1'],
          targetFcmTokens: const <String>['tok_a'],
          title: 'موقع جغرافي جديد',
          message: 'شارك موقعه',
          collapseId: 'loc_1',
          requestId: 'loc_1',
          notificationType: 'location_share',
        );
        expect(locBody['notification'], isA<Map<String, String>>());
        expect(
          locBody['android_channel_id'],
          FcmCallNotificationService.locationShareChannelId,
        );
      },
    );

    test(
      'extractAvailableTargetsFromDocs resolves member fcmTokens accurately and safely skips empty tokens',
      () {
        final result = FamilyRemoteRepository.extractAvailableTargetsFromDocs(
          candidateUids: const <String>[
            'blind_1',
            'helper_valid',
            'helper_empty_token',
            'helper_unavailable',
            'helper_default_avail',
            'helper_removed',
          ],
          excludeUid: 'blind_1',
          userDocs: const <String, Map<String, dynamic>>{
            'blind_1': <String, dynamic>{
              'isAvailable': true,
              'fcmToken': 'tok_blind_self',
            },
            'helper_valid': <String, dynamic>{
              'isAvailable': true,
              'fcmToken': '  tok_helper_1  ',
            },
            'helper_empty_token': <String, dynamic>{
              'isAvailable': true,
              'fcmToken': '   ',
            },
            'helper_unavailable': <String, dynamic>{
              'isAvailable': false,
              'fcmToken': 'tok_unavailable',
            },
            'helper_default_avail': <String, dynamic>{
              // Missing isAvailable defaults to true so members aren't dropped
              'fcmToken': 'tok_helper_2',
            },
            'helper_removed': <String, dynamic>{
              'status': 'removed',
              'isAvailable': true,
              'fcmToken': 'tok_removed',
            },
          },
        );

        expect(
          result.uids,
          <String>['helper_valid', 'helper_empty_token', 'helper_default_avail'],
        );
        expect(result.fcmTokens, <String>['tok_helper_1', 'tok_helper_2']);
      },
    );

    test(
      'warmUpPushServer sends lightweight GET /health and never throws on error',
      () async {
        final repo = FamilyRemoteRepository.instance;
        repo.resetWarmUpStateForTesting();

        Uri? requestedUri;
        final okClient = MockClient((request) async {
          requestedUri = request.url;
          expect(request.method, 'GET');
          return http.Response(
            jsonEncode(<String, dynamic>{'ok': true, 'fcmConfigured': true}),
            200,
          );
        });

        final ok = await repo.warmUpPushServer(
          httpClient: okClient,
          force: true,
        );
        expect(ok, isTrue);
        expect(
          requestedUri.toString(),
          'https://baseer-agora-token.onrender.com/health',
        );

        final failClient = MockClient((_) async {
          throw Exception('network-down');
        });
        final failed = await repo.warmUpPushServer(
          httpClient: failClient,
          force: true,
        );
        expect(failed, isFalse);
      },
    );

    test(
      'sendPushNotification retries once automatically on 5xx and on timeout',
      () async {
        final repo = FamilyRemoteRepository.instance;
        var attempts5xx = 0;
        Map<String, dynamic>? sentPayload;

        final client5xx = MockClient((request) async {
          attempts5xx++;
          sentPayload = jsonDecode(request.body) as Map<String, dynamic>;
          if (attempts5xx == 1) {
            return http.Response('Service Unavailable (cold start)', 503);
          }
          return http.Response('{"ok":true}', 200);
        });

        await repo.sendPushNotification(
          targetExternalIds: const <String>['helper_1'],
          targetFcmTokens: const <String>['tok_live_1'],
          title: 'اتصال عون وارد من خالد',
          message: 'أحتاج مساعدة الآن',
          collapseId: 'req_retry_1',
          requestId: 'req_retry_1',
          callerName: 'خالد',
          channelName: 'ch_retry_1',
          httpClient: client5xx,
          retryDelay: Duration.zero,
        );
        expect(attempts5xx, 2);
        expect(sentPayload?.containsKey('notification'), isFalse);
        expect(sentPayload?['priority'], 'high');
        expect(
          sentPayload?['android_channel_id'],
          FcmCallNotificationService.incomingCallChannelId,
        );
        expect(
          (sentPayload?['data'] as Map<String, dynamic>)['channelName'],
          'ch_retry_1',
        );

        // Timeout retry test
        var attemptsTimeout = 0;
        final clientTimeout = MockClient((request) async {
          attemptsTimeout++;
          if (attemptsTimeout == 1) {
            await Future<void>.delayed(const Duration(milliseconds: 80));
            return http.Response('too late', 200);
          }
          return http.Response('{"ok":true}', 200);
        });

        await repo.sendPushNotification(
          targetExternalIds: const <String>['helper_1'],
          targetFcmTokens: const <String>['tok_live_2'],
          title: 'اتصال عون وارد من خالد',
          message: 'أحتاج مساعدة الآن',
          collapseId: 'req_retry_2',
          requestId: 'req_retry_2',
          callerName: 'خالد',
          channelName: 'ch_retry_2',
          httpClient: clientTimeout,
          timeoutOverride: const Duration(milliseconds: 25),
          retryDelay: Duration.zero,
        );
        expect(attemptsTimeout, 2);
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

    test(
      'background Dart handler skips overwriting or re-ringing when native BasiraFirebaseMessagingService already handled or user declined',
      () async {
        final shown = <_ShownNotification>[];
        final cancelled = <int>[];
        final nowMs = DateTime.now().millisecondsSinceEpoch;
        final nativeEvents = <String, String>{
          'req_native_ring': 'incoming:$nowMs',
          'req_native_declined': 'declined:$nowMs',
          'req_native_cancelled': 'cancelled:$nowMs',
          'req_native_stale': 'incoming:${nowMs - 300000}',
        };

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
          nativeCallEventReader: (requestId) async => nativeEvents[requestId],
        );

        // 1) Native service already displayed lock-screen incoming call -> do NOT overwrite!
        await service.handleRemoteMessage(
          const RemoteMessage(
            data: <String, dynamic>{
              'type': 'incoming_call',
              'requestId': 'req_native_ring',
              'callerName': 'خالد',
              'channelName': 'ch_ring',
            },
          ),
          fromBackground: true,
        );
        expect(shown, isEmpty);

        // 2) User already tapped Decline natively -> do NOT re-ring when Dart isolate finishes booting!
        await service.handleRemoteMessage(
          const RemoteMessage(
            data: <String, dynamic>{
              'type': 'incoming_call',
              'requestId': 'req_native_declined',
              'callerName': 'خالد',
              'channelName': 'ch_declined',
            },
          ),
          fromBackground: true,
        );
        expect(shown, isEmpty);

        // 3) Native service already handled cancellation -> suppress duplicate status banner, still clear stale IDs
        await service.handleRemoteMessage(
          const RemoteMessage(
            data: <String, dynamic>{
              'type': 'call_cancelled',
              'requestId': 'req_native_cancelled',
              'callerName': 'خالد',
            },
          ),
          fromBackground: true,
        );
        expect(shown, isEmpty);
        expect(
          cancelled,
          contains(
            FcmCallNotificationService.incomingNotificationIdFor(
              'req_native_cancelled',
            ),
          ),
        );

        // 4) Stale/expired native marker (>2m) -> Dart fallback STILL shows full-screen call alert
        await service.handleRemoteMessage(
          const RemoteMessage(
            data: <String, dynamic>{
              'type': 'incoming_call',
              'requestId': 'req_native_stale',
              'callerName': 'سعد',
              'channelName': 'ch_stale',
            },
          ),
          fromBackground: true,
        );
        expect(shown, hasLength(1));
        expect(shown.first.title, 'اتصال عون وارد من سعد');

        service.dispose();
      },
    );

    test(
      'extractAvailableTargetsFromDocs falls back to memberProfiles fcmToken for direct member SOS',
      () {
        final direct = FamilyRemoteRepository.extractAvailableTargetsFromDocs(
          candidateUids: const <String>['helper_direct'],
          excludeUid: 'blind_1',
          targetMemberId: 'helper_direct',
          userDocs: const <String, Map<String, dynamic>>{
            'helper_direct': <String, dynamic>{
              'isAvailable': false, // direct SOS still targets the chosen member
            },
          },
          memberProfiles: const <String, Map<String, dynamic>>{
            'helper_direct': <String, dynamic>{
              'fcmToken': 'tok_from_profile',
            },
          },
        );
        expect(direct.uids, <String>['helper_direct']);
        expect(direct.fcmTokens, <String>['tok_from_profile']);
      },
    );

    test(
      'basira_incoming_call_v3 channel, payload keys, AndroidManifest, R8 rules, and Kotlin native service maintain 100% parity',
      () {
        expect(
          FcmCallNotificationService.incomingCallChannelId,
          'basira_incoming_call_v3',
        );

        final payloadBody = FamilyRemoteRepository.buildPushDispatchBody(
          targetExternalIds: const <String>['helper_1'],
          targetFcmTokens: const <String>['fcm_tok_1'],
          title: 'اتصال عون وارد من سالم',
          message: 'أحتاج مساعدة الآن',
          collapseId: 'req_v3_1',
          requestId: 'req_v3_1',
          notificationType: 'incoming_call',
          status: 'pending',
          callerName: 'سالم',
          channelName: 'ch_v3_1',
          familyId: 'fam_v3_1',
        );

        expect(payloadBody['tokens'], <String>['fcm_tok_1']);
        expect(payloadBody['priority'], 'high');
        expect(payloadBody['android_channel_id'], 'basira_incoming_call_v3');
        expect(payloadBody.containsKey('notification'), isFalse);

        final data = payloadBody['data'] as Map<String, String>;
        for (final requiredKey in const <String>[
          'type',
          'requestId',
          'channelName',
          'callerName',
          'status',
          'android_channel_id',
        ]) {
          expect(data[requiredKey], isNotNull, reason: 'Missing $requiredKey');
          expect(
            data[requiredKey]!.isNotEmpty,
            isTrue,
            reason: 'Empty $requiredKey',
          );
        }
        expect(data['android_channel_id'], 'basira_incoming_call_v3');

        // Verify exact Android native parity across Manifest, ProGuard, keep.xml, and Kotlin files
        final manifest =
            File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
        expect(manifest, contains('android:value="basira_incoming_call_v3"'));
        expect(manifest, contains('android:priority="100"'));
        expect(manifest, contains('com.google.firebase.MESSAGING_EVENT'));
        expect(
          manifest,
          contains(
            'io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService',
          ),
        );
        expect(manifest, contains('tools:node="remove"'));
        expect(manifest, contains('android:name=".IncomingCallActivity"'));
        expect(manifest, contains('android:showWhenLocked="true"'));
        expect(manifest, contains('android:turnScreenOn="true"'));
        expect(manifest, contains('android:excludeFromRecents="true"'));
        expect(manifest, contains('android:name=".IncomingCallActionReceiver"'));

        final proguard =
            File('android/app/proguard-rules.pro').readAsStringSync();
        for (final keepRule in const <String>[
          '-keep class com.example.arabic_visual_assistant.BasiraFirebaseMessagingService { *; }',
          '-keep class com.example.arabic_visual_assistant.IncomingCallNotificationHelper { *; }',
          '-keep class com.example.arabic_visual_assistant.IncomingCallActivity { *; }',
          '-keep class com.example.arabic_visual_assistant.IncomingCallActionReceiver { *; }',
          '-keep class com.example.arabic_visual_assistant.MainActivity { *; }',
          '-keep class com.google.firebase.messaging.** { *; }',
        ]) {
          expect(proguard, contains(keepRule));
        }

        final rawKeep =
            File('android/app/src/main/res/raw/keep.xml').readAsStringSync();
        expect(rawKeep, contains('@raw/family_alert'));

        final helperKt = File(
          'android/app/src/main/kotlin/com/example/arabic_visual_assistant/IncomingCallNotificationHelper.kt',
        ).readAsStringSync();
        expect(helperKt, contains('const val CHANNEL_ID = "basira_incoming_call_v3"'));
        expect(helperKt, contains('NotificationManager.IMPORTANCE_HIGH'));
        expect(helperKt, contains('Notification.VISIBILITY_PUBLIC'));
        expect(helperKt, contains('setBypassDnd(true)'));
        expect(helperKt, contains('AudioAttributes.USAGE_NOTIFICATION_RINGTONE'));
        expect(helperKt, contains('PowerManager.FULL_WAKE_LOCK'));
        expect(helperKt, contains('PowerManager.ACQUIRE_CAUSES_WAKEUP'));
        expect(helperKt, contains('NotificationCompat.CATEGORY_CALL'));
        expect(helperKt, contains('NotificationCompat.PRIORITY_MAX'));
        expect(helperKt, contains('setFullScreenIntent(fullScreenPendingIntent, true)'));
        expect(helperKt, contains('"رد"'));
        expect(helperKt, contains('"رفض"'));

        final fcmServiceKt = File(
          'android/app/src/main/kotlin/com/example/arabic_visual_assistant/BasiraFirebaseMessagingService.kt',
        ).readAsStringSync();
        for (final key in const <String>[
          'data["type"]',
          'data["requestId"]',
          'data["channelName"]',
          'data["callerName"]',
          'data["status"]',
          'data["android_channel_id"]',
        ]) {
          expect(fcmServiceKt, contains(key));
        }
        expect(fcmServiceKt, contains('acquireShortScreenWakeLock(applicationContext, 5_000L)'));

        final mainActivityKt = File(
          'android/app/src/main/kotlin/com/example/arabic_visual_assistant/MainActivity.kt',
        ).readAsStringSync();
        expect(mainActivityKt, contains('IncomingCallNotificationHelper.ensureCallChannel(this)'));
        expect(mainActivityKt, contains('"canUseFullScreenIntent"'));
        expect(mainActivityKt, contains('"openFullScreenIntentSettings"'));
        expect(
          mainActivityKt,
          contains('Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT'),
        );
      },
    );

    test(
      'IncomingCallBridge checks canUseFullScreenIntent and opens Android 14+ full-screen settings cleanly',
      () async {
        TestWidgetsFlutterBinding.ensureInitialized();
        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        const channel = MethodChannel(
          'com.example.arabic_visual_assistant/incoming_call',
        );
        final calls = <String>[];
        var allowed = false;

        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (MethodCall call) async {
          calls.add(call.method);
          if (call.method == 'canUseFullScreenIntent') return allowed;
          if (call.method == 'openFullScreenIntentSettings') {
            allowed = true;
            return true;
          }
          return null;
        });

        try {
          expect(await IncomingCallBridge.instance.canUseFullScreenIntent(), isFalse);
          expect(await IncomingCallBridge.instance.openFullScreenIntentSettings(), isTrue);
          expect(await IncomingCallBridge.instance.canUseFullScreenIntent(), isTrue);
          expect(calls, <String>[
            'canUseFullScreenIntent',
            'openFullScreenIntentSettings',
            'canUseFullScreenIntent',
          ]);
        } finally {
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null);
          debugDefaultTargetPlatformOverride = null;
        }
      },
    );
  });
}
