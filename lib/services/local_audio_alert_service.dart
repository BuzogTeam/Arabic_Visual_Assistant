import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/foundation.dart';

import '../core/services/tts_haptic_service.dart';
import 'tts_service.dart';

class LocalAudioAlertService {
  final AudioPlayer _audioPlayer;
  final bool isEmergencyCallAlert;

  static final Set<LocalAudioAlertService> _nonCallInstances =
      <LocalAudioAlertService>{};
  static int _stopAllNonCallCount = 0;

  @visibleForTesting
  static int get stopAllNonCallCount => _stopAllNonCallCount;

  @visibleForTesting
  static void resetStopCounterForTesting() {
    _stopAllNonCallCount = 0;
  }

  LocalAudioAlertService({
    AudioPlayer? audioPlayer,
    this.isEmergencyCallAlert = false,
  }) : _audioPlayer = audioPlayer ?? AudioPlayer() {
    if (!isEmergencyCallAlert) {
      _nonCallInstances.add(this);
    }
  }

  /// يوقف جميع التنبيهات الصوتية غير الطارئة فوراً عند انتقال التطبيق للخلفية
  /// دون المساس برنين مكالمات الطوارئ الواردة (`isEmergencyCallAlert: true`).
  static Future<void> stopAllNonCallAlerts() async {
    _stopAllNonCallCount++;
    final instances = List<LocalAudioAlertService>.of(_nonCallInstances);
    for (final instance in instances) {
      await instance.stop();
    }
  }

  /// تشغيل ملف صوتي محلي من مجلد assets/audio/
  /// [assetPath] مثال: 'assets/audio/listen_start.wav'
  /// يُرجع true عند النجاح و false عند الفشل (مع استمرار عمل التطبيق).
  Future<bool> playAlert(String assetPath) async {
    if (!isEmergencyCallAlert && TtsHapticService.instance.isAppInBackground) {
      return false;
    }
    try {
      await _audioPlayer.stop();
      await _audioPlayer
          .setSource(AssetSource(assetPath.replaceFirst('assets/', '')));
      await _audioPlayer.resume();
      // انتظار قصير حتى ينتهي تشغيل التنبيه (أقصى 2 ثانية)
      await _waitForCompletion();
      return true;
    } catch (e) {
      debugPrint('تعذر تشغيل التنبيه الصوتي ($assetPath): $e');
      return false;
    }
  }

  /// دالة مساعدة: تشغّل التنبيه الصوتي المحلي أولاً ثم تنطق النص عبر TtsService.
  Future<void> playAlertThenSpeak(
    String alertAsset,
    String text,
    TtsService ttsService,
  ) async {
    await playAlert(alertAsset);
    await ttsService.speak(text);
  }

  /// انتظار انتهاء تشغيل الصوت الحالي (أقصى 2 ثانية لتجنب التعليق)
  Future<void> _waitForCompletion() async {
    try {
      await _audioPlayer.onPlayerComplete.first.timeout(
        const Duration(seconds: 2),
        onTimeout: () => null,
      );
    } catch (_) {
      // تجاهل أي خطأ أثناء الانتظار لضمان استمرار التطبيق
    }
  }

  /// إيقاف أي تنبيه صوتي جارٍ فوراً (مثلاً عند إلغاء طلب مساعدة).
  Future<void> stop() async {
    try {
      await _audioPlayer.stop();
    } catch (e) {
      debugPrint('خطأ أثناء إيقاف التنبيه الصوتي: $e');
    }
  }

  /// تحرير الموارد عند عدم الحاجة
  Future<void> dispose() async {
    _nonCallInstances.remove(this);
    try {
      await _audioPlayer.dispose();
    } catch (e) {
      debugPrint('خطأ أثناء تحرير مشغل الصوت: $e');
    }
  }
}
