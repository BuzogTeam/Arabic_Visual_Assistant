# LiteRT / TensorFlow Lite (YOLO11n)
-keep class org.tensorflow.lite.** { *; }
-keep class com.google.ai.edge.litert.** { *; }
-dontwarn org.tensorflow.lite.gpu.**
-dontwarn com.google.ai.edge.litert.**

# Basira native FCM incoming call stack & lock-screen components (never strip in Release APK)
-keep class com.example.arabic_visual_assistant.BasiraFirebaseMessagingService { *; }
-keep class com.example.arabic_visual_assistant.IncomingCallNotificationHelper { *; }
-keep class com.example.arabic_visual_assistant.IncomingCallActivity { *; }
-keep class com.example.arabic_visual_assistant.IncomingCallActionReceiver { *; }
-keep class com.example.arabic_visual_assistant.MainActivity { *; }
-keep class com.google.firebase.messaging.** { *; }
-keep class io.flutter.plugins.firebase.messaging.** { *; }
-keep class com.dexterous.flutterlocalnotifications.** { *; }
-dontwarn com.dexterous.flutterlocalnotifications.**

# CallKit / AndroidX NotificationCompat CallStyle
-keep class com.hiennv.flutter_callkit_incoming.** { *; }
-dontwarn com.hiennv.flutter_callkit_incoming.**
-keep class androidx.core.app.NotificationCompat$CallStyle { *; }
-keep class androidx.core.app.Person { *; }

# Agora RTC Engine & Iris native JNI bridge
-keep class io.agora.** { *; }
-keep class io.agora.iris.** { *; }
-keep class com.agora.** { *; }
-dontwarn io.agora.**
-dontwarn io.agora.iris.**

# Firebase Core, Auth, Cloud Firestore, gRPC & Play Services
-keepattributes Signature, InnerClasses, EnclosingMethod, *Annotation*
-keep class com.google.firebase.** { *; }
-keep class com.google.android.gms.** { *; }
-keep class io.flutter.plugins.firebase.** { *; }
-keep class io.grpc.** { *; }
-dontwarn com.google.firebase.**
-dontwarn io.grpc.**
-dontwarn kotlinx.coroutines.**
