package com.example.arabic_visual_assistant

import android.app.ActivityManager
import android.app.KeyguardManager
import android.content.Context
import android.os.PowerManager
import android.util.Log
import androidx.annotation.Keep
import com.google.firebase.messaging.RemoteMessage
import io.flutter.plugins.firebase.messaging.FlutterFirebaseMessagingService

/**
 * Native high-priority FCM interceptor for Basira Family Aid Circle.
 *
 * Extends [FlutterFirebaseMessagingService] so `onNewToken` continues forwarding
 * refreshed FCM tokens to Flutter's `FirebaseMessaging.instance.onTokenRefresh`,
 * while intercepting data-only incoming call & call-status pushes natively in <200ms
 * even when the Flutter app is completely terminated and the phone screen is locked/off.
 */
@Keep
class BasiraFirebaseMessagingService : FlutterFirebaseMessagingService() {

    companion object {
        private const val TAG = "BasiraFcmService"
    }

    override fun onNewToken(token: String) {
        super.onNewToken(token)
        Log.d(TAG, "FCM token refreshed natively (length=${token.length})")
    }

    override fun onMessageReceived(remoteMessage: RemoteMessage) {
        super.onMessageReceived(remoteMessage)
        val data = remoteMessage.data
        if (data.isEmpty()) return

        val rawType = (
            data["type"]
                ?: data["callState"]
                ?: data["call_state"]
                ?: data["status"]
            ).orEmpty().trim().lowercase()
        val rawStatus = data["status"].orEmpty().trim().lowercase()
        val requestedChannelId = (
            data["android_channel_id"]
                ?: IncomingCallNotificationHelper.CHANNEL_ID
            ).trim().ifEmpty { IncomingCallNotificationHelper.CHANNEL_ID }

        val requestId = (data["requestId"] ?: data["request_id"]).orEmpty().trim()
        val channelName = (
            data["channelName"]
                ?: data["agoraChannelId"]
                ?: data["agora_channel_id"]
                ?: data["channelId"]
                ?: data["channel_id"]
            ).orEmpty().trim()
        val callerName = (
            data["callerName"]
                ?: data["caller_name"]
                ?: data["peerName"]
                ?: data["senderName"]
                ?: remoteMessage.notification?.title
            ).orEmpty().trim().ifEmpty { "أحد أفراد العائلة" }
        val familyId = (data["familyId"] ?: data["family_id"]).orEmpty().trim()
        val fallbackBody = (
            data["body"]
                ?: data["message"]
                ?: remoteMessage.notification?.body
            ).orEmpty().trim()

        Log.d(
            TAG,
            "Native FCM received type=$rawType status=$rawStatus requestId=$requestId " +
                "channel=$channelName caller=$callerName androidChannel=$requestedChannelId",
        )

        when (rawType) {
            "incoming_call", "help_request", "ringing", "incoming", "pending" -> {
                if (rawStatus == "cancelled" ||
                    rawStatus == "canceled" ||
                    rawStatus == "ended" ||
                    rawStatus == "timeout" ||
                    rawStatus == "declined"
                ) {
                    handleTerminalCallStatus(
                        requestId = requestId,
                        state = if (rawStatus == "timeout") "missed" else rawStatus,
                        callerName = callerName,
                        fallbackBody = fallbackBody,
                    )
                    return
                }
                handleIncomingCall(
                    requestId = requestId,
                    callerName = callerName,
                    channelName = channelName,
                    familyId = familyId,
                )
            }

            "call_active", "active", "connected" -> {
                IncomingCallNotificationHelper.markNativeCallEvent(
                    applicationContext,
                    requestId,
                    "active",
                )
                IncomingCallNotificationHelper.cancelIncomingCall(applicationContext, requestId)
            }

            "call_cancelled", "help_cancelled", "cancelled", "canceled" -> {
                handleTerminalCallStatus(
                    requestId = requestId,
                    state = "cancelled",
                    callerName = callerName,
                    fallbackBody = fallbackBody,
                )
            }

            "call_ended", "help_ended", "ended" -> {
                handleTerminalCallStatus(
                    requestId = requestId,
                    state = "ended",
                    callerName = callerName,
                    fallbackBody = fallbackBody,
                )
            }

            "call_missed", "help_missed", "missed", "timeout", "call_timeout" -> {
                handleTerminalCallStatus(
                    requestId = requestId,
                    state = "missed",
                    callerName = callerName,
                    fallbackBody = fallbackBody,
                )
            }

            "help_accepted", "accepted_by_other" -> {
                handleTerminalCallStatus(
                    requestId = requestId,
                    state = "accepted_by_other",
                    callerName = callerName,
                    fallbackBody = fallbackBody,
                )
            }

            else -> {
                if (requestId.isNotEmpty() && channelName.isNotEmpty() &&
                    rawType != "location_share" &&
                    rawType != "location_shared" &&
                    rawType != "shared_location"
                ) {
                    handleIncomingCall(
                        requestId = requestId,
                        callerName = callerName,
                        channelName = channelName,
                        familyId = familyId,
                    )
                }
            }
        }
    }

    private fun handleIncomingCall(
        requestId: String,
        callerName: String,
        channelName: String,
        familyId: String,
    ) {
        if (requestId.isEmpty() && channelName.isEmpty()) return

        // Do not re-ring if the user already declined/accepted or the call already ended.
        if (IncomingCallNotificationHelper.isAlreadyResolvedOrDismissed(applicationContext, requestId)) {
            Log.d(TAG, "Ignoring incoming call $requestId (already resolved/dismissed)")
            return
        }

        // If the helper already has the app open on an unlocked, active screen,
        // let Flutter's in-app IncomingHelpRequestSheet present the call smoothly.
        if (isAppInteractiveInForeground(applicationContext)) {
            Log.d(TAG, "App is interactive in foreground; deferring UI to Flutter for $requestId")
            return
        }

        // 1) Acquire 5s FULL_WAKE_LOCK | ACQUIRE_CAUSES_WAKEUP so Samsung/Android screens
        //    physically turn ON even when locked and off.
        IncomingCallNotificationHelper.acquireShortScreenWakeLock(applicationContext, 5_000L)

        // 2) Record native handling before posting so Flutter's slower background isolate
        //    does not overwrite our FullScreenIntent notification or re-ring after Decline.
        IncomingCallNotificationHelper.markNativeCallEvent(
            applicationContext,
            requestId,
            "incoming",
        )

        // 3) Post CATEGORY_CALL + FullScreenIntent notification on basira_incoming_call_v3
        //    with explicit «رد» and «رفض» buttons.
        IncomingCallNotificationHelper.showIncomingCall(
            context = applicationContext,
            requestId = requestId,
            callerName = callerName,
            channelId = channelName,
            familyId = familyId,
        )
    }

    private fun handleTerminalCallStatus(
        requestId: String,
        state: String,
        callerName: String,
        fallbackBody: String,
    ) {
        IncomingCallNotificationHelper.markNativeCallEvent(
            applicationContext,
            requestId,
            state,
        )
        IncomingCallNotificationHelper.cancelIncomingCall(applicationContext, requestId)

        if (!isAppInteractiveInForeground(applicationContext)) {
            IncomingCallNotificationHelper.showCallStatusNotification(
                context = applicationContext,
                requestId = requestId,
                state = state,
                callerName = callerName,
                fallbackBody = fallbackBody,
            )
        }
    }

    private fun isAppInteractiveInForeground(context: Context): Boolean {
        val powerManager = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val isScreenOn = powerManager?.isInteractive ?: false
        if (!isScreenOn) return false

        val keyguardManager = context.getSystemService(Context.KEYGUARD_SERVICE) as? KeyguardManager
        if (keyguardManager?.isKeyguardLocked == true) return false

        val activityManager = context.getSystemService(Context.ACTIVITY_SERVICE) as? ActivityManager
            ?: return false
        val processes = activityManager.runningAppProcesses ?: return false
        val pkg = context.packageName
        return processes.any { proc ->
            proc.processName == pkg &&
                proc.importance == ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND
        }
    }
}
