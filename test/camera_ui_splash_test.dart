import 'dart:convert';

import 'package:arabic_visual_assistant/core/widgets/accessible_widgets.dart';
import 'package:arabic_visual_assistant/features/cloud_ai/presentation/cloud_ask_screen.dart';
import 'package:arabic_visual_assistant/features/splash/presentation/splash_screen.dart';
import 'package:arabic_visual_assistant/features/vision/presentation/live_vision_screen.dart';
import 'package:arabic_visual_assistant/main.dart';
import 'package:arabic_visual_assistant/theme/app_theme.dart';
import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

/// Valid 1x1 PNG bytes for testing imported gallery image display.
final Uint8List _kSamplePngBytes = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNk+A8AAQUBAScY42YAAAAASUVORK5CYII=',
);

class _FakeCameraController implements CameraController {
  _FakeCameraController();

  final List<FlashMode> flashModesSet = <FlashMode>[];
  int takePictureCalls = 0;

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
  Future<XFile> takePicture() async {
    takePictureCalls++;
    return XFile.fromData(_kSamplePngBytes, name: 'captured.png');
  }

  @override
  Future<void> dispose() async {}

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

  group('CloudAskViewModel flash defaults (Auto-Flash disabled)', () {
    test(
      'sets FlashMode.off on init and before takePicture unless user enables flash explicitly',
      () async {
        final fakeCam = _FakeCameraController();
        final flashCalls = <FlashMode>[];

        final vm = CloudAskViewModel(
          permissionRequester: () async => true,
          cameraOpener: () async => fakeCam,
          flashModeSetter: (controller, mode) async {
            flashCalls.add(mode);
            await controller?.setFlashMode(mode);
            return true;
          },
        );

        await vm.init();
        expect(vm.torchEnabled, isFalse);
        expect(flashCalls, <FlashMode>[FlashMode.off]);

        // Capturing without manual flash keeps FlashMode.off right before takePicture()
        final captured1 = await vm.captureCurrentImage();
        expect(captured1, isNotNull);
        expect(fakeCam.takePictureCalls, 1);
        expect(flashCalls, <FlashMode>[FlashMode.off, FlashMode.off]);

        // User explicitly turns flash ON -> FlashMode.torch, and capture does NOT force off
        await vm.setFlashEnabled(true);
        expect(vm.torchEnabled, isTrue);
        expect(flashCalls.last, FlashMode.torch);

        final captured2 = await vm.captureCurrentImage();
        expect(captured2, isNotNull);
        expect(fakeCam.takePictureCalls, 2);
        expect(flashCalls.last, FlashMode.torch);

        // User explicitly turns flash OFF -> FlashMode.off
        await vm.setFlashEnabled(false);
        expect(vm.torchEnabled, isFalse);
        expect(flashCalls.last, FlashMode.off);

        vm.dispose();
      },
    );
  });

  group('Clean camera previews (zero overlays) & full-box imported photo', () {
    testWidgets(
      'CloudAskScreen keeps preview box 100% clean across all themes and fills imported photo edge-to-edge',
      (WidgetTester tester) async {
        for (final pref in AppThemePreference.values) {
          final vm = CloudAskViewModel(
            permissionRequester: () async => false,
          );
          vm.setSelectedImageForTesting(_kSamplePngBytes);

          await tester.pumpWidget(
            MaterialApp(
              theme: AppTheme.forPreference(pref),
              home: CloudAskScreen(viewModel: vm),
            ),
          );
          await tester.pump();

          final previewFinder = find.byKey(CloudAskScreen.previewContainerKey);
          expect(previewFinder, findsOneWidget);

          // Badge and 'الأوامر' button exist OUTSIDE the camera/image preview box
          expect(find.byType(AiBadge), findsOneWidget);
          expect(find.text('الأوامر'), findsOneWidget);
          expect(
            find.descendant(of: previewFinder, matching: find.byType(AiBadge)),
            findsNothing,
          );
          expect(
            find.descendant(
              of: previewFinder,
              matching: find.text('الأوامر'),
            ),
            findsNothing,
          );
          expect(
            find.descendant(
              of: previewFinder,
              matching: find.byType(Positioned),
            ),
            findsNothing,
          );

          // Imported image fills the entire preview box with BoxFit.cover
          final imageFinder = find.descendant(
            of: previewFinder,
            matching: find.byType(Image),
          );
          expect(imageFinder, findsOneWidget);
          final imageWidget = tester.widget<Image>(imageFinder);
          expect(imageWidget.fit, BoxFit.cover);
          expect(imageWidget.width, double.infinity);
          expect(imageWidget.height, double.infinity);

          final previewSize = tester.getSize(previewFinder);
          final imageSize = tester.getSize(imageFinder);
          expect(imageSize, previewSize);

          await tester.pumpWidget(const SizedBox.shrink());
          vm.dispose();
        }
      },
    );

    testWidgets(
      'LiveVisionScreen relocates status badge outside camera preview box',
      (WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: AppTheme.dark,
            home: const LiveVisionScreen(autoStartScan: false),
          ),
        );
        await tester.pump();

        final previewFinder = find.byKey(LiveVisionScreen.previewContainerKey);
        expect(previewFinder, findsOneWidget);

        // Status badge is outside the camera box — zero Positioned overlays inside
        expect(find.byType(AiBadge), findsOneWidget);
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
      },
    );
  });

  group('Fast SplashScreen preserving Baseer branding', () {
    testWidgets(
      'SplashScreen shows BasiraLogoMark and transitions to HomeScreen within <= 800ms',
      (WidgetTester tester) async {
        expect(
          SplashScreen.defaultSplashDuration.inMilliseconds,
          lessThanOrEqualTo(800),
        );

        await tester.pumpWidget(const ShiraaApp(showSplash: true));
        await tester.pump();

        expect(find.byType(BasiraLogoMark), findsOneWidget);
        expect(find.text('بصيرة'), findsOneWidget);
        expect(find.text('مساعدك البصري الذكي'), findsOneWidget);

        // Transitions promptly within 800ms
        await tester.pump(const Duration(milliseconds: 600));
        await tester.pump(const Duration(milliseconds: 250));
        await tester.pumpAndSettle();

        expect(find.text('استكشاف المحيط'), findsOneWidget);
        expect(find.text('اسأل المساعد الذكي'), findsOneWidget);
      },
    );
  });
}
