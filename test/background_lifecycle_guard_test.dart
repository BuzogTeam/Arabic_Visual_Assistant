import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:arabic_visual_assistant/core/services/camera_helper.dart';
import 'package:arabic_visual_assistant/core/services/family_help_service.dart';
import 'package:arabic_visual_assistant/core/services/offline_voice_command_service.dart';
import 'package:arabic_visual_assistant/core/services/tts_haptic_service.dart';
import 'package:arabic_visual_assistant/features/cloud_ai/presentation/cloud_ask_screen.dart';
import 'package:arabic_visual_assistant/features/family/data/services/incoming_call_bridge.dart';
import 'package:arabic_visual_assistant/features/family/data/services/live_help_call_service.dart';
import 'package:arabic_visual_assistant/features/vision/presentation/live_vision_screen.dart';
import 'package:arabic_visual_assistant/main.dart';
import 'package:arabic_visual_assistant/services/local_audio_alert_service.dart';
import 'package:arabic_visual_assistant/services/stt_service.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

class _TrackingFakeCameraController implements CameraController {
  int startImageStreamCalls = 0;
  int stopImageStreamCalls = 0;
  int pausePreviewCalls = 0;
  int resumePreviewCalls = 0;
  final List<FlashMode> flashModesSet = <FlashMode>[];
  bool disposed = false;

  @override
  CameraDescription get description => const CameraDescription(
        name: 'back',
        lensDirection: CameraLensDirection.back,
        sensorOrientation: 90,
      );

  @override
  CameraValue get value => CameraValue.uninitialized(description)
      .copyWith(isInitialized: true, previewSize: const Size(1280, 720));

  @override
  Future<void> startImageStream(onLatestImageAvailable onAvailable) async {
    startImageStreamCalls++;
  }

  @override
  Future<void> stopImageStream() async {
    stopImageStreamCalls++;
  }

  @override
  Future<void> pausePreview() async {
    pausePreviewCalls++;
  }

  @override
  Future<void> resumePreview() async {
    resumePreviewCalls++;
  }

  @override
  Future<void> setFlashMode(FlashMode mode) async {
    flashModesSet.add(mode);
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }

  @override
  Widget buildPreview() => const SizedBox.expand();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _FakeSttService extends SttService {
  bool fakeListening = false;
  int cancelSilentlyCalls = 0;
  int stopListeningCalls = 0;

  @override
  bool get isListening => fakeListening;

  @override
  Future<bool> init() async => true;

  @override
  Future<void> startListening({
    required void Function(String text) onResult,
    required void Function() onDone,
  }) async {
    fakeListening = true;
  }

  @override
  Future<void> cancelListeningSilently() async {
    cancelSilentlyCalls++;
    fakeListening = false;
    await super.cancelListeningSilently();
  }

  @override
  Future<void> stopListening() async {
    stopListeningCalls++;
    fakeListening = false;
    await super.stopListening();
  }
}

class _FakeRtcEngine implements RtcEngine {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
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

  setUp(() {
    TtsHapticService.instance.resetLifecycleStateForTesting();
    LocalAudioAlertService.resetStopCounterForTesting();
    SttService.resetStopCounterForTesting();
    OfflineVoiceCommandService.instance.resetPermissionTesting();
    FamilyHelpService.instance.setCallServiceForTesting(null);
    FamilyHelpService.instance.releaseIncomingSheetLock('req_emergency_ring');
    IncomingCallBridge.instance.releaseCallNavigation();
  });

  tearDown(() {
    TtsHapticService.instance.resetLifecycleStateForTesting();
    FamilyHelpService.instance.setCallServiceForTesting(null);
    FamilyHelpService.instance.releaseIncomingSheetLock('req_emergency_ring');
    IncomingCallBridge.instance.releaseCallNavigation();
  });

  group('App-Wide Background Lifecycle Guard (ShiraaApp)', () {
    test(
      'stops TTS, STT, and non-call alerts on paused/hidden/detached and restores on resumed',
      () async {
        for (final bgState in const <AppLifecycleState>[
          AppLifecycleState.paused,
          AppLifecycleState.hidden,
          AppLifecycleState.detached,
        ]) {
          TtsHapticService.instance.resetLifecycleStateForTesting();
          LocalAudioAlertService.resetStopCounterForTesting();
          SttService.resetStopCounterForTesting();

          final ttsBefore = TtsHapticService.instance.stopCallCount;
          final sttBefore = SttService.stopAllCallCount;
          final alertsBefore = LocalAudioAlertService.stopAllNonCallCount;

          ShiraaApp.handleAppLifecycleChange(bgState);
          await Future<void>.delayed(Duration.zero);

          expect(TtsHapticService.instance.isAppInBackground, isTrue);
          expect(
            TtsHapticService.instance.stopCallCount,
            greaterThan(ttsBefore),
          );
          expect(SttService.stopAllCallCount, greaterThan(sttBefore));
          expect(
            LocalAudioAlertService.stopAllNonCallCount,
            greaterThan(alertsBefore),
          );

          // While backgrounded, non-call TTS must stay silent and not update lastSpoken.
          TtsHapticService.instance.lastSpoken = 'قبل الخلفية';
          await TtsHapticService.instance.speak('يجب عدم نطق هذا في الخلفية');
          expect(TtsHapticService.instance.lastSpoken, 'قبل الخلفية');

          // Resuming clears background guard cleanly.
          ShiraaApp.handleAppLifecycleChange(AppLifecycleState.resumed);
          await Future<void>.delayed(Duration.zero);
          expect(TtsHapticService.instance.isAppInBackground, isFalse);
        }
      },
    );

    test(
      'does not block system dialogs on inactive state at root level',
      () async {
        ShiraaApp.handleAppLifecycleChange(AppLifecycleState.inactive);
        await Future<void>.delayed(Duration.zero);
        expect(TtsHapticService.instance.isAppInBackground, isFalse);
      },
    );

    test(
      'preserves active emergency call and incoming call ringing when app moves to background',
      () async {
        // Case 1: Incoming emergency call sheet is open (ringing)
        expect(
          FamilyHelpService.instance
              .tryAcquireIncomingSheetLock('req_emergency_ring'),
          isTrue,
        );
        expect(FamilyHelpService.instance.hasActiveEmergencyCallOrRing, isTrue);

        final ttsStopsBefore = TtsHapticService.instance.stopCallCount;
        final nonCallAlertStopsBefore =
            LocalAudioAlertService.stopAllNonCallCount;

        ShiraaApp.handleAppLifecycleChange(AppLifecycleState.paused);
        await Future<void>.delayed(Duration.zero);

        expect(TtsHapticService.instance.isAppInBackground, isFalse);
        expect(TtsHapticService.instance.stopCallCount, ttsStopsBefore);
        expect(
          LocalAudioAlertService.stopAllNonCallCount,
          nonCallAlertStopsBefore,
        );

        FamilyHelpService.instance
            .releaseIncomingSheetLock('req_emergency_ring');

        // Case 2: Active live Agora call screen is open
        IncomingCallBridge.instance.markCallScreenOpened('channel_sos_99');
        final callService = LiveHelpCallService(
          engineFactory: () => _FakeRtcEngine(),
          permissionChecker: ({required bool requireCamera}) async => true,
          beforeJoinAudioCleanup: () async {},
          wakelockHandler: (_) async {},
        );
        FamilyHelpService.instance.setCallServiceForTesting(callService);
        expect(FamilyHelpService.instance.hasActiveEmergencyCallOrRing, isTrue);

        ShiraaApp.handleAppLifecycleChange(AppLifecycleState.hidden);
        await Future<void>.delayed(Duration.zero);

        expect(TtsHapticService.instance.isAppInBackground, isFalse);
        expect(
          IncomingCallBridge.instance.activeCallChannel,
          'channel_sos_99',
        );

        callService.dispose();
        FamilyHelpService.instance.setCallServiceForTesting(null);
        IncomingCallBridge.instance.releaseCallNavigation('channel_sos_99');
      },
    );

    testWidgets(
      'ShiraaApp WidgetsBindingObserver reacts to paused and resumed lifecycle transitions cleanly',
      (WidgetTester tester) async {
        await tester.pumpWidget(const ShiraaApp(showSplash: false));
        await tester.pump();

        final stopsBefore = TtsHapticService.instance.stopCallCount;
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();

        expect(TtsHapticService.instance.isAppInBackground, isTrue);
        expect(
          TtsHapticService.instance.stopCallCount,
          greaterThan(stopsBefore),
        );

        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(TtsHapticService.instance.isAppInBackground, isFalse);
      },
    );
  });

  group('LiveVisionScreen — Pause & Auto-Resume Local Edge AI on Background',
      () {
    test(
      'pauses camera stream, Edge AI scanning, and TTS on paused/hidden and resumes cleanly only if scanning was active and permission stays granted',
      () async {
        var currentPermission = CameraPermissionOutcome.granted;
        final fakeCam = _TrackingFakeCameraController();

        final vm = LiveVisionViewModel(
          permissionRequester: () async => currentPermission,
          permissionStatusChecker: () async => currentPermission,
          cameraOpener: () async => CameraOpenResult(controller: fakeCam),
        );

        await vm.init(autoStart: true);
        expect(vm.cameraReady, isTrue);
        expect(vm.scanning, isTrue);
        expect(vm.isStreaming, isTrue);
        expect(fakeCam.startImageStreamCalls, 1);

        // Background the app -> scanning & image stream stop immediately, TTS stops
        final ttsStopsBefore = TtsHapticService.instance.stopCallCount;
        await vm.onAppPaused();
        expect(vm.isInBackground, isTrue);
        expect(vm.scanning, isFalse);
        expect(vm.isStreaming, isFalse);
        expect(vm.wasScanningBeforeBackground, isTrue);
        expect(fakeCam.stopImageStreamCalls, 1);
        expect(fakeCam.pausePreviewCalls, 1);
        expect(
          TtsHapticService.instance.stopCallCount,
          greaterThan(ttsStopsBefore),
        );

        // Starting scan while backgrounded is ignored completely
        await vm.startScan();
        expect(vm.scanning, isFalse);
        expect(fakeCam.startImageStreamCalls, 1);

        // Resume with permission still granted -> preview & scanning resume cleanly
        await vm.onAppResumed();
        expect(vm.isInBackground, isFalse);
        expect(fakeCam.resumePreviewCalls, 1);
        expect(vm.scanning, isTrue);
        expect(vm.isStreaming, isTrue);
        expect(fakeCam.startImageStreamCalls, 2);

        // User stops scan manually -> background & resume must NOT auto-start scanning
        await vm.stopScan(announce: false);
        expect(vm.scanning, isFalse);

        await vm.onAppPaused();
        expect(vm.wasScanningBeforeBackground, isFalse);

        await vm.onAppResumed();
        expect(vm.scanning, isFalse);
        expect(fakeCam.startImageStreamCalls, 2);

        // Start scanning again, background, revoke permission -> resume respects Fix #3 guard
        await vm.startScan(announce: false);
        expect(vm.scanning, isTrue);
        await vm.onAppPaused();

        currentPermission = CameraPermissionOutcome.denied;
        await vm.onAppResumed();
        expect(vm.cameraPermissionDenied, isTrue);
        expect(vm.scanning, isFalse);
        expect(vm.detections, isEmpty);

        vm.dispose();
      },
    );

    testWidgets(
      'LiveVisionScreen pauses Edge AI on hidden/paused and resumes cleanly on resumed',
      (WidgetTester tester) async {
        final fakeCam = _TrackingFakeCameraController();
        final vm = LiveVisionViewModel(
          permissionRequester: () async => CameraPermissionOutcome.granted,
          permissionStatusChecker: () async => CameraPermissionOutcome.granted,
          cameraOpener: () async => CameraOpenResult(controller: fakeCam),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: LiveVisionScreen(autoStartScan: true, viewModel: vm),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 200));

        expect(vm.scanning, isTrue);
        expect(vm.isStreaming, isTrue);

        // Simulate app moving to hidden -> paused
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
        await tester.pump();
        expect(vm.scanning, isFalse);
        expect(vm.isStreaming, isFalse);
        expect(fakeCam.stopImageStreamCalls, greaterThanOrEqualTo(1));

        // Simulate app resuming
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();
        expect(vm.isInBackground, isFalse);
        expect(vm.scanning, isTrue);

        await tester.pumpWidget(const SizedBox.shrink());
        vm.dispose();
      },
    );
  });

  group('CloudAskScreen — Stop TTS, STT & Alerts on Background', () {
    testWidgets(
      'stops STT voice question listening, TTS reading, torch, and preview on paused/hidden and recovers on resumed',
      (WidgetTester tester) async {
        final fakeCam = _TrackingFakeCameraController();
        final fakeStt = _FakeSttService();
        final flashCalls = <FlashMode>[];

        final vm = CloudAskViewModel(
          detailedPermissionRequester: () async =>
              CameraPermissionOutcome.granted,
          permissionStatusChecker: () async => CameraPermissionOutcome.granted,
          detailedCameraOpener: () async =>
              CameraOpenResult(controller: fakeCam),
          flashModeSetter: (controller, mode) async {
            flashCalls.add(mode);
            await controller?.setFlashMode(mode);
            return true;
          },
          sttService: fakeStt,
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: CloudAskScreen(viewModel: vm),
          ),
        );
        await tester.pump();

        // Simulate active voice-question listening session
        vm.listening = true;
        fakeStt.fakeListening = true;
        final ttsStopsBefore = TtsHapticService.instance.stopCallCount;

        // Background the app via hidden/paused
        tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
        await tester.pump();

        expect(vm.isInBackground, isTrue);
        expect(vm.listening, isFalse);
        expect(fakeStt.fakeListening, isFalse);
        expect(fakeStt.cancelSilentlyCalls, 1);
        expect(
          TtsHapticService.instance.stopCallCount,
          greaterThan(ttsStopsBefore),
        );
        expect(fakeCam.pausePreviewCalls, 1);
        expect(flashCalls.last, FlashMode.off);

        // Resume the app cleanly
        tester.binding
            .handleAppLifecycleStateChanged(AppLifecycleState.resumed);
        await tester.pump();

        expect(vm.isInBackground, isFalse);
        expect(fakeCam.resumePreviewCalls, 1);

        await tester.pumpWidget(const SizedBox.shrink());
        vm.dispose();
      },
    );
  });
}
