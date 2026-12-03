import 'package:flutter/foundation.dart';
import 'package:speech_to_text/speech_to_text.dart';

/// أداة مساعدة لاختيار أفضل معرف لغة عربية متاح على الجهاز (أندرويد/iOS/ويب)
/// بدلاً من فرض معرف ثابت مثل `ar-SA` قد لا يكون مثبتاً على الجهاز.
class ArabicLocaleResolver {
  ArabicLocaleResolver._();

  static String _normalize(String id) => id.trim().toLowerCase().replaceAll('_', '-');

  static bool isArabicLocaleId(String? id) {
    if (id == null || id.trim().isEmpty) return false;
    final n = _normalize(id);
    return n == 'ar' || n.startsWith('ar-');
  }

  /// يختار أفضل معرف لغة عربية بالترتيب:
  /// 1. لغة النظام الحالية إن كانت عربية ومطابقة (أو مقبولة على الجهاز).
  /// 2. أول لغة `ar-SA` / `ar_SA` إن كانت ضمن اللغات المثبتة.
  /// 3. أي لغة عربية أخرى مثبتة (`ar`, `ar_*`, `ar-*`).
  /// 4. على الويب يعيد `'ar-SA'` كاحتياطي، وعلى أندرويد يعيد `null` ليستخدم المحرك لغته الافتراضية.
  static String? selectBestArabicLocale({
    required List<LocaleName> availableLocales,
    LocaleName? systemLocale,
    bool isWeb = kIsWeb,
  }) {
    // 1) تفضيل لغة النظام العربية إن كانت موجودة في قائمة اللغات المتاحة (أو القائمة فارغة).
    if (systemLocale != null && isArabicLocaleId(systemLocale.localeId)) {
      if (availableLocales.isEmpty) {
        return systemLocale.localeId;
      }
      final sysNorm = _normalize(systemLocale.localeId);
      for (final loc in availableLocales) {
        if (_normalize(loc.localeId) == sysNorm) {
          return loc.localeId;
        }
      }
      // إن كانت لغة النظام عربية لكن بمعرف مختلف قليلاً، نبحث عن أي عربية أخرى أدناه أو نعيدها.
      for (final loc in availableLocales) {
        if (isArabicLocaleId(loc.localeId)) {
          return loc.localeId;
        }
      }
      return systemLocale.localeId;
    }

    // 2) البحث عن ar-SA / ar_SA ضمن اللغات المتاحة على الجهاز.
    for (final loc in availableLocales) {
      if (_normalize(loc.localeId) == 'ar-sa') {
        return loc.localeId;
      }
    }

    // 3) أي لغة عربية متاحة على الجهاز (ar_EG, ar_AE, ar_JO, ar...).
    for (final loc in availableLocales) {
      if (isArabicLocaleId(loc.localeId)) {
        return loc.localeId;
      }
    }

    // 4) احتياطي آمن: الويب يستخدم ar-SA، أما أندرويد فيستخدم لغة المحرك الافتراضية (null).
    return isWeb ? 'ar-SA' : null;
  }

  /// يستعلم ديناميكياً من [speech] عن لغة النظام وقائمة اللغات المتاحة ويعيد أفضل معرف عربي.
  static Future<String?> resolveFromSpeech(SpeechToText speech) async {
    try {
      LocaleName? systemLocale;
      try {
        systemLocale = await speech.systemLocale();
      } catch (_) {}

      List<LocaleName> locales = const <LocaleName>[];
      try {
        locales = await speech.locales();
      } catch (e) {
        debugPrint('ArabicLocaleResolver: locales() failed: $e');
      }

      return selectBestArabicLocale(
        availableLocales: locales,
        systemLocale: systemLocale,
      );
    } catch (e) {
      debugPrint('ArabicLocaleResolver.resolveFromSpeech failed: $e');
      return kIsWeb ? 'ar-SA' : null;
    }
  }
}
