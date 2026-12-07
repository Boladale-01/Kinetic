package com.kinetic.kinetic_app

import android.app.Activity
import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.graphics.Typeface
import android.os.Build
import android.os.Bundle
import android.view.Gravity
import android.view.ViewGroup
import android.view.WindowManager
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView

class AlarmAlertActivity : Activity() {
    private var alarmId: String = ""
    private var alarmTitle: String = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        alarmId = intent.getStringExtra("alarm_id") ?: ""
        alarmTitle = intent.getStringExtra("alarm_title") ?: "Urgent Intervention"

        // Wake screen and show on lockscreen
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        } else {
            @Suppress("DEPRECATION")
            window.addFlags(
                WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
                WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON or
                WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON
            )
        }

        // Keep screen on
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        // Premium Nothing OS-inspired AMOLED layout programmatically
        val rootLayout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.BLACK)
            gravity = Gravity.CENTER
            layoutParams = ViewGroup.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.MATCH_PARENT
            )
            setPadding(64, 64, 64, 64)
        }

        // Subtitle/Telemetry header
        val headerView = TextView(this).apply {
            text = "KINETIC TELEMETRY ENGINE"
            setTextColor(Color.parseColor("#FFB800")) // Neon Amber
            textSize = 14f
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, 32)
        }
        rootLayout.addView(headerView)

        // Large title
        val titleView = TextView(this).apply {
            text = alarmTitle
            setTextColor(Color.WHITE)
            textSize = 28f
            typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, 64)
        }
        rootLayout.addView(titleView)

        // Subtitle warning
        val warningView = TextView(this).apply {
            text = "AGRESSIVE ATTENTION REQUIRED"
            setTextColor(Color.parseColor("#888888"))
            textSize = 12f
            typeface = Typeface.MONOSPACE
            gravity = Gravity.CENTER
            setPadding(0, 0, 0, 128)
        }
        rootLayout.addView(warningView)

        // Buttons container
        val buttonsLayout = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            gravity = Gravity.CENTER
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                ViewGroup.LayoutParams.WRAP_CONTENT
            )
        }

        // Snooze Button
        val snoozeButton = Button(this).apply {
            text = "SNOOZE (9 MIN)"
            setBackgroundColor(Color.parseColor("#FFB800")) // Neon Amber
            setTextColor(Color.BLACK)
            textSize = 16f
            typeface = Typeface.MONOSPACE
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                160
            ).apply {
                setMargins(0, 0, 0, 32)
            }
            setOnClickListener {
                snoozeAlarm()
            }
        }
        buttonsLayout.addView(snoozeButton)

        // Dismiss Button
        val dismissButton = Button(this).apply {
            text = "DISMISS INTERVENTION"
            setBackgroundColor(Color.BLACK)
            setTextColor(Color.WHITE)
            textSize = 16f
            typeface = Typeface.MONOSPACE
            // Draw white border programmatically (or standard button styling)
            // For simplicity, make it red/grey background or just black with white text
            setBackgroundColor(Color.parseColor("#333333"))
            layoutParams = LinearLayout.LayoutParams(
                ViewGroup.LayoutParams.MATCH_PARENT,
                160
            )
            setOnClickListener {
                dismissAlarm()
            }
        }
        buttonsLayout.addView(dismissButton)

        rootLayout.addView(buttonsLayout)
        setContentView(rootLayout)
    }

    private fun snoozeAlarm() {
        // Stop foreground service
        stopService(Intent(this, AlarmService::class.java))

        // Re-schedule exact alarm 9 minutes in the future
        val alarmManager = getSystemService(Context.ALARM_SERVICE) as? AlarmManager
        if (alarmManager != null) {
            val snoozeTimeMs = System.currentTimeMillis() + 9 * 60 * 1000
            val intent = Intent(this, AlarmReceiver::class.java).apply {
                putExtra("alarm_id", alarmId)
                putExtra("alarm_title", "$alarmTitle (Snoozed)")
                putExtra("alarm_type", "full_screen")
            }

            val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            } else {
                PendingIntent.FLAG_UPDATE_CURRENT
            }

            val pendingIntent = PendingIntent.getBroadcast(
                this,
                alarmId.hashCode(),
                intent,
                flags
            )

            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                alarmManager.setExactAndAllowWhileIdle(
                    AlarmManager.RTC_WAKEUP,
                    snoozeTimeMs,
                    pendingIntent
                )
            } else {
                alarmManager.setExact(
                    AlarmManager.RTC_WAKEUP,
                    snoozeTimeMs,
                    pendingIntent
                )
            }
        }

        finish()
    }

    private fun dismissAlarm() {
        // Stop foreground service
        stopService(Intent(this, AlarmService::class.java))
        finish()
    }

    override fun onBackPressed() {
        // Disable back button during lockout alarm to force intervention selection
    }
}
