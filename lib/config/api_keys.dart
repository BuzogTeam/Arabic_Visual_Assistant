class ApiKeys {
  // تُمرَّر المفاتيح السرية أثناء البناء عبر --dart-define بدون حفظها في الكود العام
  static const String geminiApiKey = String.fromEnvironment('GEMINI_API_KEY');
  static const String groqApiKey = String.fromEnvironment('GROQ_API_KEY');

  // إعدادات دائرة العون العائلي (Agora & Render)
  static const String agoraAppId = String.fromEnvironment(
    'AGORA_APP_ID',
    defaultValue: '143831af4ccc4a288d930ea67073246f',
  );
  static const String agoraTokenServerUrl =
      'https://baseer-agora-token.onrender.com/api/token';
  static const String pushDispatchUrl =
      'https://baseer-agora-token.onrender.com/send-push';
  static const String pushHealthUrl =
      'https://baseer-agora-token.onrender.com/health';
}
