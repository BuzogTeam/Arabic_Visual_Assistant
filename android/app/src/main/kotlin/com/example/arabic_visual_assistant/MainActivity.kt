package com.example.arabic_visual_assistant

import android.app.KeyguardManager
import android.content.Context
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.view.WindowManager
import androidx.annotation.Keep
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

@Keep
class MainActivity : FlutterActivity() {

    companion object {
        private const val CALL_CHANNEL = "com.example.arabic_visual_assistant/incoming_call"
    }

    private var callMethodChannel: MethodChannel? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // Create basira_incoming_call_v3 natively FIRST with IMPORTANCE_HIGH, VISIBILITY_PUBLIC,
        // bypassDnd, vibration, and raw/family_alert.wav before Flutter plugins initialize channels.
        IncomingCallNotificationHelper.ensureCallChannel(this)
        IncomingCallNotificationHelper.ensureStatusChannel(this)
        handleCallIntent(intent, deliverImmediately = false)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        callMethodChannel = MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            CALL_CHANNEL,
        ).also { channel ->
            channel.setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPendingCallAction" -> {
                        val pending = IncomingCallNotificationHelper.consumePendingAction(this)
                        result.success(pending)
                    }

                    "showIncomingCall" -> {
                        val requestId = call.argument<String>("requestId").orEmpty()
                        val callerName = call.argument<String>("callerName") ?: "أحد أفراد العائلة"
                        val channelId = call.argument<String>("channelId").orEmpty()
                        val familyId = call.argument<String>("familyId").orEmpty()
                        if (requestId.isNotEmpty()) {
                            IncomingCallNotificationHelper.showIncomingCall(
                                context = this,
                                requestId = requestId,
                                callerName = callerName,
                                channelId = channelId,
                                familyId = familyId,
                            )
                        }
                        result.success(true)
                    }

                    "dismissIncomingCall" -> {
                        val requestId = call.argument<String>("requestId")
                        IncomingCallNotificationHelper.cancelIncomingCall(this, requestId)
                        result.success(true)
                    }

                    "canUseFullScreenIntent" -> {
                        result.success(IncomingCallNotificationHelper.canUseFullScreenIntent(this))
                    }

                    "openFullScreenIntentSettings" -> {
                        result.success(openFullScreenIntentSettings())
                    }

                    else -> result.notImplemented()
                }
            }
        }
    }

    private fun openFullScreenIntentSettings(): Boolean {
        val packageUri = Uri.parse("package:$packageName")
        val targetIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            Intent(Settings.ACTION_MANAGE_APP_USE_FULL_SCREEN_INTENT, packageUri)
        } else {
            Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri)
        }.apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        }

        return try {
            startActivity(targetIntent)
            true
        } catch (_: Exception) {
            try {
                val fallback = Intent(Settings.ACTION_APPLICATION_DETAILS_SETTINGS, packageUri).apply {
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                }
                startActivity(fallback)
                true
            } catch (_: Exception) {
                false
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        handleCallIntent(intent, deliverImmediately = true)
    }

    private fun handleCallIntent(intent: Intent?, deliverImmediately: Boolean) {
        if (intent == null) return
        val action = intent.getStringExtra(IncomingCallNotificationHelper.EXTRA_CALL_ACTION)
            ?: return
        val requestId = intent.getStringExtra(IncomingCallNotificationHelper.EXTRA_REQUEST_ID)
            .orEmpty()
        val channelId = intent.getStringExtra(IncomingCallNotificationHelper.EXTRA_CHANNEL_ID)
            .orEmpty()
        if (requestId.isEmpty() && channelId.isEmpty()) return

        val callerName = intent.getStringExtra(IncomingCallNotificationHelper.EXTRA_CALLER_NAME)
            ?.takeIf { it.isNotBlank() }
            ?: "أحد أفراد العائلة"

        // Stop ringing & dismiss notification/lock-screen overlay immediately on Accept/Open.
        IncomingCallNotificationHelper.markNativeCallEvent(this, requestId, action)
        IncomingCallNotificationHelper.cancelIncomingCall(this, requestId)

        if (action == "accept") {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
                setShowWhenLocked(true)
                setTurnScreenOn(true)
            } else {
                @Suppress("DEPRECATION")
                window.addFlags(
                    WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                        WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON,
                )
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                val km = getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
                if (km != null && km.isKeyguardLocked) {
                    km.requestDismissKeyguard(this, null)
                }
            }
        }

        // Clear extra so activity recreation does not replay it.
        intent.removeExtra(IncomingCallNotificationHelper.EXTRA_CALL_ACTION)

        val payload = mapOf(
            "action" to action,
            "requestId" to requestId,
            "callerName" to callerName,
            "channelId" to channelId,
        )

        val channel = callMethodChannel
        if (deliverImmediately && channel != null) {
            channel.invokeMethod("onCallAction", payload)
        } else {
            IncomingCallNotificationHelper.savePendingAction(
                context = this,
                action = action,
                requestId = requestId,
                callerName = callerName,
                channelId = channelId,
            )
        }
    }
}
