import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:arabic_visual_assistant/core/app_contracts.dart';
import 'package:arabic_visual_assistant/core/services/family_help_service.dart';
import 'package:arabic_visual_assistant/features/family/data/family_formatters.dart';
import 'package:arabic_visual_assistant/features/family/presentation/family_circle_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/family_helper_dashboard_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/help_call_history_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/incoming_help_request_sheet.dart';
import 'package:arabic_visual_assistant/main.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final service = FamilyHelpService.instance;

  tearDown(() {
    service.resetGlobalIncomingCallTesting();
    service.resetLocationTesting();
  });

  group('Fix 1: Global incoming-call listener across ALL screens + deduplication', () {
    testWidgets(
      'opens IncomingHelpRequestSheet over HomeScreen (outside FamilyHelperDashboardScreen) and never duplicates',
      (WidgetTester tester) async {
        final now = DateTime.now();
        final requestsController =
            StreamController<List<HelpRequestModel>>.broadcast();

        service.configureGlobalIncomingCallTesting(
          uid: 'helper_uid_1',
          familyId: 'fam_global_1',
          isAvailable: true,
          incomingRequestsStream: (_) => requestsController.stream,
          nowProvider: () => now,
        );

        await tester.pumpWidget(const ShiraaApp(showSplash: false));
        await tester.pump();

        // Confirm user is on HomeScreen (NOT on FamilyHelperDashboardScreen)
        expect(find.text('استكشاف المحيط'), findsOneWidget);
        expect(find.byType(IncomingHelpRequestSheet), findsNothing);

        final incomingReq = HelpRequestModel(
          requestId: 'req_global_99',
          blindUserId: 'blind_uid_1',
          familyId: 'fam_global_1',
          callerName: 'سالم',
          status: HelpRequestStatus.pending,
          agoraChannelId: 'ch_global_99',
          isFaceBlurEnabled: true,
          createdAt: now,
          expiresAt: now.add(const Duration(seconds: 45)),
        );

        requestsController.add(<HelpRequestModel>[incomingReq]);
        await tester.pumpAndSettle();

        // Sheet opens automatically over HomeScreen!
        expect(find.byType(IncomingHelpRequestSheet), findsOneWidget);
        expect(find.text('سالم'), findsOneWidget);
        expect(find.text('قبول المساعدة'), findsOneWidget);

        // Re-emitting the exact same active request must NOT open a second sheet
        requestsController.add(<HelpRequestModel>[incomingReq]);
        await tester.pumpAndSettle();
        expect(find.byType(IncomingHelpRequestSheet), findsOneWidget);

        // Calling IncomingHelpRequestSheet.show again for the same active request is also blocked
        final ctx = ShiraaApp.navigatorKey.currentContext!;
        unawaited(
          IncomingHelpRequestSheet.show(
            ctx,
            request: incomingReq,
            blindUserName: 'سالم',
          ),
        );
        await tester.pumpAndSettle();
        expect(find.byType(IncomingHelpRequestSheet), findsOneWidget);

        await requestsController.close();
      },
    );

    testWidgets(
      'deduplicates incoming call so IncomingHelpRequestSheet never opens twice when helper IS already on FamilyHelperDashboardScreen',
      (WidgetTester tester) async {
        final now = DateTime.now();
        final requestsController =
            StreamController<List<HelpRequestModel>>.broadcast();

        service.configureGlobalIncomingCallTesting(
          uid: 'helper_uid_2',
          familyId: 'fam_global_2',
          isAvailable: true,
          incomingRequestsStream: (_) => requestsController.stream,
          nowProvider: () => now,
        );

        await tester.pumpWidget(const ShiraaApp(showSplash: false));
        await tester.pump();

        // Navigate onto FamilyHelperDashboardScreen sharing the same live request stream
        ShiraaApp.navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => FamilyHelperDashboardScreen(
              familyIdOverride: 'fam_global_2',
              nowOverride: now,
              helpHistoryStreamOverride: requestsController.stream,
              sharedLocationsStreamOverride:
                  Stream<List<SharedLocationModel>>.value(
                const <SharedLocationModel>[],
              ),
              memberNamesStreamOverride:
                  Stream<Map<String, String>>.value(const <String, String>{}),
            ),
          ),
        );
        await tester.pump();
        requestsController.add(const <HelpRequestModel>[]);
        await tester.pumpAndSettle();

        final incomingReq = HelpRequestModel(
          requestId: 'req_dup_dashboard_1',
          blindUserId: 'blind_uid_2',
          familyId: 'fam_global_2',
          callerName: 'فاطمة',
          status: HelpRequestStatus.pending,
          agoraChannelId: 'ch_dup_dash_1',
          isFaceBlurEnabled: true,
          createdAt: now,
          expiresAt: now.add(const Duration(seconds: 45)),
        );

        // Both the global listener AND FamilyHelperDashboardScreen receive this exact snapshot!
        requestsController.add(<HelpRequestModel>[incomingReq]);
        await tester.pumpAndSettle();

        expect(find.byType(IncomingHelpRequestSheet), findsOneWidget);
        expect(find.text('فاطمة'), findsWidgets);

        await requestsController.close();
      },
    );

    test(
      'ignores caller own outgoing call, expired calls, unavailable helper, and calls targeted to another helper',
      () async {
        final now = DateTime(2026, 12, 5, 18, 0);
        final requestsController =
            StreamController<List<HelpRequestModel>>.broadcast();
        final emitted = <IncomingHelpCallAlert>[];

        service.configureGlobalIncomingCallTesting(
          uid: 'helper_A',
          familyId: 'fam_filter_1',
          isAvailable: true,
          incomingRequestsStream: (_) => requestsController.stream,
          nowProvider: () => now,
        );
        final sub = service.incomingHelpCalls.listen(emitted.add);

        requestsController.add(<HelpRequestModel>[
          // 1) Own outgoing request -> ignored
          HelpRequestModel(
            requestId: 'req_self',
            blindUserId: 'helper_A',
            familyId: 'fam_filter_1',
            status: HelpRequestStatus.pending,
            agoraChannelId: 'ch_self',
            isFaceBlurEnabled: true,
            createdAt: now,
            expiresAt: now.add(const Duration(seconds: 45)),
          ),
          // 2) Expired pending request -> ignored
          HelpRequestModel(
            requestId: 'req_expired',
            blindUserId: 'blind_1',
            familyId: 'fam_filter_1',
            status: HelpRequestStatus.pending,
            agoraChannelId: 'ch_exp',
            isFaceBlurEnabled: true,
            createdAt: now.subtract(const Duration(minutes: 2)),
            expiresAt: now.subtract(const Duration(minutes: 1)),
          ),
          // 3) Direct request for helper_B -> ignored for helper_A
          HelpRequestModel(
            requestId: 'req_other_target',
            blindUserId: 'blind_1',
            familyId: 'fam_filter_1',
            targetMemberId: 'helper_B',
            status: HelpRequestStatus.pending,
            agoraChannelId: 'ch_other',
            isFaceBlurEnabled: true,
            createdAt: now,
            expiresAt: now.add(const Duration(seconds: 45)),
          ),
        ]);
        await Future<void>.delayed(Duration.zero);
        expect(emitted, isEmpty);

        // 4) Direct request specifically for helper_A -> emitted once
        final directForMe = HelpRequestModel(
          requestId: 'req_for_A',
          blindUserId: 'blind_1',
          familyId: 'fam_filter_1',
          callerName: 'أمينة',
          targetMemberId: 'helper_A',
          status: HelpRequestStatus.pending,
          agoraChannelId: 'ch_for_A',
          isFaceBlurEnabled: true,
          createdAt: now,
          expiresAt: now.add(const Duration(seconds: 45)),
        );
        requestsController.add(<HelpRequestModel>[directForMe]);
        await Future<void>.delayed(Duration.zero);
        expect(emitted, hasLength(1));
        expect(emitted.first.request.requestId, 'req_for_A');
        expect(emitted.first.callerDisplayName, 'أمينة');

        // Re-emitting same requestId is deduplicated
        requestsController.add(<HelpRequestModel>[directForMe]);
        await Future<void>.delayed(Duration.zero);
        expect(emitted, hasLength(1));

        await sub.cancel();
        await requestsController.close();
      },
    );
  });

  group('Fixes 3, 4 & 5: Blind Family screen UI/UX polish', () {
    testWidgets(
      'moves call history to accessible AppBar icon, uses 176px bottom padding, shows phone-only pill, and uses auto-dismiss floating SnackBar',
      (WidgetTester tester) async {
        service.setMembersForTesting(
          inviteCode: 'AB12CD',
          cloudMembers: const <FamilyMember>[
            FamilyMember(
              id: 'cloud_1',
              name: 'أحمد السحابي',
              phone: '',
              isCloud: true,
              isAvailable: true,
            ),
          ],
          localMembers: const <FamilyMember>[
            FamilyMember(
              id: 'phone_1',
              name: 'خالد الهاتفي',
              phone: '+966501234567',
              isCloud: false,
            ),
          ],
        );

        final semanticsHandle = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: const Directionality(
              textDirection: TextDirection.rtl,
              child: FamilyCircleScreen(),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Fix 4: Large body card for "سجل مكالمات العون" is removed; AppBar has accessible IconButton
        expect(find.text('سجل مكالمات العون'), findsNothing);
        final historyBtnFinder = find.byTooltip('سجل مكالمات العون');
        expect(historyBtnFinder, findsOneWidget);
        expect(find.byIcon(Icons.history_rounded), findsOneWidget);
        expect(
          find.bySemanticsLabel('سجل مكالمات العون'),
          findsOneWidget,
        );
        final historySize = tester.getSize(historyBtnFinder);
        expect(historySize.width, greaterThanOrEqualTo(48));
        expect(historySize.height, greaterThanOrEqualTo(48));

        // Fix 5a: Bottom scroll padding is in 160-180 range so bottom content clears voice bar
        final listView = tester.widget<ListView>(find.byType(ListView));
        final padding = listView.padding! as EdgeInsets;
        expect(padding.bottom, inInclusiveRange(160, 180));

        // Fix 3: Status/error feedback uses floating 4-second auto-dismissing SnackBar (NOT inline card)
        final locationBtn = find.text('إرسال موقعي الحالي');
        expect(locationBtn, findsOneWidget);
        await tester.tap(locationBtn);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 100));

        final snackBarFinder = find.byType(SnackBar);
        expect(snackBarFinder, findsOneWidget);
        final snackBar = tester.widget<SnackBar>(snackBarFinder);
        expect(snackBar.behavior, SnackBarBehavior.floating);
        expect(snackBar.duration, const Duration(seconds: 4));
        expect(snackBar.showCloseIcon, isTrue);

        // Auto-dismisses cleanly after 4 seconds
        await tester.pump(const Duration(seconds: 5));
        await tester.pumpAndSettle();
        expect(find.byType(SnackBar), findsNothing);

        // Fix 5b: Live cloud member badge vs phone-only «اتصال هاتفي» pill
        expect(find.text('أحمد السحابي'), findsOneWidget);
        expect(find.text('متصل بالدائرة • متاح'), findsOneWidget);
        await tester.scrollUntilVisible(find.text('خالد الهاتفي'), 180);
        expect(find.text('خالد الهاتفي'), findsOneWidget);
        expect(find.text('اتصال هاتفي'), findsOneWidget);
        expect(find.text('+966501234567'), findsOneWidget);

        // Fix 4 navigation: tapping AppBar history icon opens HelpCallHistoryScreen
        await tester.tap(historyBtnFinder);
        await tester.pumpAndSettle();
        expect(find.byType(HelpCallHistoryScreen), findsOneWidget);

        semanticsHandle.dispose();
      },
    );
  });

  group('Fix 6: Smart expiration & dismiss button for Shared Location card', () {
    test('isSharedLocationRecent & formatArabicRelativeAge enforce 60-minute window', () {
      final now = DateTime(2026, 12, 5, 18, 0);
      expect(
        isSharedLocationRecent(now.subtract(const Duration(minutes: 10)), now: now),
        isTrue,
      );
      expect(
        isSharedLocationRecent(now.subtract(const Duration(minutes: 60)), now: now),
        isTrue,
      );
      expect(
        isSharedLocationRecent(
          now.subtract(const Duration(minutes: 61)),
          now: now,
        ),
        isFalse,
      );
      expect(
        formatArabicRelativeAge(now.subtract(const Duration(seconds: 20)), now: now),
        'منذ لحظات',
      );
      expect(
        formatArabicRelativeAge(now.subtract(const Duration(minutes: 15)), now: now),
        'منذ 15 دقيقة',
      );
      expect(
        formatArabicRelativeAge(now.subtract(const Duration(hours: 2)), now: now),
        'منذ ساعتين',
      );
    });

    testWidgets(
      'shows «موقع حديث» within 60m, «آخر موقع معروف» after 60m, and supports accessible dismiss',
      (WidgetTester tester) async {
        final now = DateTime(2026, 12, 5, 18, 0);
        final locController =
            StreamController<List<SharedLocationModel>>.broadcast();
        final reqController =
            StreamController<List<HelpRequestModel>>.broadcast();

        final semanticsHandle = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: FamilyHelperDashboardScreen(
                familyIdOverride: 'fam_loc_expire_1',
                nowOverride: now,
                sharedLocationsStreamOverride: locController.stream,
                helpHistoryStreamOverride: reqController.stream,
                memberNamesStreamOverride:
                    Stream<Map<String, String>>.value(const <String, String>{}),
              ),
            ),
          ),
        );

        final recentLoc = SharedLocationModel(
          locationId: 'loc_recent_1',
          familyId: 'fam_loc_expire_1',
          senderUid: 'blind_1',
          senderName: 'سالم',
          latitude: 24.7136,
          longitude: 46.6753,
          mapsUrl: buildGoogleMapsUrl(24.7136, 46.6753),
          sentAt: now.subtract(const Duration(minutes: 15)),
        );
        final oldLoc = SharedLocationModel(
          locationId: 'loc_old_1',
          familyId: 'fam_loc_expire_1',
          senderUid: 'blind_1',
          senderName: 'سالم',
          latitude: 24.7000,
          longitude: 46.6500,
          mapsUrl: buildGoogleMapsUrl(24.7000, 46.6500),
          sentAt: now.subtract(const Duration(hours: 2)),
        );

        // Emit both a recent (<60m) and an old (>60m) location
        locController.add(<SharedLocationModel>[recentLoc, oldLoc]);
        reqController.add(const <HelpRequestModel>[]);
        await tester.pumpAndSettle();

        // Recent shows green «موقع حديث» (never old «أحدث موقع حيّ»)
        expect(find.text('أحدث موقع حيّ'), findsNothing);
        expect(find.text('موقع حديث'), findsOneWidget);
        expect(find.text('منذ 15 دقيقة'), findsOneWidget);

        // Older (>60 min) shows neutral «آخر موقع معروف» with relative age
        await tester.scrollUntilVisible(find.text('آخر موقع معروف'), 150);
        expect(find.text('آخر موقع معروف'), findsOneWidget);
        expect(find.text('منذ ساعتين'), findsOneWidget);

        // Accessible dismiss button with Semantics label 'إخفاء بطاقة الموقع'
        final dismissButtons = find.bySemanticsLabel('إخفاء بطاقة الموقع');
        expect(dismissButtons, findsNWidgets(2));
        expect(find.byIcon(Icons.close_rounded), findsNWidgets(2));

        // Dismiss the first (recent) card -> only the older card remains
        await tester.ensureVisible(dismissButtons.first);
        await tester.tap(dismissButtons.first);
        await tester.pumpAndSettle();
        expect(find.text('موقع حديث'), findsNothing);
        expect(find.text('آخر موقع معروف'), findsOneWidget);

        // Dismiss the remaining old card -> clean dismissed state with restore option
        final remainingDismiss = find.bySemanticsLabel('إخفاء بطاقة الموقع');
        expect(remainingDismiss, findsOneWidget);
        await tester.ensureVisible(remainingDismiss);
        await tester.tap(remainingDismiss);
        await tester.pumpAndSettle();
        expect(find.text('آخر موقع معروف'), findsNothing);
        expect(find.text('تم إخفاء بطاقة الموقع السابقة'), findsOneWidget);

        semanticsHandle.dispose();
        await locController.close();
        await reqController.close();
      },
    );
  });
}
