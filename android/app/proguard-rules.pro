# LiteRT / TensorFlow Lite (YOLO11n)
-keep class org.tensorflow.lite.** { *; }
-keep class com.google.ai.edge.litert.** { *; }
-dontwarn org.tensorflow.lite.gpu.**
-dontwarn com.google.ai.edge.litert.**

# OneSignal background NotificationServiceExtension & Basira incoming call stack
-keep class com.example.arabic_visual_assistant.BasiraNotificationServiceExtension { *; }
-keep class com.example.arabic_visual_assistant.IncomingCallActivity { *; }
-keep class com.example.arabic_visual_assistant.IncomingCallActionReceiver { *; }
-keep class com.example.arabic_visual_assistant.IncomingCallNotificationHelper { *; }
-keep class com.onesignal.** { *; }
-dontwarn com.onesignal.**

# Agora RTC Engine & Iris native bridge
-keep class io.agora.** { *; }
-dontwarn io.agora.**
