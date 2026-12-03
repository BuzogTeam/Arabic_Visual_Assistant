package com.example.arabic_visual_assistant

import android.util.Log
import androidx.annotation.Keep
import com.onesignal.notifications.INotificationReceivedEvent
import com.onesignal.notifications.INotificationServiceExtension

/**
 * OneSignal background/terminated notification extension.
 * Runs natively on Android even when the Flutter app is closed or swiped away,
 * waking the helper's lock screen with a FullScreenIntent ringing call UI.
 */
@Keep
class BasiraNotificationServiceExtension : INotificationServiceExtension {

    override fun onNotificationReceived(event: INotificationReceivedEvent) {
        val context = event.context
        val notification = event.notification
        val data = notification.additionalData

        val type = data?.optString("type")?.trim().orEmpty()
        val requestId = data?.optString("requestId")?.trim().orEmpty()

        Log.d(TAG, "OneSignal push received: type=$type requestId=$requestId")

        when (type) {
            "call_cancelled", "help_cancelled", "help_accepted" -> {
                IncomingCallNotificationHelper.cancelIncomingCall(context, requestId)
                // Suppress stale ringing banner once cancelled or accepted elsewhere.
                event.preventDefault()
            }

            "help_request", "incoming_call" -> {
                if (requestId.isNotEmpty()) {
                    val callerName = data?.optString("callerName")?.trim()
                        ?.takeIf { it.isNotEmpty() }
                        ?: "أحد أفراد العائلة"
                    val channelId = data?.optString("agoraChannelId")?.trim().orEmpty()
                    val familyId = data?.optString("familyId")?.trim().orEmpty()

                    IncomingCallNotificationHelper.showIncomingCall(
                        context = context,
                        requestId = requestId,
                        callerName = callerName,
                        channelId = channelId,
                        familyId = familyId,
                    )
                    // Prevent duplicate default OneSignal banner; our high-priority call
                    // notification + FullScreenIntent handles ringing & lock-screen wakeup.
                    event.preventDefault()
                }
            }
        }
    }

    companion object {
        private const val TAG = "BasiraNotifExt"
    }
}
