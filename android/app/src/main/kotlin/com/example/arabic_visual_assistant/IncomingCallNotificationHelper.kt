package com.example.arabic_visual_assistant

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.ContentResolver
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.net.Uri
import android.os.Build
import android.util.Log
import androidx.annotation.Keep
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat
import androidx.core.app.Person

@Keep
object IncomingCallNotificationHelper {

    private const val TAG = "BasiraIncomingCall"
    const val CHANNEL_ID = "basira_incoming_call_v2"
    const val STATUS_CHANNEL_ID = "basira_call_status_v1"
    private const val CHANNEL_NAME = "نداءات العون العائلي العاجلة"
    private const val STATUS_CHANNEL_NAME = "حالة مكالمات العون العائلي"
    private const val PREFS_NAME = "basira_pending_call_prefs"

    const val ACTION_ACCEPT_CALL = "com.example.arabic_visual_assistant.ACTION_ACCEPT_CALL"
    const val ACTION_DECLINE_CALL = "com.example.arabic_visual_assistant.ACTION_DECLINE_CALL"
    const val ACTION_CALL_DISMISSED = "com.example.arabic_visual_assistant.ACTION_CALL_DISMISSED"

    const val EXTRA_CALL_ACTION = "basira_call_action"
    const val EXTRA_REQUEST_ID = "basira_request_id"
    const val EXTRA_CALLER_NAME = "basira_caller_name"
    const val EXTRA_CHANNEL_ID = "basira_channel_id"
    const val EXTRA_FAMILY_ID = "basira_family_id"

    private const val RING_TIMEOUT_MS = 45_000L

    fun notificationIdFor(requestId: String): Int {
        val clean = requestId.trim()
        if (clean.isEmpty()) return 90101
        var h = 0
        for (ch in clean) {
            h = ((31 * h) + ch.code) and 0x7FFFFFFF
        }
        return 90000 + (h and 0x7FFF)
    }

    fun ensureStatusChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(STATUS_CHANNEL_ID) != null) return

        val channel = NotificationChannel(
            STATUS_CHANNEL_ID,
            STATUS_CHANNEL_NAME,
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "عرض حالة مكالمات العون العائلي (ملغاة، منتهية، فائتة) في شريط الإشعارات"
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            enableVibration(true)
        }
        nm.createNotificationChannel(channel)
    }

    fun ensureCallChannel(context: Context) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        if (nm.getNotificationChannel(CHANNEL_ID) != null) return

        val soundUri = Uri.parse(
            "${ContentResolver.SCHEME_ANDROID_RESOURCE}://${context.packageName}/raw/family_alert"
        )
        val audioAttrs = AudioAttributes.Builder()
            .setUsage(AudioAttributes.USAGE_NOTIFICATION_RINGTONE)
            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
            .build()

        val channel = NotificationChannel(
            CHANNEL_ID,
            CHANNEL_NAME,
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "تنبيهات مكالمات المساعدة العاجلة من دائرة العون العائلي في بصيرة"
            lockscreenVisibility = Notification.VISIBILITY_PUBLIC
            enableVibration(true)
            vibrationPattern = longArrayOf(0, 600, 350, 600, 350, 600)
            setSound(soundUri, audioAttrs)
            setBypassDnd(true)
        }
        nm.createNotificationChannel(channel)
    }

    fun showIncomingCall(
        context: Context,
        requestId: String,
        callerName: String,
        channelId: String,
        familyId: String,
    ) {
        ensureCallChannel(context)
        val notifId = notificationIdFor(requestId)

        // Full-screen lock-screen ringing activity intent
        val fullScreenIntent = Intent(context, IncomingCallActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_NO_USER_ACTION or
                Intent.FLAG_ACTIVITY_SINGLE_TOP
            putExtra(EXTRA_REQUEST_ID, requestId)
            putExtra(EXTRA_CALLER_NAME, callerName)
            putExtra(EXTRA_CHANNEL_ID, channelId)
            putExtra(EXTRA_FAMILY_ID, familyId)
        }
        val fullScreenPendingIntent = PendingIntent.getActivity(
            context,
            notifId + 1,
            fullScreenIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        // Accept button -> launches MainActivity directly into HelperLiveVideoScreen
        val acceptIntent = Intent(context, MainActivity::class.java).apply {
            action = ACTION_ACCEPT_CALL
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_CALL_ACTION, "accept")
            putExtra(EXTRA_REQUEST_ID, requestId)
            putExtra(EXTRA_CALLER_NAME, callerName)
            putExtra(EXTRA_CHANNEL_ID, channelId)
            putExtra(EXTRA_FAMILY_ID, familyId)
        }
        val acceptPendingIntent = PendingIntent.getActivity(
            context,
            notifId + 2,
            acceptIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        // Decline button -> cancels ringing silently in background
        val declineIntent = Intent(context, IncomingCallActionReceiver::class.java).apply {
            action = ACTION_DECLINE_CALL
            putExtra(EXTRA_REQUEST_ID, requestId)
            putExtra(EXTRA_CALLER_NAME, callerName)
        }
        val declinePendingIntent = PendingIntent.getBroadcast(
            context,
            notifId + 3,
            declineIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val soundUri = Uri.parse(
            "${ContentResolver.SCHEME_ANDROID_RESOURCE}://${context.packageName}/raw/family_alert"
        )
        val callerPerson = Person.Builder()
            .setName(callerName)
            .setImportant(true)
            .build()

        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("اتصال عون وارد من $callerName")
            .setContentText("يطلب مساعدتك المرئية المباشرة الآن")
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(true)
            .setAutoCancel(false)
            .setTimeoutAfter(RING_TIMEOUT_MS)
            .setSound(soundUri)
            .setVibrate(longArrayOf(0, 600, 350, 600, 350, 600))
            .setContentIntent(fullScreenPendingIntent)
            .setFullScreenIntent(fullScreenPendingIntent, true)
            .setStyle(
                NotificationCompat.CallStyle.forIncomingCall(
                    callerPerson,
                    declinePendingIntent,
                    acceptPendingIntent,
                )
            )

        val notification = builder.build().apply {
            flags = flags or Notification.FLAG_INSISTENT
        }

        try {
            NotificationManagerCompat.from(context).notify(notifId, notification)
            Log.d(TAG, "Posted FullScreenIntent incoming call notification id=$notifId")
        } catch (e: SecurityException) {
            Log.w(TAG, "Notification permission not granted: ${e.message}")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to post incoming call notification", e)
        }
    }

    fun cancelIncomingCall(context: Context, requestId: String?) {
        try {
            val nm = NotificationManagerCompat.from(context)
            nm.cancel(notificationIdFor(requestId.orEmpty()))
        } catch (e: Exception) {
            Log.w(TAG, "cancelIncomingCall failed: ${e.message}")
        }

        val dismissedIntent = Intent(ACTION_CALL_DISMISSED).apply {
            setPackage(context.packageName)
            putExtra(EXTRA_REQUEST_ID, requestId.orEmpty())
        }
        context.sendBroadcast(dismissedIntent)
    }

    fun showMissedCall(context: Context, requestId: String, callerName: String) {
        cancelIncomingCall(context, requestId)
        ensureStatusChannel(context)
        val cleanName = callerName.trim().ifEmpty { "أحد أفراد العائلة" }
        val statusId = notificationIdFor(requestId) + 200_000

        val openAppIntent = Intent(context, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }
        val openPendingIntent = PendingIntent.getActivity(
            context,
            statusId,
            openAppIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val notification = NotificationCompat.Builder(context, STATUS_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("مكالمة عون فائتة")
            .setContentText("فاتتك مكالمة عون من $cleanName")
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_MISSED_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(openPendingIntent)
            .build()

        try {
            NotificationManagerCompat.from(context).notify(statusId, notification)
        } catch (e: SecurityException) {
            Log.w(TAG, "Missed call notification permission not granted: ${e.message}")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to post missed call notification", e)
        }
    }

    fun savePendingAction(
        context: Context,
        action: String,
        requestId: String,
        callerName: String,
        channelId: String,
    ) {
        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putString("action", action)
            .putString("requestId", requestId)
            .putString("callerName", callerName)
            .putString("channelId", channelId)
            .putLong("timestamp", System.currentTimeMillis())
            .apply()
    }

    fun consumePendingAction(context: Context): Map<String, String>? {
        val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
        val action = prefs.getString("action", null) ?: return null
        val requestId = prefs.getString("requestId", null).orEmpty()
        val callerName = prefs.getString("callerName", null).orEmpty()
        val channelId = prefs.getString("channelId", null).orEmpty()
        val ts = prefs.getLong("timestamp", 0L)
        prefs.edit().clear().apply()

        // Ignore stale pending actions older than 2 minutes
        if (System.currentTimeMillis() - ts > 120_000L) return null
        if (requestId.isEmpty()) return null

        return mapOf(
            "action" to action,
            "requestId" to requestId,
            "callerName" to callerName,
            "channelId" to channelId,
        )
    }
}
