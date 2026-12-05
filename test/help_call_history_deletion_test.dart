import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:arabic_visual_assistant/core/app_contracts.dart';
import 'package:arabic_visual_assistant/core/services/family_help_service.dart';
import 'package:arabic_visual_assistant/features/family/data/family_formatters.dart';
import 'package:arabic_visual_assistant/features/family/data/family_remote_repository.dart';
import 'package:arabic_visual_assistant/features/family/presentation/family_helper_dashboard_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/help_call_history_screen.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final fixedNow = DateTime(2026, 12, 5, 17, 0);

  HelpRequestModel buildRecord({
    required String id,
    required HelpRequestStatus status,
    DateTime? createdAt,
    DateTime? expiresAt,
    String? callerName,
    String? acceptedByName,
  }) {
    final created = createdAt ?? DateTime(2026, 12, 5, 16, 30);
    return HelpRequestModel(
      requestId: id,
      blindUserId: 'blind_1',
      familyId: 'fam_1',
      callerName: callerName,
      acceptedByName: acceptedByName,
      status: status,
      agoraChannelId: 'ch_$id',
      isFaceBlurEnabled: true,
      createdAt: created,
      expiresAt: expiresAt ?? created.add(const Duration(seconds: 45)),
    );
  }

  group('Active call protection rules', () {
    test('protects active, accepted, blindApproved, and non-expired ringing/pending calls', () {
      final activeConnected = buildRecord(
        id: 'active_1',
        status: HelpRequestStatus.connected,
        createdAt: fixedNow.subtract(const Duration(minutes: 5)),
        expiresAt: fixedNow.subtract(const Duration(minutes: 4)),
      );
      final blindApproved = buildRecord(
        id: 'approved_1',
        status: HelpRequestStatus.blindApproved,
        createdAt: fixedNow.subtract(const Duration(seconds: 20)),
        expiresAt: fixedNow.add(const Duration(seconds: 25)),
      );
      final ringingPending = buildRecord(
        id: 'ringing_1',
        status: HelpRequestStatus.pending,
        createdAt: fixedNow.subtract(const Duration(seconds: 10)),
        expiresAt: fixedNow.add(const Duration(seconds: 35)),
      );
      final accepted = buildRecord(
        id: 'accepted_1',
        status: HelpRequestStatus.accepted,
        createdAt: fixedNow.subtract(const Duration(seconds: 15)),
        expiresAt: fixedNow.add(const Duration(seconds: 30)),
      );

      expect(isHelpRequestActiveOrRinging(activeConnected, now: fixedNow), isTrue);
      expect(canDeleteHelpCallHistoryEntry(activeConnected, now: fixedNow), isFalse);
      expect(isHelpRequestActiveOrRinging(blindApproved, now: fixedNow), isTrue);
      expect(isHelpRequestActiveOrRinging(ringingPending, now: fixedNow), isTrue);
      expect(isHelpRequestActiveOrRinging(accepted, now: fixedNow), isTrue);
    });

    test('allows deleting ended, cancelled, missed/timeout, declined, and expired pending records', () {
      final ended = buildRecord(id: 'ended_1', status: HelpRequestStatus.ended);
      final cancelled = buildRecord(id: 'cancelled_1', status: HelpRequestStatus.cancelled);
      final missed = buildRecord(id: 'missed_1', status: HelpRequestStatus.timeout);
      final declined = buildRecord(id: 'declined_1', status: HelpRequestStatus.declined);
      final expiredPending = buildRecord(
        id: 'expired_pending_1',
        status: HelpRequestStatus.pending,
        createdAt: fixedNow.subtract(const Duration(hours: 2)),
        expiresAt: fixedNow.subtract(const Duration(hours: 1, minutes: 59)),
      );

      expect(canDeleteHelpCallHistoryEntry(ended, now: fixedNow), isTrue);
      expect(canDeleteHelpCallHistoryEntry(cancelled, now: fixedNow), isTrue);
      expect(canDeleteHelpCallHistoryEntry(missed, now: fixedNow), isTrue);
      expect(canDeleteHelpCallHistoryEntry(declined, now: fixedNow), isTrue);
      expect(canDeleteHelpCallHistoryEntry(expiredPending, now: fixedNow), isTrue);
    });
  });

  group('FamilyHelpService single and bulk deletion', () {
    final service = FamilyHelpService.instance;

    tearDown(() {
      service.resetHistoryDeletionTesting();
    });

    test('blocks single deletion of active/ringing calls without calling backend', () async {
      var backendCalled = false;
      service.configureHistoryDeletionTesting(
        uid: 'blind_1',
        familyId: 'fam_1',
        deleteEntryHandler: (_) async {
          backendCalled = true;
        },
      );

      final activeCall = buildRecord(
        id: 'live_call',
        status: HelpRequestStatus.connected,
      );
      final ringingCall = buildRecord(
        id: 'ringing_call',
        status: HelpRequestStatus.pending,
        createdAt: fixedNow.subtract(const Duration(seconds: 5)),
        expiresAt: fixedNow.add(const Duration(seconds: 40)),
      );

      final r1 = await service.deleteHelpCallHistoryEntry(
        activeCall,
        nowOverride: fixedNow,
      );
      final r2 = await service.deleteHelpCallHistoryEntry(
        ringingCall,
        nowOverride: fixedNow,
      );

      expect(r1.outcome, HistoryDeleteOutcome.protectedActive);
      expect(r2.outcome, HistoryDeleteOutcome.protectedActive);
      expect(backendCalled, isFalse);
    });

    test('persists single deletion of finished entry and handles backend errors cleanly', () async {
      final deletedIds = <String>[];
      service.configureHistoryDeletionTesting(
        uid: 'blind_1',
        familyId: 'fam_1',
        deleteEntryHandler: (id) async {
          if (id == 'fail_id') throw Exception('network-down');
          deletedIds.add(id);
        },
      );

      final ended = buildRecord(id: 'ended_ok', status: HelpRequestStatus.ended);
      final ok = await service.deleteHelpCallHistoryEntry(
        ended,
        nowOverride: fixedNow,
      );
      expect(ok.isSuccess, isTrue);
      expect(deletedIds, <String>['ended_ok']);

      final failing = buildRecord(id: 'fail_id', status: HelpRequestStatus.cancelled);
      final fail = await service.deleteHelpCallHistoryEntry(
        failing,
        nowOverride: fixedNow,
      );
      expect(fail.outcome, HistoryDeleteOutcome.failed);
      expect(fail.message, contains('تعذر حذف'));
    });

    test('bulk clear deletes only non-active records and protects active/ringing calls', () async {
      List<String>? capturedDeletedIds;
      int? capturedSkipped;

      service.configureHistoryDeletionTesting(
        uid: 'blind_1',
        familyId: 'fam_1',
        clearHistoryHandler: ({
          required List<String> deletableIds,
          required int skippedActiveCount,
        }) async {
          capturedDeletedIds = deletableIds;
          capturedSkipped = skippedActiveCount;
          return ClearHistoryResult(
            deletedCount: deletableIds.length,
            skippedActiveCount: skippedActiveCount,
          );
        },
      );

      final records = <HelpRequestModel>[
        buildRecord(
          id: 'active_keep',
          status: HelpRequestStatus.connected,
        ),
        buildRecord(
          id: 'ringing_keep',
          status: HelpRequestStatus.pending,
          createdAt: fixedNow.subtract(const Duration(seconds: 5)),
          expiresAt: fixedNow.add(const Duration(seconds: 40)),
        ),
        buildRecord(id: 'ended_del', status: HelpRequestStatus.ended),
        buildRecord(id: 'cancelled_del', status: HelpRequestStatus.cancelled),
        buildRecord(id: 'missed_del', status: HelpRequestStatus.timeout),
      ];

      final res = await service.clearHelpCallHistory(
        records,
        nowOverride: fixedNow,
      );

      expect(res.isSuccess, isTrue);
      expect(res.deletedCount, 3);
      expect(res.skippedActiveCount, 2);
      expect(
        capturedDeletedIds,
        <String>['ended_del', 'cancelled_del', 'missed_del'],
      );
      expect(capturedSkipped, 2);
      expect(res.message, contains('الإبقاء على المكالمات الجارية'));
    });

    test('bulk clear refuses cleanly when only active/ringing calls exist', () async {
      var handlerCalled = false;
      service.configureHistoryDeletionTesting(
        uid: 'blind_1',
        familyId: 'fam_1',
        clearHistoryHandler: ({
          required List<String> deletableIds,
          required int skippedActiveCount,
        }) async {
          handlerCalled = true;
          return const ClearHistoryResult(deletedCount: 0, skippedActiveCount: 1);
        },
      );

      final onlyActive = <HelpRequestModel>[
        buildRecord(id: 'live_only', status: HelpRequestStatus.connected),
      ];

      final res = await service.clearHelpCallHistory(
        onlyActive,
        nowOverride: fixedNow,
      );

      expect(res.outcome, HistoryDeleteOutcome.protectedActive);
      expect(handlerCalled, isFalse);
    });
  });

  group('Widget tests: Help Call History Deletion UI & Accessibility', () {
    final service = FamilyHelpService.instance;

    tearDown(() {
      service.resetHistoryDeletionTesting();
    });

    testWidgets(
      'HelpCallHistoryScreen supports accessible single deletion with confirmation dialog, protects active calls, and works across all themes',
      (WidgetTester tester) async {
        for (final pref in AppThemePreference.values) {
          final streamCtrl =
              StreamController<List<HelpRequestModel>>.broadcast();
          final currentRecords = <HelpRequestModel>[
            buildRecord(
              id: 'active_call',
              status: HelpRequestStatus.connected,
              acceptedByName: 'منى',
              createdAt: DateTime(2026, 12, 5, 16, 55),
            ),
            buildRecord(
              id: 'ended_call',
              status: HelpRequestStatus.ended,
              acceptedByName: 'يوسف',
              createdAt: DateTime(2026, 12, 5, 16, 30),
            ),
          ];
          final deletedIds = <String>[];

          service.configureHistoryDeletionTesting(
            uid: 'blind_1',
            familyId: 'fam_1',
            deleteEntryHandler: (id) async {
              deletedIds.add(id);
              currentRecords.removeWhere((r) => r.requestId == id);
              streamCtrl.add(List<HelpRequestModel>.from(currentRecords));
            },
          );

          final semanticsHandle = tester.ensureSemantics();
          await tester.pumpWidget(
            MaterialApp(
              key: ValueKey<AppThemePreference>(pref),
              theme: AppTheme.forPreference(pref),
              home: Directionality(
                textDirection: TextDirection.rtl,
                child: HelpCallHistoryScreen(
                  key: ValueKey<AppThemePreference>(pref),
                  currentUidOverride: 'blind_1',
                  familyIdOverride: 'fam_1',
                  nowOverride: fixedNow,
                  historyStreamOverride: streamCtrl.stream,
                  memberNamesStreamOverride:
                      Stream<Map<String, String>>.value(const <String, String>{}),
                ),
              ),
            ),
          );

          streamCtrl.add(List<HelpRequestModel>.from(currentRecords));
          await tester.pumpAndSettle();

          // Only 1 delete icon (for ended_call); active_call MUST NOT have one!
          final deleteButtons = find.bySemanticsLabel('حذف السجل');
          expect(deleteButtons, findsOneWidget);
          expect(find.text('مسح السجل بالكامل'), findsOneWidget);

          // Tap delete -> confirm dialog appears -> tap "إلغاء" -> record stays!
          await tester.ensureVisible(deleteButtons);
          await tester.pumpAndSettle();
          await tester.tap(deleteButtons);
          await tester.pumpAndSettle();
          expect(
            find.text('هل أنت متأكد من حذف هذا السجل؟'),
            findsOneWidget,
            reason: 'Dialog should open for theme=$pref',
          );
          expect(find.text('حذف'), findsOneWidget);
          expect(find.text('إلغاء'), findsOneWidget);

          await tester.tap(find.text('إلغاء'));
          await tester.pumpAndSettle();
          expect(deletedIds, isEmpty);
          expect(find.text('يوسف'), findsOneWidget);

          // Tap delete again -> confirm "حذف" -> ended_call removed, active_call preserved!
          await tester.tap(find.bySemanticsLabel('حذف السجل'));
          await tester.pumpAndSettle();
          await tester.tap(find.text('حذف'));
          await tester.pumpAndSettle();

          expect(deletedIds, <String>['ended_call']);
          expect(find.text('يوسف'), findsNothing);
          expect(find.text('منى'), findsOneWidget);
          // With only active call remaining, neither single delete nor bulk clear is shown
          expect(find.bySemanticsLabel('حذف السجل'), findsNothing);
          expect(find.text('مسح السجل بالكامل'), findsNothing);

          semanticsHandle.dispose();
          await streamCtrl.close();
        }
      },
    );

    testWidgets(
      'HelpCallHistoryScreen supports bulk "مسح السجل بالكامل" with confirmation while preserving active call',
      (WidgetTester tester) async {
        final streamCtrl = StreamController<List<HelpRequestModel>>.broadcast();
        final currentRecords = <HelpRequestModel>[
          buildRecord(
            id: 'ringing_live',
            status: HelpRequestStatus.pending,
            acceptedByName: 'ليلى',
            createdAt: fixedNow.subtract(const Duration(seconds: 10)),
            expiresAt: fixedNow.add(const Duration(seconds: 35)),
          ),
          buildRecord(
            id: 'ended_1',
            status: HelpRequestStatus.ended,
            acceptedByName: 'أحمد',
            createdAt: DateTime(2026, 12, 4, 15, 0),
          ),
          buildRecord(
            id: 'cancelled_1',
            status: HelpRequestStatus.cancelled,
            acceptedByName: 'كريم',
            createdAt: DateTime(2026, 12, 3, 12, 0),
          ),
        ];

        List<String>? clearedIds;
        service.configureHistoryDeletionTesting(
          uid: 'blind_1',
          familyId: 'fam_1',
          clearHistoryHandler: ({
            required List<String> deletableIds,
            required int skippedActiveCount,
          }) async {
            clearedIds = deletableIds;
            currentRecords.removeWhere((r) => deletableIds.contains(r.requestId));
            streamCtrl.add(List<HelpRequestModel>.from(currentRecords));
            return ClearHistoryResult(
              deletedCount: deletableIds.length,
              skippedActiveCount: skippedActiveCount,
            );
          },
        );

        final semanticsHandle = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.highContrast,
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: HelpCallHistoryScreen(
                currentUidOverride: 'blind_1',
                familyIdOverride: 'fam_1',
                nowOverride: fixedNow,
                historyStreamOverride: streamCtrl.stream,
                memberNamesStreamOverride:
                    Stream<Map<String, String>>.value(const <String, String>{}),
              ),
            ),
          ),
        );

        streamCtrl.add(List<HelpRequestModel>.from(currentRecords));
        await tester.pumpAndSettle();

        final clearBtn = find.text('مسح السجل بالكامل');
        expect(clearBtn, findsOneWidget);

        await tester.tap(clearBtn);
        await tester.pumpAndSettle();

        expect(
          find.textContaining('هل أنت متأكد من مسح جميع سجلات مكالمات العون؟'),
          findsOneWidget,
        );
        await tester.tap(find.text('حذف'));
        await tester.pumpAndSettle();

        expect(clearedIds, <String>['ended_1', 'cancelled_1']);
        expect(find.text('أحمد'), findsNothing);
        expect(find.text('كريم'), findsNothing);
        // Active ringing call was protected and remains visible
        expect(find.text('قيد الانتظار'), findsOneWidget);

        semanticsHandle.dispose();
        await streamCtrl.close();
      },
    );

    testWidgets(
      'FamilyHelperDashboardScreen also exposes single delete and bulk clear for non-active history records',
      (WidgetTester tester) async {
        final historyCtrl = StreamController<List<HelpRequestModel>>.broadcast();
        final currentRecords = <HelpRequestModel>[
          buildRecord(
            id: 'helper_ended_1',
            status: HelpRequestStatus.ended,
            callerName: 'سالم',
            createdAt: DateTime(2026, 12, 5, 14, 0),
          ),
        ];
        final deletedIds = <String>[];

        service.configureHistoryDeletionTesting(
          uid: 'helper_1',
          familyId: 'fam_1',
          deleteEntryHandler: (id) async {
            deletedIds.add(id);
            currentRecords.removeWhere((r) => r.requestId == id);
            historyCtrl.add(List<HelpRequestModel>.from(currentRecords));
          },
        );

        final semanticsHandle = tester.ensureSemantics();
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.light,
            home: Directionality(
              textDirection: TextDirection.rtl,
              child: FamilyHelperDashboardScreen(
                familyIdOverride: 'fam_1',
                nowOverride: fixedNow,
                helpHistoryStreamOverride: historyCtrl.stream,
                sharedLocationsStreamOverride:
                    Stream<List<SharedLocationModel>>.value(
                  const <SharedLocationModel>[],
                ),
                memberNamesStreamOverride:
                    Stream<Map<String, String>>.value(const <String, String>{}),
              ),
            ),
          ),
        );

        historyCtrl.add(List<HelpRequestModel>.from(currentRecords));
        await tester.pumpAndSettle();

        final clearBtn = find.text('مسح السجل بالكامل');
        await tester.scrollUntilVisible(clearBtn, 200);
        expect(clearBtn, findsOneWidget);

        final deleteBtn = find.bySemanticsLabel('حذف السجل');
        await tester.scrollUntilVisible(deleteBtn, 200);
        expect(deleteBtn, findsOneWidget);

        await tester.tap(deleteBtn);
        await tester.pumpAndSettle();
        expect(find.text('هل أنت متأكد من حذف هذا السجل؟'), findsOneWidget);

        await tester.tap(find.text('حذف'));
        await tester.pumpAndSettle();

        expect(deletedIds, <String>['helper_ended_1']);
        expect(find.text('سالم'), findsNothing);

        semanticsHandle.dispose();
        await historyCtrl.close();
      },
    );
  });
}
