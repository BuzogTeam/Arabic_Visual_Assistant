import 'dart:async';
import 'dart:convert';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:arabic_visual_assistant/core/app_contracts.dart';
import 'package:arabic_visual_assistant/core/services/app_settings.dart';
import 'package:arabic_visual_assistant/core/services/family_help_service.dart';
import 'package:arabic_visual_assistant/core/services/tts_haptic_service.dart';
import 'package:arabic_visual_assistant/features/family/data/services/live_help_call_service.dart';
import 'package:arabic_visual_assistant/features/family/presentation/blind_active_call_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/helper_live_video_screen.dart';
import 'package:arabic_visual_assistant/features/family/presentation/incoming_help_request_sheet.dart';
import 'package:arabic_visual_assistant/features/family/presentation/widgets/family_ui_components.dart';
import 'package:arabic_visual_assistant/features/settings/presentation/settings_screen.dart';
import 'package:arabic_visual_assistant/main.dart';
import 'package:arabic_visual_assistant/services/voice_command_router.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeTtsHapticService implements TtsHapticService {
  final List<String> spoken = <String>[];
  final List<({String message, HapticKind kind})> feedbacks =
      <({String message, HapticKind kind})>[];
  int stopCalls = 0;
  bool _inBackground = false;

  @override
  String lastSpoken = '';

  @override
  bool get isAppInBackground => _inBackground;

  @override
  int get stopCallCount => stopCalls;

  @override
  void resetLifecycleStateForTesting() {
    _inBackground = false;
    stopCalls = 0;
  }

  @override
  Future<void> setAppInBackground(bool inBackground) async {
    _inBackground = inBackground;
    if (inBackground) {
      await stop();
    }
  }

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
    bool allowInBackground = false,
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
    bool allowInBackground = false,
  }) async {
    spoken.add(text);
    lastSpoken = text;
  }

  @override
  Future<void> speakAndWait(
    String text, {
    Duration timeout = const Duration(seconds: 12),
    bool allowInBackground = false,
  }) async {
    spoken.add(text);
    lastSpoken = text;
  }

  @override
  Future<void> stop() async {
    stopCalls++;
  }
}

class _HdRecordingFakeRtcEngine implements RtcEngine {
  RtcEngineEventHandler? handler;
  VideoEncoderConfiguration? capturedEncoderConfig;
  CameraCapturerConfiguration? capturedCapturerConfig;
  bool? capturedDenoiserEnabled;
  VideoDenoiserOptions? capturedDenoiserOptions;
  AudioProfileType? capturedAudioProfile;
  AudioScenarioType? capturedAudioScenario;
  bool? capturedDefaultSpeakerphone;
  bool? capturedEnableSpeakerphone;

  int enableVideoCalls = 0;
  int enableLocalVideoTrueCalls = 0;
  int startPreviewCalls = 0;
  int leaveCalls = 0;
  int releaseCalls = 0;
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
  Future<void> setAudioProfile({
    required AudioProfileType profile,
    AudioScenarioType scenario = AudioScenarioType.audioScenarioDefault,
  }) async {
    capturedAudioProfile = profile;
    capturedAudioScenario = scenario;
  }

  @override
  Future<void> setDefaultAudioRouteToSpeakerphone(
    bool defaultToSpeaker,
  ) async {
    capturedDefaultSpeakerphone = defaultToSpeaker;
  }

  @override
  Future<void> setEnableSpeakerphone(bool speakerOn) async {
    capturedEnableSpeakerphone = speakerOn;
  }

  @override
  Future<void> enableVideo() async {
    enableVideoCalls++;
  }

  @override
  Future<void> disableVideo() async {}

  @override
  Future<void> enableLocalVideo(bool enabled) async {
    if (enabled) enableLocalVideoTrueCalls++;
  }

  @override
  Future<void> setVideoEncoderConfiguration(
    VideoEncoderConfiguration config,
  ) async {
    capturedEncoderConfig = config;
  }

  @override
  Future<void> setCameraCapturerConfiguration(
    CameraCapturerConfiguration config,
  ) async {
    capturedCapturerConfig = config;
  }

  @override
  Future<void> setVideoDenoiserOptions({
    required bool enabled,
    required VideoDenoiserOptions options,
    MediaSourceType type = MediaSourceType.primaryCameraSource,
  }) async {
    capturedDenoiserEnabled = enabled;
    capturedDenoiserOptions = options;
  }

  @override
  Future<void> startPreview({
    VideoSourceType sourceType = VideoSourceType.videoSourceCameraPrimary,
  }) async {
    startPreviewCalls++;
  }

  @override
  Future<void> stopPreview({
    VideoSourceType sourceType = VideoSourceType.videoSourceCameraPrimary,
  }) async {}

  @override
  Future<void> setCloudProxy(CloudProxyType proxyType) async {}

  @override
  Future<void> joinChannel({
    required String token,
    required String channelId,
    required int uid,
    required ChannelMediaOptions options,
  }) async {
    _lastChannelId = channelId;
  }

  @override
  Future<void> leaveChannel({LeaveChannelOptions? options}) async {
    leaveCalls++;
    handler?.onConnectionStateChanged?.call(
      RtcConnection(channelId: _lastChannelId ?? 'ch_hd', localUid: 0),
      ConnectionStateType.connectionStateDisconnected,
      ConnectionChangedReasonType.connectionChangedLeaveChannel,
    );
  }

  @override
  Future<void> release({bool sync = false}) async {
    releaseCalls++;
  }

  @override
  Future<void> muteLocalAudioStream(bool mute) async {}

  @override
  Future<void> setCameraTorchOn(bool isOn) async {}

  @override
  Future<void> switchCamera() async {}

  @override
  Future<void> renewToken(String token) async {}

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

LiveHelpCallService _buildTestCallService({
  required _HdRecordingFakeRtcEngine engine,
  required _FakeTtsHapticService tts,
  List<({String requestId, HelpRequestStatus status})>? statusUpdates,
}) {
  final mockHttp = MockClient((_) async {
    return http.Response(
      jsonEncode(<String, dynamic>{'token': 'hd_test_token_123'}),
      200,
    );
  });
  return LiveHelpCallService(
    tts: tts,
    httpClient: mockHttp,
    engineFactory: () => engine,
    permissionChecker: ({required bool requireCamera}) async => true,
    permissionStatusChecker: ({required bool requireCamera}) async => true,
    beforeJoinAudioCleanup: () async {},
    wakelockHandler: (_) async {},
    statusUpdater: (reqId, status) async {
      statusUpdates?.add((requestId: reqId, status: status));
    },
    tokenServerUrlOverride: 'https://test.basira.local',
    directAttemptTimeout: const Duration(seconds: 30),
    proxyAttemptTimeout: const Duration(seconds: 30),
  );
}

HelpRequestModel _makeRequest({
  required String requestId,
  String channelId = 'ch_hd_1',
  String blindUserId = 'blind_uid_1',
  String familyId = 'fam_hd_1',
  String callerName = 'سالم',
  HelpRequestStatus status = HelpRequestStatus.blindApproved,
  String? acceptedByUserId = 'helper_uid_1',
  String? acceptedByName = 'أحمد',
  DateTime? now,
}) {
  final ts = now ?? DateTime.now();
  return HelpRequestModel(
    requestId: requestId,
    blindUserId: blindUserId,
    familyId: familyId,
    callerName: callerName,
    status: status,
    acceptedByUserId: acceptedByUserId,
    acceptedByName: acceptedByName,
    agoraChannelId: channelId,
    isFaceBlurEnabled: true,
    createdAt: ts,
    expiresAt: ts.add(const Duration(minutes: 5)),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final familyService = FamilyHelpService.instance;
  LiveHelpCallService? activeTestCallService;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    activeTestCallService?.dispose();
    activeTestCallService = null;
    familyService.setCallServiceForTesting(null);
    familyService.resetGlobalIncomingCallTesting();
    familyService.resetLocationTesting();
    await AppSettings.instance.setThemePreference(AppThemePreference.dark);
    VoiceCommandRouter.instance.configureCallActions(
      onEndActiveCall: FamilyHelpService.instance.endActiveCallByVoice,
    );
  });

  // ===========================================================================
  // Part A: Global Incoming-Call Listener Lifecycle & Remote Dismissal
  // ===========================================================================
  group('Part A: Global incoming-call listener lifecycle & auto-dismissal', () {
    test(
      'detaches cleanly when availability is toggled OFF or on sign-out, and re-attaches when ON',
      () async {
        final now = DateTime(2026, 12, 6, 14, 0);
        final controller =
            StreamController<List<HelpRequestModel>>.broadcast();
        final alerts = <IncomingHelpCallAlert>[];
        final sub = familyService.incomingHelpCalls.listen(alerts.add);

        familyService.configureGlobalIncomingCallTesting(
          uid: 'helper_avail_1',
          familyId: 'fam_avail_1',
          isAvailable: true,
          incomingRequestsStream: (_) => controller.stream,
          nowProvider: () => now,
        );
        expect(familyService.isGlobalIncomingCallListenerActive, isTrue);

        // Toggle OFF -> listener detaches cleanly and ignores incoming requests.
        await familyService.setAvailability(false);
        expect(familyService.isGlobalIncomingCallListenerActive, isFalse);

        controller.add(<HelpRequestModel>[
          _makeRequest(
            requestId: 'req_while_off',
            familyId: 'fam_avail_1',
            status: HelpRequestStatus.pending,
            acceptedByUserId: null,
            acceptedByName: null,
            now: now,
          ),
        ]);
        await Future<void>.delayed(Duration.zero);
        expect(alerts, isEmpty);

        // Toggle ON -> listener re-attaches cleanly and receives new calls.
        await familyService.setAvailability(true);
        expect(familyService.isGlobalIncomingCallListenerActive, isTrue);

        controller.add(<HelpRequestModel>[
          _makeRequest(
            requestId: 'req_while_on',
            familyId: 'fam_avail_1',
            status: HelpRequestStatus.pending,
            acceptedByUserId: null,
            acceptedByName: null,
            now: now,
          ),
        ]);
        await Future<void>.delayed(Duration.zero);
        expect(alerts, hasLength(1));
        expect(alerts.first.request.requestId, 'req_while_on');

        // Sign-out -> listener detaches cleanly.
        familyService.handleAuthUserChanged(null);
        expect(familyService.isGlobalIncomingCallListenerActive, isFalse);

        await sub.cancel();
        await controller.close();
      },
    );

    testWidgets(
      'opens IncomingHelpRequestSheet over SettingsScreen and auto-dismisses when remotely cancelled or accepted by another helper',
      (WidgetTester tester) async {
        final now = DateTime.now();
        final controller =
            StreamController<List<HelpRequestModel>>.broadcast();

        familyService.configureGlobalIncomingCallTesting(
          uid: 'helper_settings_1',
          familyId: 'fam_settings_1',
          isAvailable: true,
          incomingRequestsStream: (_) => controller.stream,
          nowProvider: () => now,
        );

        await tester.pumpWidget(const ShiraaApp(showSplash: false));
        await tester.pump();

        // Navigate away from HomeScreen to SettingsScreen.
        ShiraaApp.navigatorKey.currentState!.push(
          MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
        );
        await tester.pumpAndSettle();
        expect(find.byType(SettingsScreen), findsOneWidget);

        // 1) Push pending call -> opens over SettingsScreen.
        final req1 = _makeRequest(
          requestId: 'req_cancel_live_1',
          familyId: 'fam_settings_1',
          callerName: 'يوسف',
          status: HelpRequestStatus.pending,
          acceptedByUserId: null,
          acceptedByName: null,
          now: now,
        );
        controller.add(<HelpRequestModel>[req1]);
        await tester.pumpAndSettle();
        expect(find.byType(IncomingHelpRequestSheet), findsOneWidget);
        expect(find.text('يوسف'), findsOneWidget);

        // Remote caller cancels -> sheet shows cancelled message and auto-dismisses.
        controller.add(<HelpRequestModel>[
          _makeRequest(
            requestId: 'req_cancel_live_1',
            familyId: 'fam_settings_1',
            callerName: 'يوسف',
            status: HelpRequestStatus.cancelled,
            acceptedByUserId: null,
            acceptedByName: null,
            now: now,
          ),
        ]);
        await tester.pump();
        await tester.pump();
        expect(find.text('تم إلغاء طلب المساعدة.'), findsOneWidget);

        // Wait for the 900ms auto-dismiss timer + route animation.
        await tester.pump(const Duration(milliseconds: 1100));
        await tester.pumpAndSettle();
        expect(find.byType(IncomingHelpRequestSheet), findsNothing);
        expect(find.byType(SettingsScreen), findsOneWidget);

        // 2) Push a second call, then another helper accepts it -> stops ringing & auto-dismisses.
        final req2 = _makeRequest(
          requestId: 'req_taken_other_2',
          familyId: 'fam_settings_1',
          callerName: 'ليلى',
          status: HelpRequestStatus.pending,
          acceptedByUserId: null,
          acceptedByName: null,
          now: now,
        );
        controller.add(<HelpRequestModel>[req2]);
        await tester.pumpAndSettle();
        expect(find.byType(IncomingHelpRequestSheet), findsOneWidget);

        controller.add(<HelpRequestModel>[
          _makeRequest(
            requestId: 'req_taken_other_2',
            familyId: 'fam_settings_1',
            callerName: 'ليلى',
            status: HelpRequestStatus.accepted,
            acceptedByUserId: 'other_helper_uid',
            acceptedByName: 'عمر',
            now: now,
          ),
        ]);
        await tester.pump();
        await tester.pump();
        expect(
          find.text('تقدم عمر لمساعدة ليلى'),
          findsOneWidget,
        );

        await tester.pump(const Duration(milliseconds: 1100));
        await tester.pumpAndSettle();
        expect(find.byType(IncomingHelpRequestSheet), findsNothing);

        await controller.close();
      },
    );
  });

  // ===========================================================================
  // Part B: Minimizable Active Call + Floating Return Button + Voice Hang-Up
  // ===========================================================================
  group('Part B: Minimizable call, floating return button & voice hang-up', () {
    testWidgets(
      'minimizing BlindActiveCallScreen keeps Agora alive, renders accessible floating button across Light/Dark/High Contrast themes, and returns to call on tap',
      (WidgetTester tester) async {
        final engine = _HdRecordingFakeRtcEngine();
        final tts = _FakeTtsHapticService();
        final callService = _buildTestCallService(engine: engine, tts: tts);
        activeTestCallService = callService;
        familyService.setCallServiceForTesting(callService);

        final req = _makeRequest(
          requestId: 'req_min_blind_1',
          channelId: 'ch_min_blind_1',
        );
        await callService.joinAsBlindUser(
          channelId: req.agoraChannelId,
          appId: 'test_agora_app_id',
          requestId: req.requestId,
          helperName: 'أحمد',
          alreadyApproved: true,
        );
        engine.handler?.onJoinChannelSuccess?.call(
          RtcConnection(channelId: req.agoraChannelId, localUid: 0),
          10,
        );
        await tester.pump();

        await tester.pumpWidget(const ShiraaApp(showSplash: false));
        await tester.pump();

        // Push BlindActiveCallScreen -> floating return pill must be hidden while visible.
        ShiraaApp.navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => BlindActiveCallScreen(request: req),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();

        expect(find.byType(BlindActiveCallScreen), findsOneWidget);
        expect(callService.hasActiveCall, isTrue);
        expect(callService.isCallScreenVisible, isTrue);
        expect(
          find.byKey(ShiraaApp.floatingActiveCallButtonKey),
          findsNothing,
        );

        // Tap AppBar back/minimize button -> pops back to HomeScreen WITHOUT disconnecting Agora!
        await tester.tap(find.byType(FamilyBackButton));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();

        expect(find.byType(BlindActiveCallScreen), findsNothing);
        expect(find.text('استكشاف المحيط'), findsOneWidget);
        expect(callService.hasActiveCall, isTrue);
        expect(callService.isCallScreenVisible, isFalse);
        expect(engine.leaveCalls, 0);
        expect(engine.releaseCalls, 0);

        // Verify floating return button is visible at TOP with exact Arabic label & Semantics.
        final floatingFinder = find.byKey(
          ShiraaApp.floatingActiveCallButtonKey,
        );
        expect(floatingFinder, findsOneWidget);
        expect(find.text('مكالمة عون جارية • اضغط للعودة'), findsOneWidget);

        final topLeft = tester.getTopLeft(floatingFinder);
        expect(topLeft.dy, lessThan(140));

        final semanticsHandle = tester.ensureSemantics();
        final semNode = tester.getSemantics(floatingFinder);
        expect(
          semNode.label,
          contains('مكالمة عون جارية، اضغط للعودة إلى المكالمة'),
        );
        expect(semNode.flagsCollection.isButton, isTrue);
        semanticsHandle.dispose();

        // Verify clean rendering across Light, Dark, and High Contrast themes.
        for (final pref in const <AppThemePreference>[
          AppThemePreference.light,
          AppThemePreference.dark,
          AppThemePreference.highContrast,
        ]) {
          await AppSettings.instance.setThemePreference(pref);
          await tester.pump(const Duration(milliseconds: 100));
          expect(floatingFinder, findsOneWidget);
          expect(tester.takeException(), isNull);
        }

        // Tap floating button -> returns directly into BlindActiveCallScreen without dropping Agora!
        await tester.tap(floatingFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();

        expect(find.byType(BlindActiveCallScreen), findsOneWidget);
        expect(callService.hasActiveCall, isTrue);
        expect(callService.isCallScreenVisible, isTrue);
        expect(engine.leaveCalls, 0);
        expect(engine.releaseCalls, 0);
        expect(floatingFinder, findsNothing);
      },
    );

    testWidgets(
      'minimizing HelperLiveVideoScreen via system Back keeps Agora alive, shows floating return button, and tapping returns to HelperLiveVideoScreen',
      (WidgetTester tester) async {
        final engine = _HdRecordingFakeRtcEngine();
        final tts = _FakeTtsHapticService();
        final callService = _buildTestCallService(engine: engine, tts: tts);
        activeTestCallService = callService;
        familyService.setCallServiceForTesting(callService);

        final req = _makeRequest(
          requestId: 'req_min_helper_1',
          channelId: 'ch_min_helper_1',
          callerName: 'سالم',
        );
        await callService.joinAsFamilyHelper(
          channelId: req.agoraChannelId,
          appId: 'test_agora_app_id',
          requestId: req.requestId,
          peerName: 'سالم',
        );
        engine.handler?.onJoinChannelSuccess?.call(
          RtcConnection(channelId: req.agoraChannelId, localUid: 0),
          12,
        );
        await tester.pump();

        await tester.pumpWidget(const ShiraaApp(showSplash: false));
        await tester.pump();

        ShiraaApp.navigatorKey.currentState!.push(
          MaterialPageRoute<void>(
            builder: (_) => HelperLiveVideoScreen(
              request: req,
              blindUserName: 'سالم',
            ),
          ),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();

        expect(find.byType(HelperLiveVideoScreen), findsOneWidget);
        expect(
          find.byKey(ShiraaApp.floatingActiveCallButtonKey),
          findsNothing,
        );

        // Simulate system Back press (PopScope.onPopInvokedWithResult -> _minimizeCall).
        await ShiraaApp.navigatorKey.currentState!.maybePop();
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();

        expect(find.byType(HelperLiveVideoScreen), findsNothing);
        expect(callService.hasActiveCall, isTrue);
        expect(callService.isCallScreenVisible, isFalse);
        expect(engine.leaveCalls, 0);
        expect(engine.releaseCalls, 0);

        final floatingFinder = find.byKey(
          ShiraaApp.floatingActiveCallButtonKey,
        );
        expect(floatingFinder, findsOneWidget);

        // Tap floating button -> returns directly into HelperLiveVideoScreen.
        await tester.tap(floatingFinder);
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump();

        expect(find.byType(HelperLiveVideoScreen), findsOneWidget);
        expect(callService.hasActiveCall, isTrue);
        expect(callService.isCallScreenVisible, isTrue);
        expect(engine.leaveCalls, 0);
        expect(floatingFinder, findsNothing);
      },
    );

    test(
      'VoiceCommandRouter parses Arabic call hang-up commands and announces تم إنهاء المكالمة',
      () async {
        final spoken = <String>[];
        var endedByVoice = false;
        var hasCall = true;

        final router = VoiceCommandRouter(
          onStopTts: () async {},
          onSpeak: (msg) async => spoken.add(msg),
          onHaptic: (_) async {},
          onEndActiveCall: () async {
            if (!hasCall) return false;
            hasCall = false;
            endedByVoice = true;
            return true;
          },
        );

        const phrases = <String>[
          'انهي المكالمة',
          'أنهِ المكالمة',
          'اغلق المكالمة',
          'الغي المكالمة',
          'اقفل المكالمة',
          'إنهاء المكالمة',
          'ألغِ المكالمة',
          'سكر المكالمة',
          'اقفل الخط',
          'انهي الاتصال',
        ];
        for (final phrase in phrases) {
          expect(
            router.parse(phrase),
            VoiceCommandIntent.endActiveCall,
            reason: 'Expected "$phrase" to parse as endActiveCall',
          );
        }

        // Execute while call is active -> ends call & speaks "تم إنهاء المكالمة".
        final resActive = await router.handleVoiceInput('انهي المكالمة');
        expect(resActive.handled, isTrue);
        expect(resActive.intent, VoiceCommandIntent.endActiveCall);
        expect(endedByVoice, isTrue);
        expect(spoken.last, 'تم إنهاء المكالمة');

        // Execute when no call is active -> speaks graceful notice.
        final resIdle = await router.handleVoiceInput('اقفل المكالمة');
        expect(resIdle.handled, isTrue);
        expect(spoken.last, 'لا توجد مكالمة جارية حالياً.');
      },
    );

    testWidgets(
      'Voice hang-up via ShiraaApp terminates minimized active call from HomeScreen and immediately hides floating button',
      (WidgetTester tester) async {
        final engine = _HdRecordingFakeRtcEngine();
        final tts = _FakeTtsHapticService();
        final statusUpdates = <({String requestId, HelpRequestStatus status})>[];
        final callService = _buildTestCallService(
          engine: engine,
          tts: tts,
          statusUpdates: statusUpdates,
        );
        activeTestCallService = callService;
        familyService.setCallServiceForTesting(callService);

        final req = _makeRequest(
          requestId: 'req_voice_end_1',
          channelId: 'ch_voice_end_1',
        );
        await callService.joinAsBlindUser(
          channelId: req.agoraChannelId,
          appId: 'test_agora_app_id',
          requestId: req.requestId,
          helperName: 'أحمد',
          alreadyApproved: true,
        );
        engine.handler?.onJoinChannelSuccess?.call(
          RtcConnection(channelId: req.agoraChannelId, localUid: 0),
          15,
        );
        callService.registerActiveCallMetadata(
          ActiveCallMetadata(
            request: req,
            isBlindUser: true,
            peerName: 'أحمد',
          ),
        );
        callService.setCallScreenVisible(false);

        await tester.pumpWidget(const ShiraaApp(showSplash: false));
        await tester.pump();

        expect(
          find.byKey(ShiraaApp.floatingActiveCallButtonKey),
          findsOneWidget,
        );

        // Trigger global voice hang-up command while minimized on HomeScreen!
        final result = await tester.runAsync(
          () => VoiceCommandRouter.instance.handleVoiceInput('أنهِ المكالمة'),
        );
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        expect(result, isNotNull);
        expect(result!.handled, isTrue);
        expect(result.intent, VoiceCommandIntent.endActiveCall);
        expect(result.feedbackMessage, 'تم إنهاء المكالمة');
        expect(callService.hasActiveCall, isFalse);
        expect(engine.leaveCalls, 1);
        expect(engine.releaseCalls, 1);
        expect(
          statusUpdates.any(
            (u) =>
                u.requestId == 'req_voice_end_1' &&
                u.status == HelpRequestStatus.ended,
          ),
          isTrue,
        );
        expect(
          find.byKey(ShiraaApp.floatingActiveCallButtonKey),
          findsNothing,
        );
      },
    );
  });

  // ===========================================================================
  // Part C: 720p HD Agora Video Quality + Denoiser + Speech Audio + Render Fit
  // ===========================================================================
  group('Part C: 720p HD Agora quality, denoiser, speech audio & non-stretched remote view', () {
    test(
      'joinAsBlindUser configures 1280x720@20fps maintainQuality encoder, 720p rear camera capturer, fast denoiser, and speech speakerphone audio',
      () async {
        final engine = _HdRecordingFakeRtcEngine();
        final tts = _FakeTtsHapticService();
        final callService = _buildTestCallService(engine: engine, tts: tts);
        activeTestCallService = callService;

        await callService.joinAsBlindUser(
          channelId: 'ch_hd_verify',
          appId: 'test_agora_app_id',
          requestId: 'req_hd_verify',
          helperName: 'أحمد',
          alreadyApproved: true,
        );

        // Video encoder: 1280x720, 20fps, standardBitrate, maintainQuality, adaptive orientation.
        final enc = engine.capturedEncoderConfig;
        expect(enc, isNotNull);
        expect(enc!.dimensions?.width, 1280);
        expect(enc.dimensions?.height, 720);
        expect(enc.frameRate, 20);
        expect(enc.bitrate, standardBitrate);
        expect(
          enc.degradationPreference,
          DegradationPreference.maintainQuality,
        );
        expect(
          enc.orientationMode,
          OrientationMode.orientationModeAdaptive,
        );

        // Camera capturer: rear 1280x720 @ 20fps.
        final cap = engine.capturedCapturerConfig;
        expect(cap, isNotNull);
        expect(cap!.cameraDirection, CameraDirection.cameraRear);
        expect(cap.format?.width, 1280);
        expect(cap.format?.height, 720);
        expect(cap.format?.fps, 20);

        // Fast video denoiser enabled.
        expect(engine.capturedDenoiserEnabled, isTrue);
        expect(
          engine.capturedDenoiserOptions?.level,
          VideoDenoiserLevel.videoDenoiserLevelFast,
        );
        expect(
          engine.capturedDenoiserOptions?.mode,
          VideoDenoiserMode.videoDenoiserAuto,
        );

        // Speech-optimized audio + speakerphone.
        expect(
          engine.capturedAudioProfile,
          AudioProfileType.audioProfileSpeechStandard,
        );
        expect(
          engine.capturedAudioScenario,
          AudioScenarioType.audioScenarioMeeting,
        );
        expect(engine.capturedDefaultSpeakerphone, isTrue);
        expect(engine.capturedEnableSpeakerphone, isTrue);

        expect(engine.enableVideoCalls, greaterThanOrEqualTo(1));
        expect(engine.startPreviewCalls, greaterThanOrEqualTo(1));
      },
    );

    testWidgets(
      'joinAsFamilyHelper configures speech audio and HelperLiveVideoScreen renders remote AgoraVideoView with RenderModeType.renderModeFit',
      (WidgetTester tester) async {
        final engine = _HdRecordingFakeRtcEngine();
        final tts = _FakeTtsHapticService();
        final callService = _buildTestCallService(engine: engine, tts: tts);
        activeTestCallService = callService;
        familyService.setCallServiceForTesting(callService);

        final req = _makeRequest(
          requestId: 'req_helper_fit_1',
          channelId: 'ch_helper_fit_1',
          callerName: 'سالم',
        );
        await callService.joinAsFamilyHelper(
          channelId: req.agoraChannelId,
          appId: 'test_agora_app_id',
          requestId: req.requestId,
          peerName: 'سالم',
        );

        expect(
          engine.capturedAudioProfile,
          AudioProfileType.audioProfileSpeechStandard,
        );
        expect(
          engine.capturedAudioScenario,
          AudioScenarioType.audioScenarioMeeting,
        );
        expect(engine.capturedDefaultSpeakerphone, isTrue);
        expect(engine.capturedEnableSpeakerphone, isTrue);

        // Simulate remote Blind broadcaster joining with uid 42.
        engine.handler?.onJoinChannelSuccess?.call(
          RtcConnection(channelId: req.agoraChannelId, localUid: 0),
          10,
        );
        engine.handler?.onUserJoined?.call(
          RtcConnection(channelId: req.agoraChannelId, localUid: 0),
          42,
          20,
        );
        await tester.pump();

        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: HelperLiveVideoScreen(
              request: req,
              blindUserName: 'سالم',
            ),
          ),
        );
        await tester.pump();

        final videoView = tester.widget<AgoraVideoView>(
          find.byType(AgoraVideoView),
        );
        expect(videoView.controller.canvas.uid, 42);
        expect(
          videoView.controller.canvas.renderMode,
          RenderModeType.renderModeFit,
        );

        final scaffold = tester.widget<Scaffold>(find.byType(Scaffold));
        expect(scaffold.backgroundColor, const Color(0xFF06111D));
      },
    );
  });
}
