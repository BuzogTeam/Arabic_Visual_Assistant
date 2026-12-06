import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:arabic_visual_assistant/core/app_contracts.dart';
import 'package:arabic_visual_assistant/core/services/camera_helper.dart';
import 'package:arabic_visual_assistant/core/services/family_help_service.dart';
import 'package:arabic_visual_assistant/core/services/offline_voice_command_service.dart';
import 'package:arabic_visual_assistant/core/services/tts_haptic_service.dart';
import 'package:arabic_visual_assistant/core/widgets/accessible_widgets.dart';
import 'package:arabic_visual_assistant/core/widgets/voice_command_scope.dart';
import 'package:arabic_visual_assistant/features/cloud_ai/presentation/cloud_ask_screen.dart';
import 'package:arabic_visual_assistant/features/family/data/services/fcm_call_notification_service.dart';
import 'package:arabic_visual_assistant/features/family/data/services/live_help_call_service.dart';
import 'package:arabic_visual_assistant/features/family/presentation/blind_active_call_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/family_circle_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/family_helper_dashboard_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/helper_live_video_screen.dart';
import 'package:arabic_visual_assistant/features/vision/presentation/live_vision_screen.dart';
import 'package:arabic_visual_assistant/services/stt_service.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _FakeCameraController implements CameraController {
  _FakeCameraController();

  final List<FlashMode> flashModesSet = <FlashMode>[];
  bool disposed = false;

  @override
  CameraValue get value => const CameraValue.uninitialized(
        CameraDescription(
          name: 'back',
          lensDirection: CameraLensDirection.back,
          sensorOrientation: 90,
        ),
      ).copyWith(isInitialized: true, previewSize: const Size(1280, 720));

  @override
  Future<void> setFlashMode(FlashMode mode) async {
    flashModesSet.add(mode);
  }

  @override
  Future<void> pausePreview() async {}

  @override
  Future<void> resumePreview() async {}

  @override
  Future<void> stopImageStream() async {}

  @override
  Future<void> dispose() async {
    disposed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeRtcEngine implements RtcEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

HelpRequestModel _buildSampleCallRequest() {
  final now = DateTime(2026, 12, 6, 12, 0);
  return HelpRequestModel(
    requestId: 'req_perm_guard_1',
    blindUserId: 'blind_1',
    familyId: 'fam_1',
    status: HelpRequestStatus.blindApproved,
    agoraChannelId: 'channel_perm_guard_1',
    isFaceBlurEnabled: false,
    createdAt: now,
    expiresAt: now.add(const Duration(minutes: 2)),
    acceptedByUserId: 'helper_1',
    acceptedByName: 'أحمد',
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    for (final channelName in const <String>[
      'xyz.luan/audioplayers.global',
      'xyz.luan/audioplayers',
    ]) {
      messenger.setMockMethodCallHandler(
        MethodChannel(channelName),
        (_) async => null,
      );
    }
  });

  tearDown(() {
    OfflineVoiceCommandService.instance.resetPermissionTesting();
    FamilyHelpService.instance.resetLocationTesting();
    FamilyHelpService.instance.setCallServiceForTesting(null);
  });

  group('CameraHelper permission exception detection', () {
    test('detects CameraException permission errors accurately', () {
      expect(
        CameraHelper.isPermissionCameraException(
          CameraException('CameraAccessDenied', 'User denied camera access'),
        ),
        isTrue,
      );
      expect(
        CameraHelper.isPermissionCameraException(
          CameraException(
            'CameraAccessDeniedWithoutPrompt',
            'Permission permanently denied',
          ),
        ),
        isTrue,
      );
      expect(
        CameraHelper.isPermissionCameraException(
          CameraException('CameraAccessRestricted', 'Restricted by OS'),
        ),
        isTrue,
      );
      expect(
        CameraHelper.isPermissionCameraException(
          CameraException('cameraError', 'Hardware busy'),
        ),
        isFalse,
      );
    });
  });

  group('Camera Permission Guard — Local Edge AI (LiveVisionScreen)', () {
    test(
      'stops Edge AI completely with zero mock detections on denied camera permission',
      () async {
        var cameraOpenCalls = 0;
        final vm = LiveVisionViewModel(
          permissionRequester: () async => CameraPermissionOutcome.denied,
          permissionStatusChecker: () async => CameraPermissionOutcome.denied,
          cameraOpener: () async {
            cameraOpenCalls++;
            return const CameraOpenResult();
          },
        );

        await vm.init(autoStart: true);
        expect(vm.cameraPermissionDenied, isTrue);
        expect(vm.cameraPermissionPermanentlyDenied, isFalse);
        expect(vm.scanning, isFalse);
        expect(vm.detections, isEmpty);
        expect(vm.lastWasMock, isFalse);
        expect(cameraOpenCalls, 0);
        expect(
          vm.statusText,
          LiveVisionViewModel.cameraPermissionDeniedSubtitle,
        );
        expect(
          TtsHapticService.instance.lastSpoken,
          contains('يرجى تفعيل إذن الكاميرا لبدء استكشاف المحيط.'),
        );

        // Even after waiting past old mock timer interval and trying startScan(),
        // zero fake objects are ever produced or scanned.
        await Future<void>.delayed(const Duration(milliseconds: 500));
        await vm.startScan();
        expect(vm.scanning, isFalse);
        expect(vm.detections, isEmpty);
        expect(vm.lastWasMock, isFalse);
        expect(cameraOpenCalls, 0);

        vm.dispose();
      },
    );

    test(
      'handles permission CameraException without mock fallback and recovers on resume',
      () async {
        var currentPerm = CameraPermissionOutcome.granted;
        var openShouldFailPerm = true;
        var settingsOpened = 0;
        final fakeCam = _FakeCameraController();

        final vm = LiveVisionViewModel(
          permissionRequester: () async => currentPerm,
          permissionStatusChecker: () async => currentPerm,
          cameraOpener: () async {
            if (openShouldFailPerm) {
              return CameraOpenResult(
                permissionDenied: true,
                error: CameraException('CameraAccessDenied', 'Denied'),
              );
            }
            return CameraOpenResult(controller: fakeCam);
          },
          settingsOpener: () async {
            settingsOpened++;
            return true;
          },
        );

        await vm.init(autoStart: false);
        expect(vm.cameraPermissionDenied, isTrue);
        expect(vm.scanning, isFalse);
        expect(vm.detections, isEmpty);

        // Permanent denial opens App Settings when button is tapped.
        currentPerm = CameraPermissionOutcome.permanentlyDenied;
        await vm.requestPermissionOrOpenSettings();
        expect(vm.cameraPermissionPermanentlyDenied, isTrue);
        expect(settingsOpened, 1);

        // User enables permission in Android Settings -> onAppResumed recovers cleanly.
        currentPerm = CameraPermissionOutcome.granted;
        openShouldFailPerm = false;
        await vm.onAppResumed();
        expect(vm.cameraPermissionDenied, isFalse);
        expect(vm.cameraReady, isTrue);

        vm.dispose();
      },
    );

    testWidgets(
      'displays clear top status badge and accessible preview prompt across Light, Dark, and High Contrast themes',
      (WidgetTester tester) async {
        for (final pref in AppThemePreference.values) {
          var requestCount = 0;
          final vm = LiveVisionViewModel(
            permissionRequester: () async {
              requestCount++;
              return CameraPermissionOutcome.denied;
            },
            permissionStatusChecker: () async => CameraPermissionOutcome.denied,
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.forPreference(pref),
              home: LiveVisionScreen(autoStartScan: false, viewModel: vm),
            ),
          );
          await tester.pumpAndSettle();

          final previewFinder = find.byKey(LiveVisionScreen.previewContainerKey);
          expect(previewFinder, findsOneWidget);

          // Top status pill is outside preview and shows 'إذن الكاميرا مطلوب'
          expect(find.byType(AiBadge), findsOneWidget);
          expect(find.text('إذن الكاميرا مطلوب'), findsOneWidget);
          expect(
            find.descendant(of: previewFinder, matching: find.byType(AiBadge)),
            findsNothing,
          );
          expect(
            find.descendant(
              of: previewFinder,
              matching: find.byType(Positioned),
            ),
            findsNothing,
          );

          // Inside preview: icon, title, subtitle, and accessible action button
          expect(
            find.descendant(
              of: previewFinder,
              matching: find.byIcon(Icons.no_photography_rounded),
            ),
            findsOneWidget,
          );
          expect(find.text('إذن الكاميرا غير مفعّل'), findsOneWidget);
          expect(
            find.text('يرجى تفعيل إذن الكاميرا لبدء استكشاف المحيط.'),
            findsWidgets,
          );
          final enableButtonFinder = find.descendant(
            of: previewFinder,
            matching: find.text('تفعيل إذن الكاميرا'),
          );
          expect(enableButtonFinder, findsOneWidget);

          // Tap button re-requests permission cleanly
          final beforeTap = requestCount;
          await tester.tap(enableButtonFinder);
          await tester.pump();
          expect(requestCount, greaterThan(beforeTap));
          expect(vm.scanning, isFalse);
          expect(vm.detections, isEmpty);

          await tester.pumpWidget(const SizedBox.shrink());
          vm.dispose();
        }
      },
    );
  });

  group('Camera Permission Guard — Cloud AI (CloudAskScreen)', () {
    testWidgets(
      'shows clear permission prompt across all themes while keeping gallery image import functional',
      (WidgetTester tester) async {
        for (final pref in AppThemePreference.values) {
          var settingsOpened = 0;
          final vm = CloudAskViewModel(
            detailedPermissionRequester: () async =>
                CameraPermissionOutcome.permanentlyDenied,
            permissionStatusChecker: () async =>
                CameraPermissionOutcome.permanentlyDenied,
            settingsOpener: () async {
              settingsOpened++;
              return true;
            },
          );

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.forPreference(pref),
              home: CloudAskScreen(viewModel: vm),
            ),
          );
          await tester.pumpAndSettle();

          final previewFinder = find.byKey(CloudAskScreen.previewContainerKey);
          expect(previewFinder, findsOneWidget);
          expect(find.text('إذن الكاميرا مطلوب'), findsOneWidget);
          expect(find.text('إذن الكاميرا غير مفعّل'), findsOneWidget);
          expect(
            find.text('يرجى تفعيل إذن الكاميرا لاستخدام المساعد الذكي.'),
            findsOneWidget,
          );
          expect(
            find.descendant(
              of: previewFinder,
              matching: find.byType(Positioned),
            ),
            findsNothing,
          );

          // Tapping button opens settings when permanently denied
          final enableBtn = find.text('تفعيل إذن الكاميرا');
          expect(enableBtn, findsOneWidget);
          await tester.tap(enableBtn);
          await tester.pump();
          expect(settingsOpened, 1);

          // Gallery import remains fully functional even without camera permission
          vm.setSelectedImageForTesting(_kSamplePngBytes);
          await tester.pump();
          expect(
            find.descendant(of: previewFinder, matching: find.byType(Image)),
            findsOneWidget,
          );
          expect(find.text('صورة مختارة جاهزة للتحليل'), findsOneWidget);

          await tester.pumpWidget(const SizedBox.shrink());
          vm.dispose();
        }
      },
    );

    test('blocks cloud analysis on denied camera when no gallery image is chosen',
        () async {
      final vm = CloudAskViewModel(
        detailedPermissionRequester: () async => CameraPermissionOutcome.denied,
      );
      await vm.init();
      expect(vm.cameraPermissionDenied, isTrue);

      await vm.describeScene();
      expect(vm.busy, isFalse);
      expect(vm.answer, isEmpty);
      expect(
        vm.status,
        contains('يرجى تفعيل إذن الكاميرا لاستخدام المساعد الذكي.'),
      );

      vm.dispose();
    });

    test('recovers camera with FlashMode.auto on resume once permission is granted',
        () async {
      var perm = CameraPermissionOutcome.denied;
      final fakeCam = _FakeCameraController();
      final flashModes = <FlashMode>[];

      final vm = CloudAskViewModel(
        detailedPermissionRequester: () async => perm,
        permissionStatusChecker: () async => perm,
        detailedCameraOpener: () async => CameraOpenResult(controller: fakeCam),
        flashModeSetter: (controller, mode) async {
          flashModes.add(mode);
          return true;
        },
      );

      await vm.init();
      expect(vm.cameraPermissionDenied, isTrue);

      perm = CameraPermissionOutcome.granted;
      await vm.onAppResumed();
      expect(vm.cameraPermissionDenied, isFalse);
      expect(vm.cameraReady, isTrue);
      expect(vm.flashMode, FlashMode.auto);
      expect(flashModes, contains(FlashMode.auto));

      vm.dispose();
    });
  });

  group('Microphone Permission Guard — Voice Commands & STT', () {
    test('SttService detects permission error strings cleanly', () {
      expect(SttService.isPermissionError('error_permission'), isTrue);
      expect(
        SttService.isPermissionError('insufficient_permissions'),
        isTrue,
      );
      expect(SttService.isPermissionError('error_no_match'), isFalse);
    });

    test(
      'OfflineVoiceCommandService never hangs in listening state on denied mic and recovers on resume',
      () async {
        final voice = OfflineVoiceCommandService.instance;
        var currentPerm = MicPermissionOutcome.denied;
        var settingsOpened = 0;

        voice.configurePermissionTesting(
          permissionRequester: () async => currentPerm,
          permissionStatusChecker: () async => currentPerm,
          settingsOpener: () async {
            settingsOpened++;
            return true;
          },
        );

        await voice.activate();
        expect(voice.state, VoiceUiState.idle);
        expect(voice.isBusy, isFalse);
        expect(voice.microphonePermissionDenied, isTrue);
        expect(
          voice.statusHint,
          OfflineVoiceCommandService.micPermissionDeniedMessage,
        );
        expect(
          TtsHapticService.instance.lastSpoken,
          OfflineVoiceCommandService.micPermissionDeniedMessage,
        );

        // Permanently denied opens settings on action button tap
        currentPerm = MicPermissionOutcome.permanentlyDenied;
        await voice.requestMicrophonePermissionOrOpenSettings();
        expect(voice.microphonePermissionPermanentlyDenied, isTrue);
        expect(settingsOpened, 1);

        // Resume after user grants mic permission clears denied state
        currentPerm = MicPermissionOutcome.granted;
        await voice.refreshMicrophonePermissionOnResume();
        expect(voice.microphonePermissionDenied, isFalse);
        expect(voice.microphonePermissionPermanentlyDenied, isFalse);
      },
    );

    testWidgets(
      'VoiceCommandScope shows actionable microphone permission prompt across all themes',
      (WidgetTester tester) async {
        final voice = OfflineVoiceCommandService.instance;
        var settingsOpened = 0;
        voice.configurePermissionTesting(
          permissionRequester: () async =>
              MicPermissionOutcome.permanentlyDenied,
          permissionStatusChecker: () async =>
              MicPermissionOutcome.permanentlyDenied,
          settingsOpener: () async {
            settingsOpened++;
            return true;
          },
        );
        await tester.runAsync(() => voice.activate());

        for (final pref in AppThemePreference.values) {
          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.forPreference(pref),
              home: const VoiceCommandScope(
                child: Scaffold(body: Center(child: Text('محتوى'))),
              ),
            ),
          );
          await tester.pump();

          expect(find.byIcon(Icons.mic_off_rounded), findsWidgets);
          expect(find.text('تفعيل إذن الميكروفون'), findsOneWidget);

          final before = settingsOpened;
          await tester.tap(find.text('تفعيل إذن الميكروفون'));
          await tester.pump(const Duration(milliseconds: 200));
          expect(settingsOpened, before + 1);
        }
        await tester.pump(const Duration(milliseconds: 250));
      },
    );
  });

  group('Agora Call Permission Guard — Blind & Helper Screens', () {
    test(
      'LiveHelpCallService fails cleanly without instantiating Agora engine when permissions are denied',
      () async {
        var engineFactoryCalls = 0;
        final service = LiveHelpCallService(
          engineFactory: () {
            engineFactoryCalls++;
            return _FakeRtcEngine();
          },
          permissionChecker: ({required bool requireCamera}) async => false,
          beforeJoinAudioCleanup: () async {},
          wakelockHandler: (_) async {},
        );

        await service.joinAsBlindUser(
          channelId: 'ch_denied',
          appId: 'app_id_test',
          alreadyApproved: true,
        );
        expect(service.currentState, CallConnectionState.failed);
        expect(service.lastFailureKind, CallFailureKind.permissionDenied);
        expect(service.isPermissionDenied, isTrue);
        expect(engineFactoryCalls, 0);

        await service.joinAsFamilyHelper(
          channelId: 'ch_denied_2',
          appId: 'app_id_test',
        );
        expect(service.currentState, CallConnectionState.failed);
        expect(service.isPermissionDenied, isTrue);
        expect(engineFactoryCalls, 0);

        service.dispose();
      },
    );

    testWidgets(
      'BlindActiveCallScreen renders clear permission prompt and تفعيل الأذونات across all themes',
      (WidgetTester tester) async {
        for (final pref in AppThemePreference.values) {
          final callService = LiveHelpCallService(
            engineFactory: () => _FakeRtcEngine(),
            permissionChecker: ({required bool requireCamera}) async => false,
            beforeJoinAudioCleanup: () async {},
            wakelockHandler: (_) async {},
          );
          await callService.joinAsBlindUser(
            channelId: 'ch_perm_ui',
            appId: 'app_id_test',
            alreadyApproved: true,
          );
          FamilyHelpService.instance.setCallServiceForTesting(callService);

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.forPreference(pref),
              home: BlindActiveCallScreen(request: _buildSampleCallRequest()),
            ),
          );
          await tester.pump();

          expect(find.text('الأذونات المطلوبة غير مفعّلة'), findsOneWidget);
          expect(
            find.text('أذونات الكاميرا والميكروفون غير مفعّلة'),
            findsOneWidget,
          );
          expect(find.text('تفعيل الأذونات'), findsOneWidget);

          await tester.pumpWidget(const SizedBox.shrink());
          FamilyHelpService.instance.setCallServiceForTesting(null);
          callService.dispose();
        }
      },
    );

    testWidgets(
      'HelperLiveVideoScreen renders تفعيل الأذونات on denied microphone permission',
      (WidgetTester tester) async {
        final callService = LiveHelpCallService(
          engineFactory: () => _FakeRtcEngine(),
          permissionChecker: ({required bool requireCamera}) async => false,
          beforeJoinAudioCleanup: () async {},
          wakelockHandler: (_) async {},
        );
        await callService.joinAsFamilyHelper(
          channelId: 'ch_helper_perm',
          appId: 'app_id_test',
        );
        FamilyHelpService.instance.setCallServiceForTesting(callService);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: HelperLiveVideoScreen(
              request: _buildSampleCallRequest(),
              blindUserName: 'سارة',
            ),
          ),
        );
        await tester.pump();

        expect(find.text('إذن مطلوب'), findsOneWidget);
        expect(find.text('تفعيل الأذونات'), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        FamilyHelpService.instance.setCallServiceForTesting(null);
        callService.dispose();
      },
    );
  });

  group('Location & Notification Permission Guards — Family Screens', () {
    test(
      'FamilyHelpService stops sending location with zero fake writes when GPS off or permission permanently denied',
      () async {
        var writes = 0;
        var pushes = 0;

        for (final status in const <LocationAcquisitionStatus>[
          LocationAcquisitionStatus.serviceDisabled,
          LocationAcquisitionStatus.permissionDenied,
          LocationAcquisitionStatus.permissionPermanentlyDenied,
        ]) {
          FamilyHelpService.instance.configureLocationTesting(
            uid: 'blind_1',
            familyId: 'fam_1',
            helperName: 'سارة',
            locationAcquirer: () async =>
                LocationAcquisitionResult(status: status),
            locationWriter: ({
              required String familyId,
              required String senderUid,
              required String senderName,
              required double latitude,
              required double longitude,
              double? accuracy,
              String? address,
            }) async {
              writes++;
              return SharedLocationModel(
                locationId: 'loc_1',
                familyId: familyId,
                senderUid: senderUid,
                senderName: senderName,
                latitude: latitude,
                longitude: longitude,
                mapsUrl: 'https://maps.google.com/?q=$latitude,$longitude',
                sentAt: DateTime(2026, 12, 6, 12, 0),
              );
            },
            pushDispatcher: ({
              required String familyId,
              required SharedLocationModel sharedLocation,
              FamilyMember? to,
            }) async {
              pushes++;
            },
          );

          final res = await FamilyHelpService.instance.sendMyLocation();
          expect(res.outcome, QuickHelpOutcome.failed);
          expect(res.locationStatus, status);
          expect(res.sharedLocation, isNull);
          expect(writes, 0);
          expect(pushes, 0);
        }
      },
    );

    testWidgets(
      'FamilyCircleScreen shows actionable location permission banner on denied location and GPS off',
      (WidgetTester tester) async {
        LocationAcquisitionStatus? requestedResolution;

        FamilyHelpService.instance.configureLocationTesting(
          uid: 'blind_1',
          familyId: 'fam_1',
          helperName: 'سارة',
          locationAcquirer: () async => const LocationAcquisitionResult(
            status: LocationAcquisitionStatus.permissionDenied,
          ),
          locationPermissionAction: (status) async {
            requestedResolution = status;
            return true;
          },
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.highContrast,
            home: const FamilyCircleScreen(),
          ),
        );
        await tester.pump();

        await tester.tap(find.text('إرسال موقعي الحالي'));
        await tester.pump();

        expect(find.text('إذن الموقع غير مفعّل'), findsOneWidget);
        expect(find.text('تفعيل إذن الموقع'), findsOneWidget);

        await tester.tap(find.text('تفعيل إذن الموقع'));
        await tester.pump();
        expect(requestedResolution, LocationAcquisitionStatus.permissionDenied);
        expect(find.text('إذن الموقع غير مفعّل'), findsNothing);

        // Drain snackbar dismiss timer before tearing down test widget
        await tester.pump(const Duration(seconds: 5));
      },
    );

    testWidgets(
      'FamilyHelperDashboardScreen shows clear notification permission banner across all themes and hides it once granted',
      (WidgetTester tester) async {
        for (final pref in AppThemePreference.values) {
          var enableTapped = 0;

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.forPreference(pref),
              home: FamilyHelperDashboardScreen(
                familyIdOverride: 'fam_perm_1',
                helpHistoryStreamOverride:
                    Stream<List<HelpRequestModel>>.value(const []),
                sharedLocationsStreamOverride:
                    Stream<List<SharedLocationModel>>.value(const []),
                memberNamesStreamOverride:
                    Stream<Map<String, String>>.value(const {}),
                nowOverride: DateTime(2026, 12, 6, 12, 0),
                notificationPermissionChecker: () async =>
                    NotificationPermissionState.denied,
                onEnableNotificationsOverride: () async {
                  enableTapped++;
                  return true;
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(find.byIcon(Icons.notifications_off_rounded), findsOneWidget);
          expect(find.text('إذن الإشعارات غير مفعّل'), findsOneWidget);
          expect(find.text('تفعيل الإشعارات'), findsOneWidget);

          await tester.tap(find.text('تفعيل الإشعارات'));
          await tester.pumpAndSettle();
          expect(enableTapped, 1);
          expect(find.text('إذن الإشعارات غير مفعّل'), findsNothing);

          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );

    testWidgets(
      'FamilyHelperDashboardScreen shows Android 14+ full-screen intent banner when disabled and opens settings in 1 tap',
      (WidgetTester tester) async {
        for (final pref in AppThemePreference.values) {
          var fullScreenAllowed = false;
          var settingsOpened = 0;

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.forPreference(pref),
              home: FamilyHelperDashboardScreen(
                familyIdOverride: 'fam_fsi_1',
                helpHistoryStreamOverride:
                    Stream<List<HelpRequestModel>>.value(const []),
                sharedLocationsStreamOverride:
                    Stream<List<SharedLocationModel>>.value(const []),
                memberNamesStreamOverride:
                    Stream<Map<String, String>>.value(const {}),
                nowOverride: DateTime(2026, 12, 6, 12, 0),
                notificationPermissionChecker: () async =>
                    NotificationPermissionState.granted,
                fullScreenIntentPermissionChecker: () async =>
                    fullScreenAllowed,
                onOpenFullScreenIntentSettingsOverride: () async {
                  settingsOpened++;
                  fullScreenAllowed = true;
                  return true;
                },
              ),
            ),
          );
          await tester.pumpAndSettle();

          expect(
            find.byIcon(Icons.screen_lock_portrait_rounded),
            findsOneWidget,
          );
          expect(
            find.text('ظهور المكالمات فوق شاشة القفل غير مفعّل'),
            findsOneWidget,
          );
          expect(
            find.text('تفعيل ظهور المكالمات فوق شاشة القفل'),
            findsOneWidget,
          );

          await tester.tap(find.text('تفعيل ظهور المكالمات فوق شاشة القفل'));
          await tester.pumpAndSettle();
          expect(settingsOpened, 1);
          expect(
            find.text('تفعيل ظهور المكالمات فوق شاشة القفل'),
            findsNothing,
          );

          await tester.pumpWidget(const SizedBox.shrink());
        }
      },
    );
  });
}
