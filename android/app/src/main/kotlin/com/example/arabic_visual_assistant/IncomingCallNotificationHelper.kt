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
import android.os.PowerManager
import android.util.Log
import androidx.annotation.Keep
import androidx.core.app.NotificationCompat
import androidx.core.app.NotificationManagerCompat

@Keep
object IncomingCallNotificationHelper {

    private const val TAG = "BasiraIncomingCall"
    const val CHANNEL_ID = "basira_incoming_call_v3"
    const val STATUS_CHANNEL_ID = "basira_call_status_v1"
    private val LEGACY_INCOMING_CHANNEL_IDS = listOf(
        "basira_incoming_call_v1",
        "basira_incoming_call_v2",
    )
    private const val CHANNEL_NAME = "نداءات العون العائلي العاجلة"
    private const val STATUS_CHANNEL_NAME = "حالة مكالمات العون العائلي"
    private const val PREFS_NAME = "basira_pending_call_prefs"
    private const val FLUTTER_PREFS_NAME = "FlutterSharedPreferences"
    private const val FLUTTER_NATIVE_EVENT_PREFIX = "flutter.basira_native_call_"
    private const val KEY_ACTIVE_NOTIF_ID = "active_incoming_notif_id"
    private const val KEY_ACTIVE_REQUEST_ID = "active_incoming_request_id"

    const val ACTION_ACCEPT_CALL = "com.example.arabic_visual_assistant.ACTION_ACCEPT_CALL"
    const val ACTION_DECLINE_CALL = "com.example.arabic_visual_assistant.ACTION_DECLINE_CALL"
    const val ACTION_CALL_DISMISSED = "com.example.arabic_visual_assistant.ACTION_CALL_DISMISSED"

    const val EXTRA_CALL_ACTION = "basira_call_action"
    const val EXTRA_REQUEST_ID = "basira_request_id"
    const val EXTRA_CALLER_NAME = "basira_caller_name"
    const val EXTRA_CHANNEL_ID = "basira_channel_id"
    const val EXTRA_FAMILY_ID = "basira_family_id"

    private const val RING_TIMEOUT_MS = 45_000L
    private const val NATIVE_EVENT_TTL_MS = 120_000L

    fun notificationIdFor(requestId: String): Int {
        val clean = requestId.trim()
        if (clean.isEmpty()) return 90101
        var h = 0
        for (ch in clean) {
            h = ((31 * h) + ch.code) and 0x7FFFFFFF
        }
        return 90000 + (h and 0x7FFF)
    }

    /**
     * Checks whether the app is allowed to show full-screen incoming call intents over the
     * lock screen. Always true below Android 14 (API 34); queries NotificationManager on API 34+.
     */
    fun canUseFullScreenIntent(context: Context): Boolean {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.UPSIDE_DOWN_CAKE) return true
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            ?: return true
        return nm.canUseFullScreenIntent()
    }

    /**
     * Acquires a short timed WakeLock (5 seconds default) with FULL_WAKE_LOCK | ACQUIRE_CAUSES_WAKEUP
     * (falling back cleanly to SCREEN_BRIGHT_WAKE_LOCK / PARTIAL_WAKE_LOCK) so Samsung/Android
     * screens physically turn ON even when locked and off.
     */
    @Suppress("DEPRECATION")
    fun acquireShortScreenWakeLock(context: Context, durationMs: Long = 5_000L) {
        val safeDuration = durationMs.coerceIn(3_000L, 5_000L)
        val pm = context.getSystemService(Context.POWER_SERVICE) as? PowerManager ?: return
        try {
            val fullFlags = PowerManager.FULL_WAKE_LOCK or
                PowerManager.ACQUIRE_CAUSES_WAKEUP or
                PowerManager.ON_AFTER_RELEASE
            val wakeLock = pm.newWakeLock(fullFlags, "basira:IncomingCallFullWake")
            wakeLock.setReferenceCounted(false)
            wakeLock.acquire(safeDuration)
            return
        } catch (e: Exception) {
            Log.w(TAG, "FULL_WAKE_LOCK fallback: ${e.message}")
        }
        try {
            val brightFlags = PowerManager.SCREEN_BRIGHT_WAKE_LOCK or
                PowerManager.ACQUIRE_CAUSES_WAKEUP or
                PowerManager.ON_AFTER_RELEASE
            val wakeLock = pm.newWakeLock(brightFlags, "basira:IncomingCallScreenWake")
            wakeLock.setReferenceCounted(false)
            wakeLock.acquire(safeDuration)
        } catch (e: Exception) {
            try {
                val cpuLock = pm.newWakeLock(
                    PowerManager.PARTIAL_WAKE_LOCK,
                    "basira:IncomingCallCpuWake",
                )
                cpuLock.setReferenceCounted(false)
                cpuLock.acquire(safeDuration)
            } catch (inner: Exception) {
                Log.w(TAG, "WakeLock skipped: ${inner.message}")
            }
        }
    }

    /**
     * Records a native call lifecycle event in Flutter's SharedPreferences synchronously
     * so Dart's slower background isolate will not overwrite the native notification
     * or re-ring after the user taps Accept/Decline.
     */
    fun markNativeCallEvent(context: Context, requestId: String?, state: String) {
        val cleanReqId = requestId.orEmpty().trim()
        val normalizedState = when (state.trim().lowercase()) {
            "accept" -> "accepted"
            "decline" -> "declined"
            else -> state.trim().lowercase()
        }
        if (cleanReqId.isEmpty() || normalizedState.isEmpty()) return
        try {
            val value = "$normalizedState:${System.currentTimeMillis()}"
            context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
                .edit()
                .putString("$FLUTTER_NATIVE_EVENT_PREFIX$cleanReqId", value)
                .commit()
        } catch (e: Exception) {
            Log.w(TAG, "markNativeCallEvent failed: ${e.message}")
        }
    }

    /**
     * Returns true if this [requestId] was already declined, accepted, cancelled,
     * ended, or timed out natively within the last 2 minutes.
     */
    fun isAlreadyResolvedOrDismissed(context: Context, requestId: String?): Boolean {
        val cleanReqId = requestId.orEmpty().trim()
        if (cleanReqId.isEmpty()) return false
        return try {
            val raw = context.getSharedPreferences(FLUTTER_PREFS_NAME, Context.MODE_PRIVATE)
                .getString("$FLUTTER_NATIVE_EVENT_PREFIX$cleanReqId", null)
                ?.trim()
                ?: return false
            val parts = raw.split(":")
            val state = parts.firstOrNull().orEmpty().lowercase()
            val ts = parts.getOrNull(1)?.toLongOrNull() ?: 0L
            if (ts > 0L && (System.currentTimeMillis() - ts) > NATIVE_EVENT_TTL_MS) {
                return false
            }
            state == "declined" ||
                state == "decline" ||
                state == "accepted" ||
                state == "accept" ||
                state == "cancelled" ||
                state == "ended" ||
                state == "missed" ||
                state == "accepted_by_other"
        } catch (_: Exception) {
            false
        }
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

        // Clean up deprecated older channels (v1/v2) so Settings only shows the active v3 channel.
        for (legacyId in LEGACY_INCOMING_CHANNEL_IDS) {
            try {
                if (nm.getNotificationChannel(legacyId) != null) {
                    nm.deleteNotificationChannel(legacyId)
                }
            } catch (_: Exception) {
            }
        }

        if (nm.getNotificationChannel(CHANNEL_ID) != null) return

        // Reference R.raw.family_alert explicitly so R8 resource shrinking never strips it,
        // while keeping the upgrade-safe /raw/family_alert URI string on the channel.
        val alertSoundResId = R.raw.family_alert
        val soundUri = Uri.parse(
            "${ContentResolver.SCHEME_ANDROID_RESOURCE}://${context.packageName}/raw/family_alert",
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
            setShowBadge(true)
        }
        nm.createNotificationChannel(channel)
        Log.d(TAG, "Created $CHANNEL_ID (IMPORTANCE_HIGH, VISIBILITY_PUBLIC, soundRes=$alertSoundResId)")
    }

    fun showIncomingCall(
        context: Context,
        requestId: String,
        callerName: String,
        channelId: String,
        familyId: String,
    ) {
        ensureCallChannel(context)
        val cleanCaller = callerName.trim().ifEmpty { "أحد أفراد العائلة" }
        val notifId = notificationIdFor(requestId)

        context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            .edit()
            .putInt(KEY_ACTIVE_NOTIF_ID, notifId)
            .putString(KEY_ACTIVE_REQUEST_ID, requestId.trim())
            .apply()

        // Full-screen lock-screen ringing activity intent
        val fullScreenIntent = Intent(context, IncomingCallActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_NO_USER_ACTION or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_REQUEST_ID, requestId)
            putExtra(EXTRA_CALLER_NAME, cleanCaller)
            putExtra(EXTRA_CHANNEL_ID, channelId)
            putExtra(EXTRA_FAMILY_ID, familyId)
        }
        val fullScreenPendingIntent = PendingIntent.getActivity(
            context,
            notifId + 1,
            fullScreenIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        // Accept button («رد») -> stops ringing, cancels notification & launches MainActivity into Agora call
        val acceptIntent = Intent(context, MainActivity::class.java).apply {
            action = ACTION_ACCEPT_CALL
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(EXTRA_CALL_ACTION, "accept")
            putExtra(EXTRA_REQUEST_ID, requestId)
            putExtra(EXTRA_CALLER_NAME, cleanCaller)
            putExtra(EXTRA_CHANNEL_ID, channelId)
            putExtra(EXTRA_FAMILY_ID, familyId)
        }
        val acceptPendingIntent = PendingIntent.getActivity(
            context,
            notifId + 2,
            acceptIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        // Decline button («رفض») -> stops ringing & dismisses notification + lock screen silently
        val declineIntent = Intent(context, IncomingCallActionReceiver::class.java).apply {
            action = ACTION_DECLINE_CALL
            putExtra(EXTRA_REQUEST_ID, requestId)
            putExtra(EXTRA_CALLER_NAME, cleanCaller)
        }
        val declinePendingIntent = PendingIntent.getBroadcast(
            context,
            notifId + 3,
            declineIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )

        val acceptAction = NotificationCompat.Action.Builder(
            android.R.drawable.ic_menu_call,
            "رد",
            acceptPendingIntent,
        )
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_CALL)
            .setShowsUserInterface(true)
            .build()

        val declineAction = NotificationCompat.Action.Builder(
            android.R.drawable.ic_menu_close_clear_cancel,
            "رفض",
            declinePendingIntent,
        )
            .setSemanticAction(NotificationCompat.Action.SEMANTIC_ACTION_DELETE)
            .setShowsUserInterface(false)
            .build()

        val soundUri = Uri.parse(
            "${ContentResolver.SCHEME_ANDROID_RESOURCE}://${context.packageName}/raw/family_alert",
        )

        val builder = NotificationCompat.Builder(context, CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("اتصال عون وارد من $cleanCaller")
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
            .addAction(acceptAction)
            .addAction(declineAction)

        val notification = builder.build().apply {
            flags = flags or Notification.FLAG_INSISTENT
        }

        try {
            NotificationManagerCompat.from(context).notify(notifId, notification)
            Log.d(
                TAG,
                "Posted CATEGORY_CALL FullScreenIntent notification id=$notifId " +
                    "channel=$CHANNEL_ID canUseFsi=${canUseFullScreenIntent(context)} " +
                    "requestId=$requestId caller=$cleanCaller",
            )
        } catch (e: SecurityException) {
            Log.w(TAG, "Notification permission not granted: ${e.message}")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to post incoming call notification", e)
        }
    }

    fun cancelIncomingCall(context: Context, requestId: String?) {
        try {
            val nm = NotificationManagerCompat.from(context)
            val cleanReqId = requestId.orEmpty().trim()
            nm.cancel(notificationIdFor(cleanReqId))

            val prefs = context.getSharedPreferences(PREFS_NAME, Context.MODE_PRIVATE)
            val activeId = prefs.getInt(KEY_ACTIVE_NOTIF_ID, -1)
            val activeReqId = prefs.getString(KEY_ACTIVE_REQUEST_ID, "").orEmpty()
            if (activeId > 0 && (cleanReqId.isEmpty() || activeReqId == cleanReqId)) {
                nm.cancel(activeId)
                prefs.edit()
                    .remove(KEY_ACTIVE_NOTIF_ID)
                    .remove(KEY_ACTIVE_REQUEST_ID)
                    .apply()
            }
        } catch (e: Exception) {
            Log.w(TAG, "cancelIncomingCall failed: ${e.message}")
        }

        val dismissedIntent = Intent(ACTION_CALL_DISMISSED).apply {
            setPackage(context.packageName)
            putExtra(EXTRA_REQUEST_ID, requestId.orEmpty())
        }
        context.sendBroadcast(dismissedIntent)
    }

    fun showCallStatusNotification(
        context: Context,
        requestId: String,
        state: String,
        callerName: String,
        fallbackBody: String = "",
    ) {
        cancelIncomingCall(context, requestId)
        ensureStatusChannel(context)

        val cleanName = callerName.trim().ifEmpty { "أحد أفراد العائلة" }
        val statusId = notificationIdFor(requestId) + 200_000

        val (title, body, category) = when (state.trim().lowercase()) {
            "cancelled", "canceled" -> Triple(
                "تم إلغاء مكالمة العون",
                "تم إلغاء طلب العون من $cleanName",
                NotificationCompat.CATEGORY_STATUS,
            )

            "ended" -> Triple(
                "انتهت مكالمة العون",
                "انتهت مكالمة العون مع $cleanName",
                NotificationCompat.CATEGORY_STATUS,
            )

            "missed", "timeout" -> Triple(
                "مكالمة عون فائتة",
                "فاتتك مكالمة عون من $cleanName",
                NotificationCompat.CATEGORY_MISSED_CALL,
            )

            "accepted_by_other" -> Triple(
                "تمت الاستجابة لطلب العون",
                fallbackBody.ifEmpty { "تقدم أحد أفراد العائلة للاستجابة للطلب" },
                NotificationCompat.CATEGORY_STATUS,
            )

            else -> return
        }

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
            .setContentTitle(title)
            .setContentText(body)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(category)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setAutoCancel(true)
            .setContentIntent(openPendingIntent)
            .build()

        try {
            NotificationManagerCompat.from(context).notify(statusId, notification)
        } catch (e: SecurityException) {
            Log.w(TAG, "Call status notification permission not granted: ${e.message}")
        } catch (e: Exception) {
            Log.e(TAG, "Failed to post call status notification", e)
        }
    }

    fun showMissedCall(context: Context, requestId: String, callerName: String) {
        showCallStatusNotification(
            context = context,
            requestId = requestId,
            state = "missed",
            callerName = callerName,
        )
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
        prefs.edit()
            .remove("action")
            .remove("requestId")
            .remove("callerName")
            .remove("channelId")
            .remove("timestamp")
            .apply()

        // Ignore stale pending actions older than 2 minutes
        if (System.currentTimeMillis() - ts > 120_000L) return null
        if (requestId.isEmpty() && channelId.isEmpty()) return null

        return mapOf(
            "action" to action,
            "requestId" to requestId,
            "callerName" to callerName,
            "channelId" to channelId,
        )
    }
}
