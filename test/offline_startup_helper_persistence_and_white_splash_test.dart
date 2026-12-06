import 'dart:async';
import 'dart:io';

import 'package:arabic_visual_assistant/core/app_contracts.dart';
import 'package:arabic_visual_assistant/core/services/app_settings.dart';
import 'package:arabic_visual_assistant/core/services/family_help_service.dart';
import 'package:arabic_visual_assistant/core/widgets/accessible_widgets.dart';
import 'package:arabic_visual_assistant/features/family/data/family_remote_repository.dart';
import 'package:arabic_visual_assistant/features/family/presentation/family_circle_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/family_helper_dashboard_screen.dart';
import 'package:arabic_visual_assistant/features/home/presentation/home_screen.dart';
import 'package:arabic_visual_assistant/features/splash/presentation/splash_screen.dart';
import 'package:arabic_visual_assistant/main.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final familyService = FamilyHelpService.instance;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    familyService.resetGlobalIncomingCallTesting();
    familyService.resetHelperPersistenceTesting();
    familyService.resetMemoryStateForRestartTesting();
  });

  tearDown(() async {
    familyService.resetGlobalIncomingCallTesting();
    familyService.resetHelperPersistenceTesting();
    familyService.resetMemoryStateForRestartTesting();
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await AppSettings.instance.load();
  });

  group('Bug 1 Fix: Family Helper persistence across navigation & offline restarts',
      () {
    test(
      'persists role, familyId, displayName, isAvailable, and linkedFamilyName to SharedPreferences + Firestore and survives offline/partial reloads',
      () async {
        final persistedCloudProfiles = <Map<String, dynamic>>[];
        final requestsController =
            StreamController<List<HelpRequestModel>>.broadcast();

        familyService.configureGlobalIncomingCallTesting(
          uid: 'helper_uid_77',
          familyId: null,
          isAvailable: true,
          incomingRequestsStream: (_) => requestsController.stream,
        );
        familyService.configureHelperPersistenceTesting(
          uid: 'helper_uid_77',
          joinFamilyByCode: (code, uid, {displayName}) async {
            expect(code, 'BSR777');
            return const JoinFamilyResult(
              outcome: JoinFamilyOutcome.success,
              familyId: 'fam_blind_owner_77',
              memberName: 'والدي أحمد',
              members: <CloudFamilyMember>[
                CloudFamilyMember(
                  uid: 'blind_owner_77',
                  displayName: 'والدي أحمد',
                  role: 'blind',
                ),
              ],
            );
          },
          persistHelperProfile: ({
            required String uid,
            required String role,
            String? familyId,
            String? displayName,
            bool? isAvailable,
            String? linkedFamilyName,
          }) async {
            persistedCloudProfiles.add(<String, dynamic>{
              'uid': uid,
              'role': role,
              'familyId': familyId,
              'displayName': displayName,
              'isAvailable': isAvailable,
              'linkedFamilyName': linkedFamilyName,
            });
          },
        );

        await familyService.setHelperName('خالد المرافق');
        final joinResult = await familyService.joinWithCodeDetailed('bsr-777');

        expect(joinResult.isSuccess, isTrue);
        expect(familyService.isLinkedFamilyHelper, isTrue);
        expect(familyService.userRole, 'family_helper');
        expect(familyService.familyId, 'fam_blind_owner_77');
        expect(familyService.linkedFamilyName, 'والدي أحمد');
        expect(familyService.helperName, 'خالد المرافق');
        expect(familyService.isAvailable, isTrue);
        expect(familyService.isGlobalIncomingCallListenerActive, isTrue);

        // Toggle availability OFF and back ON to confirm SharedPreferences persistence
        await familyService.setAvailability(false);
        expect(familyService.isAvailable, isFalse);
        await familyService.setAvailability(true);
        expect(familyService.isAvailable, isTrue);

        // Firestore merge profile writes recorded role='family_helper' & active familyId
        expect(
          persistedCloudProfiles.any(
            (p) =>
                p['role'] == 'family_helper' &&
                p['familyId'] == 'fam_blind_owner_77' &&
                p['displayName'] == 'خالد المرافق',
          ),
          isTrue,
        );

        // Simulate full app restart (wipe in-memory state ONLY; SharedPreferences stays)
        familyService.resetMemoryStateForRestartTesting();
        expect(familyService.isLinkedFamilyHelper, isFalse);
        expect(familyService.familyId, isNull);

        // 1) Offline cold reload hydrates complete helper state immediately from SharedPreferences
        await familyService.loadLocalOnly();
        expect(familyService.isLinkedFamilyHelper, isTrue);
        expect(familyService.userRole, 'family_helper');
        expect(familyService.familyId, 'fam_blind_owner_77');
        expect(familyService.joinedCode, 'BSR777');
        expect(familyService.helperName, 'خالد المرافق');
        expect(familyService.linkedFamilyName, 'والدي أحمد');
        expect(familyService.isAvailable, isTrue);
        expect(familyService.cloudMembers, hasLength(1));

        // 2) Partial or null Firestore document NEVER wipes saved helper link/role
        familyService.configureHelperPersistenceTesting(
          uid: 'helper_uid_77',
          persistHelperProfile: ({
            required String uid,
            required String role,
            String? familyId,
            String? displayName,
            bool? isAvailable,
            String? linkedFamilyName,
          }) async {},
          getUserProfile: (_) async => <String, dynamic>{
            'role': 'blind', // stale/partial doc must NOT downgrade family_helper!
            'activeFamilyId': '',
          },
          getUserFamilyId: (_, {preferJoinedFamily = false}) async {
            expect(preferJoinedFamily, isTrue);
            return null;
          },
        );
        await familyService.syncWithCloud(uid: 'helper_uid_77');
        expect(familyService.isLinkedFamilyHelper, isTrue);
        expect(familyService.userRole, 'family_helper');
        expect(familyService.familyId, 'fam_blind_owner_77');

        // 3) Offline network exception during cloud sync also preserves local helper state
        familyService.configureHelperPersistenceTesting(
          uid: 'helper_uid_77',
          persistHelperProfile: ({
            required String uid,
            required String role,
            String? familyId,
            String? displayName,
            bool? isAvailable,
            String? linkedFamilyName,
          }) async {
            throw Exception('offline-no-network');
          },
          getUserProfile: (_) async => throw Exception('offline-no-network'),
        );
        await familyService.syncWithCloud(uid: 'helper_uid_77');
        expect(familyService.isLinkedFamilyHelper, isTrue);
        expect(familyService.familyId, 'fam_blind_owner_77');

        await requestsController.close();
      },
    );

    testWidgets(
      'navigating from FamilyHelperDashboardScreen back to HomeScreen and revisiting FamilyCircleScreen keeps helper link & global listener alive',
      (WidgetTester tester) async {
        final requestsController =
            StreamController<List<HelpRequestModel>>.broadcast();

        SharedPreferences.setMockInitialValues(<String, Object>{
          'family_user_role': 'family_helper',
          'family_active_id': 'fam_persist_nav_1',
          'family_joined_code': 'NAV123',
          'family_helper_name': 'سارة',
          'family_helper_is_available': true,
          'family_linked_owner_name': 'عمي سعيد',
        });

        await familyService.loadLocalOnly();
        familyService.configureGlobalIncomingCallTesting(
          uid: 'helper_nav_1',
          familyId: 'fam_persist_nav_1',
          isAvailable: true,
          incomingRequestsStream: (_) => requestsController.stream,
        );

        await tester.pumpWidget(const ShiraaApp(showSplash: false));
        await tester.pump();

        // HomeScreen displays linked helper quick-access banner with preserved state
        expect(find.byKey(HomeScreen.linkedHelperBannerKey), findsOneWidget);
        expect(find.text('لوحة فرد العائلة'), findsOneWidget);
        expect(find.text('متاح لمساعدة عمي سعيد'), findsOneWidget);

        // Navigate to FamilyHelperDashboardScreen then pop back to HomeScreen
        ShiraaApp.navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => FamilyHelperDashboardScreen(
              familyIdOverride: 'fam_persist_nav_1',
              helpHistoryStreamOverride: requestsController.stream,
              sharedLocationsStreamOverride:
                  Stream<List<SharedLocationModel>>.value(
                const <SharedLocationModel>[],
              ),
              memberNamesStreamOverride:
                  Stream<Map<String, String>>.value(const <String, String>{}),
              nowOverride: DateTime(2026, 12, 6, 16, 0),
            ),
          ),
        );
        await tester.pump();
        requestsController.add(const <HelpRequestModel>[]);
        await tester.pumpAndSettle();
        expect(find.text('متاح للمساعدة'), findsOneWidget);

        // Pop back to HomeScreen -> FamilyHelperDashboardScreen.dispose() MUST NOT clear state!
        ShiraaApp.navigatorKey.currentState!.pop();
        await tester.pumpAndSettle();

        expect(familyService.isLinkedFamilyHelper, isTrue);
        expect(familyService.familyId, 'fam_persist_nav_1');
        expect(familyService.userRole, 'family_helper');
        expect(familyService.isGlobalIncomingCallListenerActive, isTrue);
        expect(find.byKey(HomeScreen.linkedHelperBannerKey), findsOneWidget);

        // Revisit FamilyCircleScreen -> MUST NOT overwrite helper's familyId!
        await tester.tap(find.text('اطلب مساعدة العائلة'));
        await tester.pumpAndSettle();
        expect(find.byType(FamilyCircleScreen), findsOneWidget);
        expect(familyService.isLinkedFamilyHelper, isTrue);
        expect(familyService.familyId, 'fam_persist_nav_1');

        await requestsController.close();
      },
    );
  });

  group('Bug 2 Fix: Crash-free non-blocking offline cold startup', () {
    test(
      'initializeCloudServicesInBackground completes cleanly without throwing when Firebase, Auth, FCM, and Render all fail offline',
      () async {
        var firebaseAttempted = false;
        var fcmAttempted = false;
        var syncAttempted = false;
        var warmUpAttempted = false;

        await expectLater(
          initializeCloudServicesInBackground(
            firebaseInitializer: () async {
              firebaseAttempted = true;
              throw Exception('no-internet-firebase');
            },
            authUidResolver: () async => throw Exception('offline-auth'),
            fcmInitializer: (_) async {
              fcmAttempted = true;
              throw Exception('offline-fcm');
            },
            familyCloudSyncer: (_) async {
              syncAttempted = true;
              throw Exception('offline-firestore');
            },
            pushServerWarmer: () async {
              warmUpAttempted = true;
              throw Exception('offline-render');
            },
          ),
          completes,
        );

        expect(firebaseAttempted, isTrue);
        expect(fcmAttempted, isTrue);
        expect(syncAttempted, isTrue);
        expect(warmUpAttempted, isTrue);
      },
    );

    test(
      'initializeCloudServicesInBackground enables Firestore offline persistence and preserves local helper link when anonymous auth fails offline',
      () async {
        var persistenceEnabledCalled = false;
        var bgRegistered = false;

        SharedPreferences.setMockInitialValues(<String, Object>{
          'family_user_role': 'family_helper',
          'family_active_id': 'fam_offline_ok',
          'family_helper_is_available': true,
        });
        await familyService.loadLocalOnly();

        await expectLater(
          initializeCloudServicesInBackground(
            firebaseInitializer: () async {},
            firestorePersistenceConfigurer: () async {
              persistenceEnabledCalled = true;
            },
            backgroundMessageRegistrar: () async {
              bgRegistered = true;
            },
            authUidResolver: () async =>
                throw TimeoutException('airplane-mode-auth-timeout'),
            fcmInitializer: (_) async {},
            familyCloudSyncer: (_) async {},
            pushServerWarmer: () async {},
          ),
          completes,
        );

        expect(persistenceEnabledCalled, isTrue);
        expect(bgRegistered, isTrue);
        expect(familyService.isLinkedFamilyHelper, isTrue);
        expect(familyService.familyId, 'fam_offline_ok');
      },
    );
  });

  group('Requirement 3: Pure white SplashScreen & Official Light default theme',
      () {
    test(
      'AppSettings defaults to Official Light theme on fresh install while preserving Dark and High Contrast switching',
      () async {
        SharedPreferences.setMockInitialValues(<String, Object>{});
        await AppSettings.instance.load();

        expect(AppSettings.instance.themePreference, AppThemePreference.light);
        expect(AppSettings.instance.isLightTheme, isTrue);
        expect(AppSettings.instance.isDarkTheme, isFalse);
        expect(AppSettings.instance.isHighContrast, isFalse);

        // Switching to Dark and High Contrast still works and persists
        await AppSettings.instance.setThemePreference(AppThemePreference.dark);
        expect(AppSettings.instance.isDarkTheme, isTrue);

        await AppSettings.instance.setHighContrast(true);
        expect(AppSettings.instance.isHighContrast, isTrue);

        // Disabling High Contrast returns to previous base theme (dark)
        await AppSettings.instance.setHighContrast(false);
        expect(AppSettings.instance.isDarkTheme, isTrue);
      },
    );

    testWidgets(
      'SplashScreen renders pure white #FFFFFF background, SystemUiOverlayStyle.dark, logo, and dark navy #091929 بصيرة + مساعدك الذكي',
      (WidgetTester tester) async {
        // Even if user chose Dark theme for the rest of the app, SplashScreen stays pure white #FFFFFF
        await AppSettings.instance.setThemePreference(AppThemePreference.dark);

        await tester.pumpWidget(const ShiraaApp(showSplash: true));
        await tester.pump();

        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(scaffold.backgroundColor, const Color(0xFFFFFFFF));

        final annotated = tester.widgetList<AnnotatedRegion<SystemUiOverlayStyle>>(
          find.byType(AnnotatedRegion<SystemUiOverlayStyle>),
        );
        expect(
          annotated.any(
            (r) =>
                r.value.statusBarColor == const Color(0xFFFFFFFF) &&
                r.value.statusBarIconBrightness == Brightness.dark,
          ),
          isTrue,
        );

        expect(find.byType(BasiraLogoMark), findsOneWidget);

        final titleText = tester.widget<Text>(find.text('بصيرة'));
        expect(titleText.style?.color, const Color(0xFF091929));
        expect(titleText.style?.fontWeight, FontWeight.w900);

        final subtitleText = tester.widget<Text>(find.text('مساعدك الذكي'));
        expect(subtitleText.style?.color, const Color(0xFF091929));

        // Verify duration is in 600-750ms and transitions smoothly to HomeScreen
        expect(
          SplashScreen.defaultSplashDuration.inMilliseconds,
          inInclusiveRange(600, 750),
        );
        await tester.pump(const Duration(milliseconds: 660));
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        expect(find.byType(HomeScreen), findsOneWidget);
      },
    );

    test(
      'Android native launch resources use pure white #FFFFFF and light status bars across light, night, and API 31+ configs',
      () {
        for (final path in const <String>[
          'android/app/src/main/res/values/colors.xml',
          'android/app/src/main/res/values-night/colors.xml',
        ]) {
          final xml = File(path).readAsStringSync();
          expect(
            xml,
            contains('<color name="splash_background">#FFFFFF</color>'),
            reason: '$path must define pure white splash_background',
          );
        }

        for (final path in const <String>[
          'android/app/src/main/res/values/styles.xml',
          'android/app/src/main/res/values-night/styles.xml',
          'android/app/src/main/res/values-v31/styles.xml',
          'android/app/src/main/res/values-night-v31/styles.xml',
        ]) {
          final xml = File(path).readAsStringSync();
          expect(xml, contains('Theme.Light.NoTitleBar'), reason: path);
          expect(
            xml,
            contains('<item name="android:windowLightStatusBar">true</item>'),
            reason: path,
          );
          expect(xml, isNot(contains('#091929')), reason: path);
        }

        for (final path in const <String>[
          'android/app/src/main/res/values-v31/styles.xml',
          'android/app/src/main/res/values-night-v31/styles.xml',
        ]) {
          final xml = File(path).readAsStringSync();
          expect(
            xml,
            contains(
              '<item name="android:windowSplashScreenBackground">@color/splash_background</item>',
            ),
            reason: path,
          );
          expect(
            xml,
            contains('<item name="android:windowLightNavigationBar">true</item>'),
            reason: path,
          );
        }

        for (final path in const <String>[
          'android/app/src/main/res/drawable/launch_background.xml',
          'android/app/src/main/res/drawable-v21/launch_background.xml',
          'android/app/src/main/res/drawable-night/launch_background.xml',
          'android/app/src/main/res/drawable-night-v21/launch_background.xml',
        ]) {
          final xml = File(path).readAsStringSync();
          expect(
            xml,
            contains('<item android:drawable="@color/splash_background" />'),
            reason: path,
          );
          expect(
            xml,
            contains('@drawable/basira_splash_logo'),
            reason: path,
          );
        }
      },
    );
  });
}
