import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:arabic_visual_assistant/core/app_contracts.dart';
import 'package:arabic_visual_assistant/core/services/family_help_service.dart';
import 'package:arabic_visual_assistant/features/family/data/family_formatters.dart';
import 'package:arabic_visual_assistant/features/family/data/family_remote_repository.dart';
import 'package:arabic_visual_assistant/features/family/data/services/fcm_call_notification_service.dart';
import 'package:arabic_visual_assistant/features/family/presentation/family_helper_dashboard_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/help_call_history_screen.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Arabic date/time & Help Call status mapping', () {
    test('formats Arabic weekday, date, and 12-hour time accurately', () {
      expect(
        formatArabicDateTime(DateTime(2026, 12, 5, 16, 30)),
        'السبت، 5 ديسمبر 2026 - 04:30 م',
      );
      expect(
        formatArabicDateTime(DateTime(2026, 1, 1, 9, 5)),
        'الخميس، 1 يناير 2026 - 09:05 ص',
      );
      expect(
        formatArabicDateTime(DateTime(2026, 6, 15, 0, 5)),
        'الاثنين، 15 يونيو 2026 - 12:05 ص',
      );
      expect(
        formatArabicDateTime(DateTime(2026, 6, 15, 12, 0)),
        'الاثنين، 15 يونيو 2026 - 12:00 م',
      );
    });

    test('parses all historical call status synonyms into exact Arabic badges', () {
      final now = DateTime(2026, 12, 5, 16, 30);

      HelpRequestModel buildFromRaw(
        String rawStatus, {
        DateTime? expiresAt,
      }) {
        return FamilyRemoteRepository.helpRequestFromMap(
          'req_$rawStatus',
          <String, dynamic>{
            'blindUserId': 'blind_1',
            'familyId': 'fam_1',
            'callerName': 'سارة',
            'status': rawStatus,
            'agoraChannelId': 'ch_1234',
            'createdAt': now.millisecondsSinceEpoch,
            'expiresAt': (expiresAt ?? now.add(const Duration(seconds: 45)))
                .millisecondsSinceEpoch,
          },
        );
      }

      // منتهية (ended / completed)
      expect(
        resolveHelpCallStatus(buildFromRaw('ended'), now: now).label,
        'منتهية',
      );
      expect(
        resolveHelpCallStatus(buildFromRaw('completed'), now: now).label,
        'منتهية',
      );

      // ملغية (cancelled / canceled)
      expect(
        resolveHelpCallStatus(buildFromRaw('cancelled'), now: now).label,
        'ملغية',
      );
      expect(
        resolveHelpCallStatus(buildFromRaw('canceled'), now: now).label,
        'ملغية',
      );

      // فائتة (missed / timeout / expired / pending past expiresAt)
      expect(
        resolveHelpCallStatus(buildFromRaw('missed'), now: now).label,
        'فائتة',
      );
      expect(
        resolveHelpCallStatus(buildFromRaw('timeout'), now: now).label,
        'فائتة',
      );
      expect(
        resolveHelpCallStatus(buildFromRaw('expired'), now: now).label,
        'فائتة',
      );
      expect(
        resolveHelpCallStatus(
          buildFromRaw(
            'pending',
            expiresAt: now.subtract(const Duration(seconds: 10)),
          ),
          now: now,
        ).label,
        'فائتة',
      );

      // مرفوضة (declined / rejected)
      expect(
        resolveHelpCallStatus(buildFromRaw('declined'), now: now).label,
        'مرفوضة',
      );
      expect(
        resolveHelpCallStatus(buildFromRaw('rejected'), now: now).label,
        'مرفوضة',
      );

      // جارية / قيد الانتظار (active / connected / ringing / pending)
      expect(
        resolveHelpCallStatus(buildFromRaw('active'), now: now).label,
        'جارية',
      );
      expect(
        resolveHelpCallStatus(buildFromRaw('connected'), now: now).label,
        'جارية',
      );
      expect(
        resolveHelpCallStatus(buildFromRaw('ringing'), now: now).label,
        'قيد الانتظار',
      );
      expect(
        resolveHelpCallStatus(buildFromRaw('pending'), now: now).label,
        'قيد الانتظار',
      );
    });

    test('resolves person name with member map and clean Arabic fallback', () {
      final now = DateTime(2026, 12, 5, 16, 30);
      final withCallerName = HelpRequestModel(
        requestId: 'r1',
        blindUserId: 'blind_1',
        familyId: 'fam_1',
        callerName: 'محمد',
        status: HelpRequestStatus.ended,
        acceptedByUserId: 'helper_1',
        acceptedByName: 'أحمد',
        agoraChannelId: 'ch_1',
        isFaceBlurEnabled: true,
        createdAt: now,
        expiresAt: now,
      );

      // Helper viewing incoming call sees caller name
      expect(
        resolveCallPersonName(withCallerName, currentUid: 'helper_1'),
        'محمد',
      );
      // Blind caller viewing own outgoing call sees accepted helper name
      expect(
        resolveCallPersonName(withCallerName, currentUid: 'blind_1'),
        'أحمد',
      );

      // Legacy record without callerName resolves from family memberNames map
      final legacyRecord = HelpRequestModel(
        requestId: 'r2',
        blindUserId: 'blind_2',
        familyId: 'fam_1',
        status: HelpRequestStatus.timeout,
        agoraChannelId: 'ch_2',
        isFaceBlurEnabled: true,
        createdAt: now,
        expiresAt: now,
      );
      expect(
        resolveCallPersonName(
          legacyRecord,
          currentUid: 'helper_1',
          memberNames: const <String, String>{'blind_2': 'فاطمة'},
        ),
        'فاطمة',
      );

      // Missing every name falls back cleanly in Arabic
      expect(
        resolveCallPersonName(legacyRecord, currentUid: 'helper_1'),
        kDefaultFamilyPersonName,
      );
    });
  });

  group('Real Location Sharing (FamilyHelpService.sendMyLocation)', () {
    final service = FamilyHelpService.instance;

    tearDown(() {
      service.resetLocationTesting();
    });

    test('fails with NO fake success when activeFamilyId is missing', () async {
      var writeCalled = false;
      service.configureLocationTesting(
        uid: 'blind_uid_1',
        familyId: null,
        helperName: 'سالم',
        locationAcquirer: () async => const LocationAcquisitionResult(
          status: LocationAcquisitionStatus.success,
          latitude: 24.7136,
          longitude: 46.6753,
        ),
        locationWriter: ({
          required String familyId,
          required String senderUid,
          required String senderName,
          required double latitude,
          required double longitude,
          double? accuracy,
          String? address,
        }) async {
          writeCalled = true;
          throw UnimplementedError();
        },
      );

      final result = await service.sendMyLocation();
      expect(result.outcome, QuickHelpOutcome.failed);
      expect(writeCalled, isFalse);
      expect(result.message, isNot(contains('تم إرسال')));
      expect(result.message, contains('دائرة عائلية'));
    });

    test('fails with NO fake success when GPS is disabled', () async {
      var writeCalled = false;
      service.configureLocationTesting(
        uid: 'blind_uid_1',
        familyId: 'fam_active_1',
        helperName: 'سالم',
        locationAcquirer: () async => const LocationAcquisitionResult(
          status: LocationAcquisitionStatus.serviceDisabled,
        ),
        locationWriter: ({
          required String familyId,
          required String senderUid,
          required String senderName,
          required double latitude,
          required double longitude,
          double? accuracy,
          String? address,
        }) async {
          writeCalled = true;
          throw UnimplementedError();
        },
      );

      final result = await service.sendMyLocation();
      expect(result.outcome, QuickHelpOutcome.failed);
      expect(writeCalled, isFalse);
      expect(result.message, isNot(contains('تم إرسال')));
      expect(result.message, contains('GPS'));
    });

    test('fails with NO fake success when location permission is denied', () async {
      var writeCalled = false;
      service.configureLocationTesting(
        uid: 'blind_uid_1',
        familyId: 'fam_active_1',
        helperName: 'سالم',
        locationAcquirer: () async => const LocationAcquisitionResult(
          status: LocationAcquisitionStatus.permissionDenied,
        ),
        locationWriter: ({
          required String familyId,
          required String senderUid,
          required String senderName,
          required double latitude,
          required double longitude,
          double? accuracy,
          String? address,
        }) async {
          writeCalled = true;
          throw UnimplementedError();
        },
      );

      final result = await service.sendMyLocation();
      expect(result.outcome, QuickHelpOutcome.failed);
      expect(writeCalled, isFalse);
      expect(result.message, isNot(contains('تم إرسال')));
      expect(result.message, contains('إذن'));
    });

    test('fails with NO fake success when Firestore write fails', () async {
      service.configureLocationTesting(
        uid: 'blind_uid_1',
        familyId: 'fam_active_1',
        helperName: 'سالم',
        locationAcquirer: () async => const LocationAcquisitionResult(
          status: LocationAcquisitionStatus.success,
          latitude: 24.7136,
          longitude: 46.6753,
          accuracy: 9.0,
        ),
        locationWriter: ({
          required String familyId,
          required String senderUid,
          required String senderName,
          required double latitude,
          required double longitude,
          double? accuracy,
          String? address,
        }) async {
          throw Exception('firestore-unavailable');
        },
      );

      final result = await service.sendMyLocation();
      expect(result.outcome, QuickHelpOutcome.failed);
      expect(result.sharedLocation, isNull);
      expect(result.message, isNot(contains('تم إرسال')));
      expect(result.message, contains('تعذر حفظ'));
    });

    test('awaits real GPS + Firestore persistence and returns confirmed Arabic timestamp', () async {
      final sentTime = DateTime(2026, 12, 5, 16, 30);
      Map<String, dynamic>? capturedWrite;
      SharedLocationModel? pushedLocation;

      service.configureLocationTesting(
        uid: 'blind_uid_99',
        familyId: 'fam_riyadh_1',
        helperName: 'عبدالله',
        locationAcquirer: () async => const LocationAcquisitionResult(
          status: LocationAcquisitionStatus.success,
          latitude: 24.7136,
          longitude: 46.6753,
          accuracy: 8.4,
          address: 'الرياض، حي العليا',
        ),
        locationWriter: ({
          required String familyId,
          required String senderUid,
          required String senderName,
          required double latitude,
          required double longitude,
          double? accuracy,
          String? address,
        }) async {
          final mapsUrl = buildGoogleMapsUrl(latitude, longitude);
          capturedWrite = <String, dynamic>{
            'familyId': familyId,
            'senderUid': senderUid,
            'senderName': senderName,
            'latitude': latitude,
            'longitude': longitude,
            'accuracy': accuracy,
            'address': address,
            'mapsUrl': mapsUrl,
          };
          return SharedLocationModel(
            locationId: 'loc_confirmed_1',
            familyId: familyId,
            senderUid: senderUid,
            senderName: senderName,
            latitude: latitude,
            longitude: longitude,
            accuracy: accuracy,
            address: address,
            mapsUrl: mapsUrl,
            sentAt: sentTime,
          );
        },
        pushDispatcher: ({
          required String familyId,
          required SharedLocationModel sharedLocation,
          FamilyMember? to,
        }) async {
          pushedLocation = sharedLocation;
        },
      );

      final result = await service.sendMyLocation();
      await Future<void>.delayed(Duration.zero);

      expect(result.outcome, QuickHelpOutcome.sent);
      expect(result.sharedLocation, isNotNull);
      expect(capturedWrite, isNotNull);
      expect(capturedWrite!['familyId'], 'fam_riyadh_1');
      expect(capturedWrite!['senderUid'], 'blind_uid_99');
      expect(capturedWrite!['senderName'], 'عبدالله');
      expect(capturedWrite!['latitude'], 24.7136);
      expect(capturedWrite!['longitude'], 46.6753);
      expect(
        capturedWrite!['mapsUrl'],
        'https://www.google.com/maps/search/?api=1&query=24.7136,46.6753',
      );
      expect(result.message, contains('تم إرسال وتأكيد حفظ موقعك'));
      expect(result.message, contains('السبت، 5 ديسمبر 2026 - 04:30 م'));
      expect(pushedLocation?.locationId, 'loc_confirmed_1');
    });

    test('sharedLocationFromMap parses persisted Firestore payload cleanly', () {
      final parsed = FamilyRemoteRepository.sharedLocationFromMap(
        'loc_42',
        <String, dynamic>{
          'familyId': 'fam_42',
          'senderUid': 'u_42',
          'senderName': 'نورة',
          'latitude': 21.4858,
          'longitude': 39.1925,
          'accuracy': 12.0,
          'sentAtClientMs': DateTime(2026, 12, 5, 16, 30).millisecondsSinceEpoch,
        },
      );

      expect(parsed, isNotNull);
      expect(parsed!.locationId, 'loc_42');
      expect(parsed.senderName, 'نورة');
      expect(
        parsed.mapsUrl,
        'https://www.google.com/maps/search/?api=1&query=21.4858,39.1925',
      );
      expect(parsed.accuracy, 12.0);
    });
  });

  group('Shared location notification bar alert (FcmCallNotificationService)', () {
    test('displays high-priority Arabic location notification, deduplicates by locationId, and routes tap to open_location', () async {
      final shown = <({int id, String title, String body, NotificationDetails details, String? payload})>[];
      final notificationService = FcmCallNotificationService(
        showNotificationOverride: (id, title, body, details, payload) async {
          shown.add((id: id, title: title, body: body, details: details, payload: payload));
        },
        cancelNotificationOverride: (id) async {},
      );

      final interactions = <CallNotificationInteraction>[];
      final sub = notificationService.interactions.listen(interactions.add);

      final first = await notificationService.showSharedLocationNotification(
        locationId: 'loc_unique_7',
        senderName: 'خالد',
        latitude: 24.7136,
        longitude: 46.6753,
        mapsUrl: buildGoogleMapsUrl(24.7136, 46.6753),
        sentAt: DateTime(2026, 12, 5, 16, 30),
        familyId: 'fam_1',
      );
      final duplicate = await notificationService.showSharedLocationNotification(
        locationId: 'loc_unique_7',
        senderName: 'خالد',
        latitude: 24.7136,
        longitude: 46.6753,
        mapsUrl: buildGoogleMapsUrl(24.7136, 46.6753),
        sentAt: DateTime(2026, 12, 5, 16, 30),
        familyId: 'fam_1',
      );

      expect(first, isTrue);
      expect(duplicate, isFalse);
      expect(shown.length, 1);
      expect(shown.first.title, 'موقع جغرافي جديد من خالد');
      expect(shown.first.body, contains('السبت، 5 ديسمبر 2026 - 04:30 م'));
      expect(shown.first.body, contains('24.71360, 46.67530'));
      expect(
        shown.first.details.android?.channelId,
        FcmCallNotificationService.locationShareChannelId,
      );
      expect(shown.first.details.android?.importance, Importance.high);

      // Tapping the shared-location notification emits 'open_location' (not 'accept')
      notificationService.handleLocalNotificationResponseForTesting(
        NotificationResponse(
          notificationResponseType: NotificationResponseType.selectedNotification,
          payload: shown.first.payload,
        ),
      );
      await Future<void>.delayed(Duration.zero);
      expect(interactions.length, 1);
      expect(interactions.first.action, 'open_location');
      expect(interactions.first.payload.state, CallNotificationState.locationShared);

      await sub.cancel();
      notificationService.dispose();
    });
  });

  group('Widget tests: Complete Help Call History & Live Shared Location Proof', () {
    testWidgets(
      'HelpCallHistoryScreen displays ALL statuses newest-first with names, Arabic timestamps & Semantics across themes',
      (WidgetTester tester) async {
        final now = DateTime(2026, 12, 5, 17, 0);
        // Intentionally unsorted input to verify client newest-first sorting
        final records = <HelpRequestModel>[
          HelpRequestModel(
            requestId: 'old_declined',
            blindUserId: 'blind_1',
            familyId: 'fam_1',
            status: HelpRequestStatus.declined,
            targetMemberName: 'طارق',
            agoraChannelId: 'ch_1',
            isFaceBlurEnabled: true,
            createdAt: DateTime(2026, 12, 1, 10, 15),
            expiresAt: DateTime(2026, 12, 1, 10, 16),
          ),
          HelpRequestModel(
            requestId: 'newest_active',
            blindUserId: 'blind_1',
            familyId: 'fam_1',
            status: HelpRequestStatus.connected,
            acceptedByName: 'منى',
            agoraChannelId: 'ch_5',
            isFaceBlurEnabled: true,
            createdAt: DateTime(2026, 12, 5, 16, 30),
            expiresAt: DateTime(2026, 12, 5, 16, 31),
          ),
          HelpRequestModel(
            requestId: 'mid_ended',
            blindUserId: 'blind_1',
            familyId: 'fam_1',
            status: HelpRequestStatus.ended,
            acceptedByName: 'يوسف',
            agoraChannelId: 'ch_4',
            isFaceBlurEnabled: true,
            createdAt: DateTime(2026, 12, 4, 14, 0),
            expiresAt: DateTime(2026, 12, 4, 14, 1),
          ),
          HelpRequestModel(
            requestId: 'mid_cancelled',
            blindUserId: 'blind_1',
            familyId: 'fam_1',
            status: HelpRequestStatus.cancelled,
            agoraChannelId: 'ch_3',
            isFaceBlurEnabled: true,
            createdAt: DateTime(2026, 12, 3, 8, 45),
            expiresAt: DateTime(2026, 12, 3, 8, 46),
          ),
          HelpRequestModel(
            requestId: 'mid_missed',
            blindUserId: 'blind_1',
            familyId: 'fam_1',
            status: HelpRequestStatus.timeout,
            agoraChannelId: 'ch_2',
            isFaceBlurEnabled: true,
            createdAt: DateTime(2026, 12, 2, 20, 0),
            expiresAt: DateTime(2026, 12, 2, 20, 1),
          ),
        ];

        for (final pref in AppThemePreference.values) {
          final semanticsHandle = tester.ensureSemantics();
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.forPreference(pref),
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: HelpCallHistoryScreen(
                  key: ValueKey<AppThemePreference>(pref),
                  currentUidOverride: 'blind_1',
                  familyIdOverride: 'fam_1',
                  nowOverride: now,
                  historyStreamOverride:
                      Stream<List<HelpRequestModel>>.value(records),
                  memberNamesStreamOverride:
                      Stream<Map<String, String>>.value(const <String, String>{}),
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // All 5 records rendered (newest first)
          expect(find.text('جميع المكالمات (5)'), findsOneWidget);
          expect(find.text('جارية'), findsOneWidget);
          expect(find.text('منتهية'), findsOneWidget);

          // Names & Arabic formatted date/time
          expect(find.text('منى'), findsOneWidget);
          expect(find.text('يوسف'), findsOneWidget);
          expect(find.text('السبت، 5 ديسمبر 2026 - 04:30 م'), findsOneWidget);

          // Verify newest-first visual ordering: 'منى' (Dec 5) is above 'يوسف' (Dec 4)
          final newestDy = tester.getTopLeft(find.text('منى')).dy;
          final olderDy = tester.getTopLeft(find.text('يوسف')).dy;
          expect(newestDy, lessThan(olderDy));

          // Verify Semantics includes Arabic status badge description
          expect(
            find.bySemanticsLabel(RegExp('حالة المكالمة: منتهية')),
            findsWidgets,
          );

          // Scroll down to verify older records (cancelled, missed, declined) are never filtered out
          await tester.scrollUntilVisible(find.text('ملغية'), 180);
          expect(find.text('ملغية'), findsOneWidget);
          expect(find.text(kDefaultFamilyPersonName), findsWidgets);

          await tester.scrollUntilVisible(find.text('فائتة'), 180);
          expect(find.text('فائتة'), findsOneWidget);

          await tester.scrollUntilVisible(find.text('مرفوضة'), 180);
          expect(find.text('مرفوضة'), findsOneWidget);
          expect(find.text('طارق'), findsOneWidget);

          semanticsHandle.dispose();
        }
      },
    );

    testWidgets(
      'FamilyHelperDashboardScreen shows live shared location proof, opens Google Maps URL, and notifies on arrival',
      (WidgetTester tester) async {
        final now = DateTime(2026, 12, 5, 16, 30);
        final locController =
            StreamController<List<SharedLocationModel>>.broadcast();
        final reqController =
            StreamController<List<HelpRequestModel>>.broadcast();
        final notifiedLocations = <SharedLocationModel>[];
        Uri? openedUri;

        final semanticsHandle = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: FamilyHelperDashboardScreen(
                familyIdOverride: 'fam_live_1',
                nowOverride: now,
                sharedLocationsStreamOverride: locController.stream,
                helpHistoryStreamOverride: reqController.stream,
                memberNamesStreamOverride:
                    Stream<Map<String, String>>.value(const <String, String>{
                  'blind_1': 'خالد',
                }),
                onNewLocationArrival: (loc) async {
                  notifiedLocations.add(loc);
                },
                onOpenMapsOverride: (uri) async {
                  openedUri = uri;
                  return true;
                },
              ),
            ),
          ),
        );

        // Emit empty initial state first
        locController.add(const <SharedLocationModel>[]);
        reqController.add(<HelpRequestModel>[
          HelpRequestModel(
            requestId: 'hist_ended_1',
            blindUserId: 'blind_1',
            familyId: 'fam_live_1',
            status: HelpRequestStatus.ended,
            agoraChannelId: 'ch_hist',
            isFaceBlurEnabled: true,
            createdAt: DateTime(2026, 12, 5, 15, 0),
            expiresAt: DateTime(2026, 12, 5, 15, 1),
          ),
        ]);
        await tester.pumpAndSettle();

        expect(find.text('لم تتم مشاركة موقع جغرافي بعد'), findsOneWidget);
        expect(notifiedLocations, isEmpty);

        // Now blind user shares a real location -> live proof appears immediately!
        final incomingLoc = SharedLocationModel(
          locationId: 'loc_live_99',
          familyId: 'fam_live_1',
          senderUid: 'blind_1',
          senderName: 'خالد',
          latitude: 24.7136,
          longitude: 46.6753,
          accuracy: 8.0,
          address: 'الرياض، طريق الملك فهد',
          mapsUrl: buildGoogleMapsUrl(24.7136, 46.6753),
          sentAt: now,
        );
        locController.add(<SharedLocationModel>[incomingLoc]);
        await tester.pumpAndSettle();

        expect(find.text('خالد'), findsWidgets);
        expect(find.text('السبت، 5 ديسمبر 2026 - 04:30 م'), findsOneWidget);
        expect(find.text('24.71360, 46.67530'), findsOneWidget);
        expect(find.text('الرياض، طريق الملك فهد'), findsOneWidget);
        expect(find.text('دقة التحديد: ±8 متر'), findsOneWidget);
        expect(find.text('فتح في خرائط جوجل'), findsOneWidget);

        // Notification triggered once for the newly arrived location
        expect(notifiedLocations.length, 1);
        expect(notifiedLocations.first.locationId, 'loc_live_99');

        // Re-emitting same location does NOT spam duplicate notifications
        locController.add(<SharedLocationModel>[incomingLoc]);
        await tester.pumpAndSettle();
        expect(notifiedLocations.length, 1);

        // Tapping "فتح في خرائط جوجل" opens the exact required Google Maps URL
        final mapsBtn = find.text('فتح في خرائط جوجل');
        await tester.ensureVisible(mapsBtn);
        await tester.tap(mapsBtn);
        await tester.pumpAndSettle();

        expect(
          openedUri.toString(),
          'https://www.google.com/maps/search/?api=1&query=24.7136,46.6753',
        );

        // Complete history card is also visible with resolved member name & Arabic status
        final historyBadge = find.text('منتهية');
        await tester.scrollUntilVisible(historyBadge, 200);
        expect(historyBadge, findsOneWidget);

        semanticsHandle.dispose();
        await locController.close();
        await reqController.close();
      },
    );
  });
}
