package com.kinetic.kinetic_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.media.AudioAttributes
import android.media.RingtoneManager
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import androidx.core.app.NotificationCompat
import androidx.core.graphics.drawable.IconCompat
import com.nowbar.api.NowBarConfig
import com.nowbar.api.NowBarManager
import com.nowbar.api.NowBarSession
import com.nowbar.api.cards.TimerCard
import kotlin.time.Duration.Companion.seconds

class FocusService : Service() {

    private val CHANNEL_ID = "KineticFocusChannel_v9"
    private val COMPLETE_CHANNEL_ID = "KineticFocusComplete_v9"
    private val NOTIFICATION_ID = 2026
    private val COMPLETE_NOTIFICATION_ID = 2027

    private var session: NowBarSession? = null
    private var totalDurationSec: Int = 1500
    private var remainingSeconds: Int = 1500
    private var activeTitle: String = "Focus Session"
    private var lastNotificationUpdateSec: Int = -1

    private val handler = Handler(Looper.getMainLooper())

    private val timerRunnable = object : Runnable {
        override fun run() {
            if (remainingSeconds > 0) {
                remainingSeconds--

                val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                prefs.edit().putInt("flutter.focus_remaining", remainingSeconds).apply()

                // Android 15+ Live Updates & Samsung Now Bar animate the countdown natively
                // via Chronometer. Refresh progress every 15s (or final 10s) to avoid OS rate-limiting.
                val shouldRefreshNotification =
                    lastNotificationUpdateSec < 0 ||
                    (lastNotificationUpdateSec - remainingSeconds) >= 15 ||
                    remainingSeconds <= 10

                if (shouldRefreshNotification) {
                    lastNotificationUpdateSec = remainingSeconds
                    val card = buildTimerCard(activeTitle, remainingSeconds, totalDurationSec)
                    session?.update(card) ?: NowBarManager.notify(this@FocusService, buildConfig(), card)
                }

                // Refresh homescreen widget every 5s (or final 10s) to conserve battery
                if (remainingSeconds % 5 == 0 || remainingSeconds <= 10) {
                    FocusWidgetProvider.updateWidget(this@FocusService)
                }

                handler.postDelayed(this, 1000)
            } else {
                stopTimer()
                val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                prefs.edit()
                    .putBoolean("flutter.focus_active", false)
                    .putInt("flutter.focus_remaining", 0)
                    .apply()

                FocusWidgetProvider.updateWidget(this@FocusService)
                postCompletionNotification(activeTitle)

                session?.stop()
                session = null
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }
    }

    private fun startTimer() {
        handler.removeCallbacks(timerRunnable)
        handler.postDelayed(timerRunnable, 1000)
    }

    private fun stopTimer() {
        handler.removeCallbacks(timerRunnable)
    }

    private fun buildConfig(): NowBarConfig = NowBarConfig(
        channelId = CHANNEL_ID,
        channelName = "Kinetic Live Focus",
        channelDescription = "Ongoing focus timer for Android Live Updates and Samsung Now Bar",
        channelImportance = NotificationManager.IMPORTANCE_DEFAULT,
        notificationId = NOTIFICATION_ID,
        samsungStyle = NowBarConfig.STYLE_BOTH,
        requestPromotedOngoing = true,
        showSmallIcon = true
    )

    override fun onCreate() {
        super.onCreate()
        ensureChannels()
    }

    private fun ensureChannels() {
        NowBarManager.createNotificationChannel(this, buildConfig())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
            // Ensure focus channel is silent so progress updates never buzz
            nm.getNotificationChannel(CHANNEL_ID)?.let { ch ->
                ch.setSound(null, null)
                ch.enableVibration(false)
            }

            if (nm.getNotificationChannel(COMPLETE_CHANNEL_ID) == null) {
                val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                val completeChannel = NotificationChannel(
                    COMPLETE_CHANNEL_ID,
                    "Kinetic Focus Completed",
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "Alerts when a Void focus session finishes"
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 250, 150, 250)
                    setSound(soundUri, attrs)
                    lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                }
                nm.createNotificationChannel(completeChannel)
            }
        }
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val action = intent?.action
        val title = intent?.getStringExtra("title") ?: activeTitle
        val remaining = intent?.getIntExtra("remaining", remainingSeconds) ?: remainingSeconds
        val duration = intent?.getIntExtra("duration", totalDurationSec) ?: totalDurationSec

        when (action) {
            "START" -> {
                activeTitle = title
                remainingSeconds = remaining.coerceAtLeast(1)
                totalDurationSec = duration.coerceAtLeast(remainingSeconds)
                lastNotificationUpdateSec = remainingSeconds
                val config = buildConfig()

                session = session ?: NowBarManager.createSession(this, config)
                val card = buildTimerCard(activeTitle, remainingSeconds, totalDurationSec)

                val notification = NowBarManager.buildNotification(this, config, card)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    startForeground(
                        NOTIFICATION_ID,
                        notification,
                        ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE
                    )
                } else {
                    startForeground(NOTIFICATION_ID, notification)
                }

                startTimer()
            }

            "UPDATE" -> {
                activeTitle = title
                remainingSeconds = remaining.coerceAtLeast(0)
                lastNotificationUpdateSec = remainingSeconds
                val card = buildTimerCard(activeTitle, remainingSeconds, totalDurationSec)
                session?.update(card) ?: NowBarManager.notify(this, buildConfig(), card)
            }

            "STOP" -> {
                stopTimer()
                val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                prefs.edit()
                    .putBoolean("flutter.focus_active", false)
                    .putInt("flutter.focus_remaining", 0)
                    .apply()
                FocusWidgetProvider.updateWidget(this)
                session?.stop()
                session = null
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
            }
        }

        return START_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        super.onDestroy()
        stopTimer()
        session?.stop()
        session = null
    }

    private fun postCompletionNotification(title: String) {
        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        val openIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val tapPi = PendingIntent.getActivity(
            this,
            COMPLETE_NOTIFICATION_ID,
            openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val notif = NotificationCompat.Builder(this, COMPLETE_CHANNEL_ID)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("Focus Session Complete")
            .setContentText("$title finished. Great work staying locked in.")
            .setStyle(
                NotificationCompat.BigTextStyle()
                    .bigText("$title finished. Your Void shield has been lifted.")
            )
            .setColor(0xFFFFB800.toInt())
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setAutoCancel(true)
            .setOngoing(false)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setContentIntent(tapPi)
            .build()

        nm.notify(COMPLETE_NOTIFICATION_ID, notif)
    }

    private fun buildTimerCard(title: String, remainingSecs: Int, totalSeconds: Int): TimerCard {
        val minutes = remainingSecs / 60
        val secs = remainingSecs % 60
        val chipText = String.format("%02d:%02d", minutes, secs)

        val notificationIntent = Intent(this, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val tapPendingIntent = PendingIntent.getActivity(
            this,
            0,
            notificationIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val stopIntent = Intent(this, FocusService::class.java).apply {
            action = "STOP"
        }
        val stopPendingIntent = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )

        val icon = IconCompat.createWithResource(this, R.mipmap.ic_launcher)

        return TimerCard.Builder(
            title = title,
            icon = icon,
            totalDuration = totalSeconds.seconds
        )
            .remainingDuration(remainingSecs.seconds)
            .isCountDown(true)
            .chipText(chipText)
            .accentColor(0xFFFFB800.toInt())
            .tapAction(tapPendingIntent)
            .deleteIntent(stopPendingIntent)
            .build()
    }
}
