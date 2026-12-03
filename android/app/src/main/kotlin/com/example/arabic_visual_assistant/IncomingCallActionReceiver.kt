package com.example.arabic_visual_assistant

import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.util.Log
import androidx.annotation.Keep

/**
 * Handles Decline action directly from the incoming call notification
 * without launching the full Flutter UI.
 */
@Keep
class IncomingCallActionReceiver : BroadcastReceiver() {

    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action.orEmpty()
        val requestId = intent.getStringExtra(IncomingCallNotificationHelper.EXTRA_REQUEST_ID).orEmpty()
        Log.d("BasiraCallReceiver", "Received action=$action requestId=$requestId")

        if (action == IncomingCallNotificationHelper.ACTION_DECLINE_CALL) {
            IncomingCallNotificationHelper.cancelIncomingCall(context, requestId)
        }
    }
}
