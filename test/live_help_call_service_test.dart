import 'dart:async';
import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:arabic_visual_assistant/core/app_contracts.dart';
import 'package:arabic_visual_assistant/core/services/family_help_service.dart';
import 'package:arabic_visual_assistant/core/services/tts_haptic_service.dart';
import 'package:arabic_visual_assistant/features/family/data/services/live_help_call_service.dart';
import 'package:arabic_visual_assistant/features/family/presentation/blind_active_call_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/helper_live_video_screen.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _FakeTtsHapticService implements TtsHapticService {
  final List<({String message, HapticKind kind})> feedbacks =
      <({String message, HapticKind kind})>[];
  final List<String> spoken = <String>[];
  int stopCalls = 0;

  @override
  String lastSpoken = '';

  @override
  void addBeforeSpeakHook(Future<void> Function() hook) {}

  @override
  void removeBeforeSpeakHook(Future<void> Function() hook) {}

  @override
  Future<void> applySpeechRate(double rate) async {}

  @override
  Future<void> feedback(
    String message, {
    HapticKind kind = HapticKind.tap,
    bool interrupt = true,
  }) async {
    feedbacks.add((message: message, kind: kind));
    lastSpoken = message;
  }

  @override
  Future<void> haptic(HapticKind kind) async {}

  @override
  Future<void> init() async {}

  @override
  Future<void> repeatLast() async {}

  @override
  Future<void> speak(
    String text, {
    bool interrupt = true,
    bool english = false,
  }) async {
    spoken.add(text);
    lastSpoken = text;
  }

  @override
  Future<void> speakAndWait(
    String text, {
    Duration timeout = const Duration(seconds: 12),
  }) async {
    spoken.add(text);
    lastSpoken = text;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

class _FakeRtcEngine implements RtcEngine {
  _FakeRtcEngine({
    this.leaveCompleter,
    this.releaseCompleter,
  });

  final Completer<void>? leaveCompleter;
  final Completer<void>? releaseCompleter;

  RtcEngineEventHandler? handler;
  final List<CloudProxyType> proxyCalls = <CloudProxyType>[];
  final List<String> joinedChannels = <String>[];
  int leaveCalls = 0;
  int releaseCalls = 0;
  bool emitLeaveCallbackOnLeave = true;
  String? _lastChannelId;

  @override
  Future<void> initialize(RtcEngineContext context) async {}

  @override
  void registerEventHandler(RtcEngineEventHandler eventHandler) {
    handler = eventHandler;
  }

  @override
  Future<void> setChannelProfile(ChannelProfileType profile) async {}

  @override
  Future<void> enableAudio() async {}

  @override
  Future<void> disableAudio() async {}

  @override
  Future<void> enableVideo() async {}

  @override
  Future<void> disableVideo() async {}

  @override
  Future<void> enableLocalVideo(bool enabled) async {}

  @override
  Future<void> setCameraCapturerConfiguration(
    CameraCapturerConfiguration config,
  ) async {}

  @override
  Future<void> startPreview({
    VideoSourceType sourceType = VideoSourceType.videoSourceCameraPrimary,
  }) async {}

  @override
  Future<void> stopPreview({
    VideoSourceType sourceType = VideoSourceType.videoSourceCameraPrimary,
  }) async {}

  @override
  Future<void> setCloudProxy(CloudProxyType proxyType) async {
    proxyCalls.add(proxyType);
  }

  @override
  Future<void> joinChannel({
    required String token,
    required String channelId,
    required int uid,
    required ChannelMediaOptions options,
  }) async {
    _lastChannelId = channelId;
    joinedChannels.add(channelId);
  }

  @override
  Future<void> leaveChannel({LeaveChannelOptions? options}) async {
    leaveCalls++;
    if (leaveCompleter != null) {
      await leaveCompleter!.future;
    }
    if (emitLeaveCallbackOnLeave) {
      handler?.onConnectionStateChanged?.call(
        RtcConnection(channelId: _lastChannelId ?? 'test_channel', localUid: 0),
        ConnectionStateType.connectionStateDisconnected,
        ConnectionChangedReasonType.connectionChangedLeaveChannel,
      );
    }
  }

  @override
  Future<void> release({bool sync = false}) async {
    releaseCalls++;
    if (releaseCompleter != null) {
      await releaseCompleter!.future;
    }
  }

  @override
  Future<void> muteLocalAudioStream(bool mute) async {}

  @override
  Future<void> setCameraTorchOn(bool isOn) async {}

  @override
  Future<void> renewToken(String token) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

HelpRequestModel _buildTestRequest({
  String requestId = 'req_test_1',
  String channelId = 'ch_test_1',
}) {
  final now = DateTime.now();
  return HelpRequestModel(
    requestId: requestId,
    blindUserId: 'blind_uid',
    familyId: 'family_1',
    status: HelpRequestStatus.blindApproved,
    acceptedByUserId: 'helper_uid',
    acceptedByName: 'أحمد',
    agoraChannelId: channelId,
    isFaceBlurEnabled: true,
    createdAt: now,
    expiresAt: now.add(const Duration(minutes: 5)),
  );
}

void main() {
  group('LiveHelpCallService defaults and Render token retries', () {
    test('default timeouts and retry counts match specification', () {
      expect(
        LiveHelpCallService.defaultDirectAttemptTimeout.inSeconds,
        inInclusiveRange(10, 12),
      );
      expect(
        LiveHelpCallService.defaultProxyAttemptTimeout,
        const Duration(seconds: 15),
      );
      expect(
        LiveHelpCallService.defaultTokenFetchTimeout.inSeconds,
        inInclusiveRange(15, 20),
      );
      expect(LiveHelpCallService.defaultTokenFetchMaxRetries, 2);
      expect(
        LiveHelpCallService.genericCallFailureMessage,
        'تعذّر بدء المكالمة المرئية حالياً. تأكد من قوة الإنترنت وحاول مجدداً.',
      );
    });

    test(
      'fetchAgoraToken retries up to 2 times (3 attempts) on Render cold start',
      () async {
        var attempts = 0;
        final mockClient = MockClient((request) async {
          attempts++;
          if (attempts == 1) {
            return http.Response('Service waking up', 503);
          }
          if (attempts == 2) {
            await Future<void>.delayed(const Duration(milliseconds: 120));
            return http.Response('late', 200);
          }
          return http.Response(
            jsonEncode(<String, dynamic>{'token': 'fresh_render_token'}),
            200,
          );
        });

        final service = LiveHelpCallService(
          tts: _FakeTtsHapticService(),
          httpClient: mockClient,
          tokenServerUrlOverride: 'https://example.onrender.com/token',
          tokenFetchTimeout: const Duration(milliseconds: 40),
          tokenFetchMaxRetries: 2,
          tokenRetryBackoff: const Duration(milliseconds: 10),
        );

        final token = await service.fetchAgoraToken('ch_cold_start');
        expect(token, 'fresh_render_token');
        expect(attempts, 3);
        expect(service.lastTokenFetchError, isNull);
        service.dispose();
      },
    );

    test(
      'fetchAgoraToken returns null and sets clean Arabic error after all retries fail',
      () async {
        var attempts = 0;
        final mockClient = MockClient((request) async {
          attempts++;
          return http.Response('Bad Gateway', 502);
        });

        final service = LiveHelpCallService(
          tts: _FakeTtsHapticService(),
          httpClient: mockClient,
          tokenServerUrlOverride: 'https://example.onrender.com/token',
          tokenFetchTimeout: const Duration(milliseconds: 50),
          tokenFetchMaxRetries: 2,
          tokenRetryBackoff: const Duration(milliseconds: 5),
        );

        final token = await service.fetchAgoraToken('ch_fail');
        expect(token, isNull);
        expect(attempts, 3);
        expect(
          service.lastTokenFetchError,
          LiveHelpCallService.genericCallFailureMessage,
        );
        service.dispose();
      },
    );
  });

  group('LiveHelpCallService Direct-First + Cloud Proxy fallback', () {
    MockClient okTokenClient() => MockClient(
          (_) async => http.Response(
            jsonEncode(<String, dynamic>{'token': 'valid_token'}),
            200,
          ),
        );

    test('Attempt 1 connects directly using CloudProxyType.noneProxy', () async {
      final fakeEngine = _FakeRtcEngine();
      final fakeTts = _FakeTtsHapticService();
      final service = LiveHelpCallService(
        tts: fakeTts,
        httpClient: okTokenClient(),
        engineFactory: () => fakeEngine,
        permissionChecker: ({required bool requireCamera}) async => true,
        beforeJoinAudioCleanup: () async {},
        wakelockHandler: (_) async {},
        statusUpdater: (_, __) async {},
        tokenServerUrlOverride: 'https://example.onrender.com/token',
        directAttemptTimeout: const Duration(milliseconds: 200),
        proxyAttemptTimeout: const Duration(milliseconds: 200),
      );

      await service.joinAsFamilyHelper(
        channelId: 'ch_direct',
        appId: 'test_app_id',
      );

      expect(fakeEngine.proxyCalls, <CloudProxyType>[CloudProxyType.noneProxy]);
      expect(fakeEngine.joinedChannels, <String>['ch_direct']);
      expect(service.activeCloudProxy, CloudProxyType.noneProxy);
      expect(service.usingCloudProxy, isFalse);

      fakeEngine.handler!.onJoinChannelSuccess!(
        const RtcConnection(channelId: 'ch_direct', localUid: 100),
        25,
      );
      expect(service.currentState, CallConnectionState.connected);
      expect(fakeTts.feedbacks, isEmpty);

      service.dispose();
    });

    test(
      'auto-falls back Direct -> udpProxy -> tcpProxy seamlessly without premature abort',
      () async {
        final fakeEngine = _FakeRtcEngine();
        final fakeTts = _FakeTtsHapticService();
        final service = LiveHelpCallService(
          tts: fakeTts,
          httpClient: okTokenClient(),
          engineFactory: () => fakeEngine,
          permissionChecker: ({required bool requireCamera}) async => true,
          beforeJoinAudioCleanup: () async {},
          wakelockHandler: (_) async {},
          statusUpdater: (_, __) async {},
          tokenServerUrlOverride: 'https://example.onrender.com/token',
          directAttemptTimeout: const Duration(milliseconds: 50),
          proxyAttemptTimeout: const Duration(milliseconds: 90),
        );

        await service.joinAsFamilyHelper(
          channelId: 'ch_fallback',
          appId: 'test_app_id',
        );

        // Simulate SDK staying in connecting + transient error during Attempt 1
        fakeEngine.handler!.onConnectionStateChanged!(
          const RtcConnection(channelId: 'ch_fallback', localUid: 0),
          ConnectionStateType.connectionStateConnecting,
          ConnectionChangedReasonType.connectionChangedConnecting,
        );
        fakeEngine.handler!.onError!(ErrorCodeType.errTimedout, 'transient');
        expect(service.currentState, CallConnectionState.connecting);

        // Wait for direct attempt timeout -> automatic fallback to udpProxy
        await Future<void>.delayed(const Duration(milliseconds: 75));
        expect(service.activeCloudProxy, CloudProxyType.udpProxy);
        expect(service.currentState, CallConnectionState.connecting);
        expect(fakeTts.feedbacks, isEmpty);

        // Simulate udpProxy failure -> automatic fallback to tcpProxy
        fakeEngine.handler!.onConnectionStateChanged!(
          const RtcConnection(channelId: 'ch_fallback', localUid: 0),
          ConnectionStateType.connectionStateFailed,
          ConnectionChangedReasonType.connectionChangedJoinFailed,
        );
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(service.activeCloudProxy, CloudProxyType.tcpProxy);
        expect(service.usingTcpCloudProxy, isTrue);
        expect(service.currentState, CallConnectionState.connecting);

        // Simulate tcpProxy success
        fakeEngine.handler!.onJoinChannelSuccess!(
          const RtcConnection(channelId: 'ch_fallback', localUid: 42),
          110,
        );
        expect(service.currentState, CallConnectionState.connected);
        expect(fakeTts.feedbacks, isEmpty);
        expect(
          fakeEngine.proxyCalls,
          <CloudProxyType>[
            CloudProxyType.noneProxy,
            CloudProxyType.noneProxy,
            CloudProxyType.udpProxy,
            CloudProxyType.noneProxy,
            CloudProxyType.tcpProxy,
          ],
        );

        service.dispose();
      },
    );

    test(
      'does not fail while connecting/reconnecting, and announces clean Arabic message only after full fallback cycle fails',
      () async {
        final fakeEngine = _FakeRtcEngine();
        final fakeTts = _FakeTtsHapticService();
        final service = LiveHelpCallService(
          tts: fakeTts,
          httpClient: okTokenClient(),
          engineFactory: () => fakeEngine,
          permissionChecker: ({required bool requireCamera}) async => true,
          beforeJoinAudioCleanup: () async {},
          wakelockHandler: (_) async {},
          statusUpdater: (_, __) async {},
          tokenServerUrlOverride: 'https://example.onrender.com/token',
          directAttemptTimeout: const Duration(milliseconds: 40),
          proxyAttemptTimeout: const Duration(milliseconds: 40),
        );

        await service.joinAsFamilyHelper(
          channelId: 'ch_all_fail',
          appId: 'test_app_id',
        );

        // Put SDK in reconnecting and emit transient errors — must NOT prematurely abort
        fakeEngine.handler!.onConnectionStateChanged!(
          const RtcConnection(channelId: 'ch_all_fail', localUid: 0),
          ConnectionStateType.connectionStateReconnecting,
          ConnectionChangedReasonType.connectionChangedInterrupted,
        );
        fakeEngine.handler!.onError!(ErrorCodeType.errNetDown, 'net down');
        expect(service.currentState, CallConnectionState.reconnecting);
        expect(fakeTts.feedbacks, isEmpty);

        // Wait for direct (40ms) + udpProxy (40ms) + tcpProxy (40ms) to exhaust
        await Future<void>.delayed(const Duration(milliseconds: 220));

        expect(service.currentState, CallConnectionState.failed);
        expect(
          service.lastErrorMessage,
          'تعذّر بدء المكالمة المرئية حالياً. تأكد من قوة الإنترنت وحاول مجدداً.',
        );
        expect(service.lastErrorMessage, isNot(contains('443')));
        expect(service.lastErrorMessage, isNot(contains('Proxy')));
        expect(service.lastErrorMessage, isNot(contains('Agora')));
        expect(fakeTts.feedbacks, hasLength(1));
        expect(
          fakeTts.feedbacks.first.message,
          'تعذّر بدء المكالمة المرئية حالياً. تأكد من قوة الإنترنت وحاول مجدداً.',
        );
        expect(fakeTts.feedbacks.first.kind, HapticKind.warning);

        service.dispose();
      },
    );
  });

  group('Instant non-blocking hang-up & accessible Retry UI', () {
    tearDown(() {
      FamilyHelpService.instance.setCallServiceForTesting(null);
    });

    testWidgets(
      'HelperLiveVideoScreen closes immediately on "إنهاء" while cleanup runs in background',
      (WidgetTester tester) async {
        final leaveCompleter = Completer<void>();
        final releaseCompleter = Completer<void>();
        final statusCompleter = Completer<void>();
        HelpRequestStatus? writtenStatus;
        final fakeEngine = _FakeRtcEngine(
          leaveCompleter: leaveCompleter,
          releaseCompleter: releaseCompleter,
        );
        final fakeTts = _FakeTtsHapticService();
        final callService = LiveHelpCallService(
          tts: fakeTts,
          httpClient: MockClient(
            (_) async => http.Response(
              jsonEncode(<String, dynamic>{'token': 'tok'}),
              200,
            ),
          ),
          engineFactory: () => fakeEngine,
          permissionChecker: ({required bool requireCamera}) async => true,
          beforeJoinAudioCleanup: () async {},
          wakelockHandler: (_) async {},
          statusUpdater: (reqId, status) async {
            writtenStatus = status;
            await statusCompleter.future;
          },
          tokenServerUrlOverride: 'https://example.onrender.com/token',
        );
        FamilyHelpService.instance.setCallServiceForTesting(callService);

        final req = _buildTestRequest();
        await callService.joinAsFamilyHelper(
          channelId: req.agoraChannelId,
          appId: 'test_app_id',
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => HelperLiveVideoScreen(
                            request: req,
                            blindUserName: 'محمد',
                          ),
                        ),
                      );
                    },
                    child: const Text('open_call'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open_call'));
        // Use bounded pumps because FamilyLoadingCard renders an infinite CircularProgressIndicator.
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        expect(find.text('إنهاء'), findsOneWidget);

        // Tap "إنهاء" — screen MUST pop immediately even though leaveChannel,
        // release, and Firestore update have NOT finished!
        await tester.tap(find.text('إنهاء'));
        await tester.pumpAndSettle();

        expect(find.text('open_call'), findsOneWidget);
        expect(find.text('إنهاء'), findsNothing);
        expect(fakeTts.stopCalls, greaterThanOrEqualTo(1));

        // Now complete background Agora + Firestore tasks AFTER widget disposal
        leaveCompleter.complete();
        releaseCompleter.complete();
        statusCompleter.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );

        expect(fakeEngine.leaveCalls, 1);
        expect(fakeEngine.releaseCalls, 1);
        expect(writtenStatus, HelpRequestStatus.ended);

        callService.dispose();
      },
    );

    testWidgets(
      'HelperLiveVideoScreen shows clean Arabic error and accessible Retry button on failure',
      (WidgetTester tester) async {
        final semanticsHandle = tester.ensureSemantics();
        var tokenAttempts = 0;
        final fakeEngine = _FakeRtcEngine();
        final fakeTts = _FakeTtsHapticService();
        final callService = LiveHelpCallService(
          tts: fakeTts,
          httpClient: MockClient((_) async {
            tokenAttempts++;
            if (tokenAttempts <= 3) {
              return http.Response('err', 503);
            }
            return http.Response(
              jsonEncode(<String, dynamic>{'token': 'recovered_token'}),
              200,
            );
          }),
          engineFactory: () => fakeEngine,
          permissionChecker: ({required bool requireCamera}) async => true,
          beforeJoinAudioCleanup: () async {},
          wakelockHandler: (_) async {},
          statusUpdater: (_, __) async {},
          tokenServerUrlOverride: 'https://example.onrender.com/token',
          tokenRetryBackoff: const Duration(milliseconds: 1),
        );
        FamilyHelpService.instance.setCallServiceForTesting(callService);

        final req = _buildTestRequest(requestId: '');
        await tester.runAsync(
          () => callService.joinAsFamilyHelper(
            channelId: req.agoraChannelId,
            appId: 'test_app_id',
          ),
        );
        expect(callService.currentState, CallConnectionState.failed);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: HelperLiveVideoScreen(request: req, blindUserName: 'محمد'),
          ),
        );
        await tester.pump();

        expect(
          find.text(LiveHelpCallService.genericCallFailureMessage),
          findsOneWidget,
        );
        final retryFinder = find.text('إعادة المحاولة');
        expect(retryFinder, findsOneWidget);

        final retrySemantics = tester.getSemantics(
          find.bySemanticsLabel('إعادة المحاولة'),
        );
        expect(retrySemantics.flagsCollection.isButton, isTrue);

        // Tapping Retry restarts connection seamlessly
        await tester.tap(retryFinder);
        await tester.pump();
        expect(callService.currentState, CallConnectionState.connecting);

        // Unmount screen cleanly before disposing test callService
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();

        semanticsHandle.dispose();
        callService.dispose();
      },
    );

    testWidgets(
      'BlindActiveCallScreen closes immediately on "إنهاء المساعدة" and shows accessible Retry button on failure',
      (WidgetTester tester) async {
        final semanticsHandle = tester.ensureSemantics();
        final fakeEngine = _FakeRtcEngine();
        final fakeTts = _FakeTtsHapticService();
        final callService = LiveHelpCallService(
          tts: fakeTts,
          httpClient: MockClient((_) async => http.Response('err', 503)),
          engineFactory: () => fakeEngine,
          permissionChecker: ({required bool requireCamera}) async => true,
          beforeJoinAudioCleanup: () async {},
          wakelockHandler: (_) async {},
          statusUpdater: (_, __) async {},
          tokenServerUrlOverride: 'https://example.onrender.com/token',
          tokenRetryBackoff: const Duration(milliseconds: 1),
        );
        FamilyHelpService.instance.setCallServiceForTesting(callService);

        final req = _buildTestRequest(requestId: '');
        await tester.runAsync(
          () => callService.joinAsBlindUser(
            channelId: req.agoraChannelId,
            appId: 'test_app_id',
            alreadyApproved: true,
          ),
        );
        expect(callService.currentState, CallConnectionState.failed);

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.highContrast,
            home: Builder(
              builder: (context) => Scaffold(
                body: Center(
                  child: ElevatedButton(
                    onPressed: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => BlindActiveCallScreen(request: req),
                        ),
                      );
                    },
                    child: const Text('open_blind_call'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open_blind_call'));
        await tester.pumpAndSettle();

        expect(
          find.text(LiveHelpCallService.genericCallFailureMessage),
          findsOneWidget,
        );
        expect(find.text('إعادة المحاولة'), findsOneWidget);
        final retrySemantics = tester.getSemantics(
          find.bySemanticsLabel('إعادة المحاولة'),
        );
        expect(retrySemantics.flagsCollection.isButton, isTrue);

        // Tap "إنهاء المساعدة" -> pops immediately without blocking
        await tester.tap(find.text('إنهاء المساعدة'));
        await tester.pumpAndSettle();
        expect(find.text('open_blind_call'), findsOneWidget);

        semanticsHandle.dispose();
        callService.dispose();
      },
    );
  });
}
