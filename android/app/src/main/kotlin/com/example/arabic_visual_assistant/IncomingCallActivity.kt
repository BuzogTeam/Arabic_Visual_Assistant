package com.example.arabic_visual_assistant

import android.app.Activity
import android.app.KeyguardManager
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.graphics.Color
import android.graphics.Typeface
import android.graphics.drawable.GradientDrawable
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.Gravity
import android.view.View
import android.view.WindowManager
import android.widget.Button
import android.widget.ImageView
import android.widget.LinearLayout
import android.widget.TextView
import androidx.annotation.Keep

/**
 * Full-screen lock-screen incoming call activity for Basira Family Aid Circle.
 * Wakes the helper's phone over the lock screen even when the Flutter app is closed.
 */
@Keep
class IncomingCallActivity : Activity() {

    private val handler = Handler(Looper.getMainLooper())
    private var requestId: String = ""
    private var callerName: String = "أحد أفراد العائلة"
    private var channelId: String = ""
    private var familyId: String = ""

    private val timeoutRunnable = Runnable {
        IncomingCallNotificationHelper.showMissedCall(this, requestId, callerName)
        finish()
    }

    private val dismissReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            val cancelledId = intent?.getStringExtra(
                IncomingCallNotificationHelper.EXTRA_REQUEST_ID
            ).orEmpty()
            if (cancelledId.isEmpty() || cancelledId == requestId) {
                finish()
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Wake and display above lock screen
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                    WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
            )
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        window.statusBarColor = Color.parseColor("#091929")
        window.navigationBarColor = Color.parseColor("#091929")

        requestId = intent.getStringExtra(IncomingCallNotificationHelper.EXTRA_REQUEST_ID).orEmpty()
        callerName = intent.getStringExtra(IncomingCallNotificationHelper.EXTRA_CALLER_NAME)
            ?.takeIf { it.isNotBlank() }
            ?: "أحد أفراد العائلة"
        channelId = intent.getStringExtra(IncomingCallNotificationHelper.EXTRA_CHANNEL_ID).orEmpty()
        familyId = intent.getStringExtra(IncomingCallNotificationHelper.EXTRA_FAMILY_ID).orEmpty()

        setContentView(buildCallUi())

        val filter = IntentFilter(IncomingCallNotificationHelper.ACTION_CALL_DISMISSED)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            registerReceiver(dismissReceiver, filter, Context.RECEIVER_NOT_EXPORTED)
        } else {
            @Suppress("UnspecifiedRegisterReceiverFlag")
            registerReceiver(dismissReceiver, filter)
        }

        // Auto-close after 45s matching backend HelpRequest timeout
        handler.postDelayed(timeoutRunnable, 45_000L)
    }

    private fun dp(value: Int): Int = (value * resources.displayMetrics.density).toInt()

    private fun buildCallUi(): View {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            setBackgroundColor(Color.parseColor("#091929"))
            setPadding(dp(24), dp(48), dp(24), dp(40))
            layoutDirection = View.LAYOUT_DIRECTION_RTL
        }

        // Basira circular logo badge
        val badge = LinearLayout(this).apply {
            gravity = Gravity.CENTER
            background = GradientDrawable().apply {
                shape = GradientDrawable.OVAL
                setColor(Color.WHITE)
                setStroke(dp(3), Color.parseColor("#2DD4BF"))
            }
            layoutParams = LinearLayout.LayoutParams(dp(124), dp(124)).apply {
                bottomMargin = dp(24)
            }
        }
        val logo = ImageView(this).apply {
            setImageResource(R.drawable.basira_splash_logo)
            scaleType = ImageView.ScaleType.FIT_CENTER
            contentDescription = "شعار بصيرة"
            setPadding(dp(14), dp(14), dp(14), dp(14))
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.MATCH_PARENT,
            )
        }
        badge.addView(logo)
        root.addView(badge)

        val labelView = TextView(this).apply {
            text = "نداء مساعدة عاجل · بصيرة"
            setTextColor(Color.parseColor("#2DD4BF"))
            textSize = 19f
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(10)
            }
        }
        root.addView(labelView)

        val callerView = TextView(this).apply {
            text = callerName
            setTextColor(Color.parseColor("#F8FAFC"))
            textSize = 30f
            setTypeface(typeface, Typeface.BOLD)
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(12)
            }
        }
        root.addView(callerView)

        val subtitleView = TextView(this).apply {
            text = "يطلب مساعدتك المرئية المباشرة الآن"
            setTextColor(Color.parseColor("#CBD5E1"))
            textSize = 18f
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(44)
            }
        }
        root.addView(subtitleView)

        // Prominent Accept button
        val acceptBtn = Button(this).apply {
            text = "قبول المساعدة"
            contentDescription = "قبول المساعدة وفتح البث المباشر مع $callerName"
            setTextColor(Color.parseColor("#091929"))
            textSize = 21f
            setTypeface(typeface, Typeface.BOLD)
            isAllCaps = false
            minHeight = dp(68)
            background = GradientDrawable().apply {
                cornerRadius = dp(18).toFloat()
                setColor(Color.parseColor("#2DD4BF"))
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            ).apply {
                bottomMargin = dp(16)
            }
            setOnClickListener { onAcceptClicked() }
        }
        root.addView(acceptBtn)

        // Prominent Decline button
        val declineBtn = Button(this).apply {
            text = "اعتذار"
            contentDescription = "رفض نداء المساعدة وإغلاق التنبيه"
            setTextColor(Color.parseColor("#F87171"))
            textSize = 19f
            setTypeface(typeface, Typeface.BOLD)
            isAllCaps = false
            minHeight = dp(64)
            background = GradientDrawable().apply {
                cornerRadius = dp(18).toFloat()
                setColor(Color.parseColor("#0F2942"))
                setStroke(dp(2), Color.parseColor("#F87171"))
            }
            layoutParams = LinearLayout.LayoutParams(
                LinearLayout.LayoutParams.MATCH_PARENT,
                LinearLayout.LayoutParams.WRAP_CONTENT,
            )
            setOnClickListener { onDeclineClicked() }
        }
        root.addView(declineBtn)

        return root
    }

    private fun onAcceptClicked() {
        IncomingCallNotificationHelper.cancelIncomingCall(this, requestId)

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val km = getSystemService(Context.KEYGUARD_SERVICE) as KeyguardManager
            if (km.isKeyguardLocked) {
                km.requestDismissKeyguard(this, null)
            }
        }

        val openMain = Intent(this, MainActivity::class.java).apply {
            action = IncomingCallNotificationHelper.ACTION_ACCEPT_CALL
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or
                Intent.FLAG_ACTIVITY_SINGLE_TOP or
                Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra(IncomingCallNotificationHelper.EXTRA_CALL_ACTION, "accept")
            putExtra(IncomingCallNotificationHelper.EXTRA_REQUEST_ID, requestId)
            putExtra(IncomingCallNotificationHelper.EXTRA_CALLER_NAME, callerName)
            putExtra(IncomingCallNotificationHelper.EXTRA_CHANNEL_ID, channelId)
            putExtra(IncomingCallNotificationHelper.EXTRA_FAMILY_ID, familyId)
        }
        startActivity(openMain)
        finish()
    }

    private fun onDeclineClicked() {
        IncomingCallNotificationHelper.cancelIncomingCall(this, requestId)
        finish()
    }

    override fun onDestroy() {
        handler.removeCallbacks(timeoutRunnable)
        try {
            unregisterReceiver(dismissReceiver)
        } catch (_: Exception) {
        }
        super.onDestroy()
    }
}
