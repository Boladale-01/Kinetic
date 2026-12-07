package com.kinetic.kinetic_app

import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.os.Build
import android.os.IBinder
import android.os.VibrationEffect
import android.os.Vibrator
import androidx.core.app.NotificationCompat

class AlarmService : Service() {
    private var mediaPlayer: MediaPlayer? = null
    private var vibrator: Vibrator? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val alarmId = intent?.getStringExtra("alarm_id") ?: ""
        val title = intent?.getStringExtra("alarm_title") ?: "Urgent Task Intervention!"
        val isVoidLockout = intent?.getBooleanExtra("is_void_lockout", false) ?: false

        startForeground(alarmId, title, isVoidLockout)
        playRingtoneAndVibrate()

        return START_NOT_STICKY
    }

    private fun startForeground(alarmId: String, title: String, isVoidLockout: Boolean) {
        val channelId = "kinetic_alarm_service_channel"
        val channelName = "Kinetic Full-Screen Alarms"
        val notificationManager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                channelId,
                channelName,
                NotificationManager.IMPORTANCE_HIGH
            ).apply {
                description = "Foreground channel for KINETIC exact full-screen alarms"
                setSound(null, null) // Handled manually by service
                enableVibration(false) // Handled manually
                lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
            }
            notificationManager.createNotificationChannel(channel)
        }

        val targetActivity = if (isVoidLockout) VoidLockActivity::class.java else AlarmAlertActivity::class.java
        val alertIntent = Intent(this, targetActivity).apply {
            putExtra("alarm_id", alarmId)
            putExtra("alarm_title", title)
            if (isVoidLockout) {
                val farFutureMs = System.currentTimeMillis() + (365L * 24 * 60 * 60 * 1000)
                putExtra("task_name", title.removePrefix("OVERDUE TASK: "))
                putExtra("task_id", alarmId)
                putExtra("lock_until_ms", farFutureMs)
                putExtra("lock_type", "task")
                putExtra("lock_reason", "incomplete")
            }
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
        }

        val pendingFlags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }

        val pendingIntent = PendingIntent.getActivity(
            this,
            alarmId.hashCode(),
            alertIntent,
            pendingFlags
        )

        val notification = NotificationCompat.Builder(this, channelId)
            .setContentTitle(if (isVoidLockout) "VOID PROTOCOL LOCKED" else "KINETIC AGGRESSIVE ALARM")
            .setContentText(title)
            .setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
            .setOngoing(true)
            .setContentIntent(pendingIntent)
            .setFullScreenIntent(pendingIntent, true) // Required to pop up over lockscreen
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_ALARM)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .build()

        startForeground(1001, notification)
    }

    private fun playRingtoneAndVibrate() {
        // 1. Play looping ringtone
        try {
            var alarmUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)
            if (alarmUri == null) {
                alarmUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)
            }
            mediaPlayer = MediaPlayer().apply {
                setDataSource(this@AlarmService, alarmUri)
                setAudioAttributes(
                    AudioAttributes.Builder()
                        .setUsage(AudioAttributes.USAGE_ALARM)
                        .setContentType(AudioAttributes.CONTENT_TYPE_MUSIC)
                        .build()
                )
                isLooping = true
                prepare()
                start()
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }

        // 2. Vibrate
        try {
            vibrator = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
            if (vibrator != null && vibrator!!.hasVibrator()) {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    val pattern = longArrayOf(0, 500, 500)
                    vibrator!!.vibrate(VibrationEffect.createWaveform(pattern, 0))
                } else {
                    @Suppress("DEPRECATION")
                    vibrator!!.vibrate(longArrayOf(0, 500, 500), 0)
                }
            }
        } catch (e: Exception) {
            e.printStackTrace()
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        try {
            mediaPlayer?.stop()
            mediaPlayer?.release()
            mediaPlayer = null
        } catch (e: Exception) {
            // ignore
        }

        try {
            vibrator?.cancel()
            vibrator = null
        } catch (e: Exception) {
            // ignore
        }
    }
}
