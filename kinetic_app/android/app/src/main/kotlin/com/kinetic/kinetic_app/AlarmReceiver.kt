package com.kinetic.kinetic_app

import android.app.NotificationChannel
import android.app.AlarmManager
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.PowerManager
import android.media.AudioAttributes
import android.media.RingtoneManager
import androidx.core.app.NotificationCompat
import com.nowbar.api.NowBarConfig
import com.nowbar.api.NowBarManager
import com.nowbar.api.cards.MetricCard
import com.nowbar.api.notification.ActionConfig
import com.nowbar.api.notification.LiveUpdateMetricStyle
import com.nowbar.api.notification.LiveUpdateMetric
import com.nowbar.api.notification.LiveUpdateMetricValue

class AlarmReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        val action = intent.action
        val alarmId = intent.getStringExtra("alarm_id") ?: ""
        val title = intent.getStringExtra("alarm_title") ?: "Reminder"
        val type = intent.getStringExtra("alarm_type") ?: "push"
        val sendToVoid = intent.getBooleanExtra("send_to_void", false)
        val blockedPackages = intent.getStringExtra("blocked_packages") ?: ""

        if (action == "com.kinetic.ACTION_SNOOZE") {
            // Dismiss active notification
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel(alarmId.hashCode())

            // Schedule a snooze alarm for 10 minutes
            val alarmManager = context.getSystemService(Context.ALARM_SERVICE) as? AlarmManager
            if (alarmManager != null && alarmId.isNotEmpty()) {
                val snoozeTimeMs = System.currentTimeMillis() + 10 * 60 * 1000
                val snoozeIntent = Intent(context, AlarmReceiver::class.java).apply {
                    putExtra("alarm_id", alarmId)
                    putExtra("alarm_title", title)
                    putExtra("alarm_type", "push")
                }
                val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                } else {
                    PendingIntent.FLAG_UPDATE_CURRENT
                }
                val pendingIntent = PendingIntent.getBroadcast(context, alarmId.hashCode(), snoozeIntent, flags)
                
                try {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                        alarmManager.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, snoozeTimeMs, pendingIntent)
                    } else {
                        alarmManager.setExact(AlarmManager.RTC_WAKEUP, snoozeTimeMs, pendingIntent)
                    }
                } catch (e: Exception) {
                    alarmManager.set(AlarmManager.RTC_WAKEUP, snoozeTimeMs, pendingIntent)
                }
            }
            return
        }

        if (action == "com.kinetic.ACTION_COMPLETE") {
            // Dismiss active notification
            val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as? NotificationManager
            nm?.cancel(alarmId.hashCode())

            // Update SQLite database to mark task completed
            if (alarmId.isNotEmpty()) {
                try {
                    val actualTaskId = alarmId.removeSuffix("_alarm")
                    val dbPath = context.getDatabasePath("kinetic_productivity.db")
                    if (dbPath.exists()) {
                        val db = android.database.sqlite.SQLiteDatabase.openDatabase(
                            dbPath.absolutePath,
                            null,
                            android.database.sqlite.SQLiteDatabase.OPEN_READWRITE
                        )
                        db.execSQL("UPDATE tasks SET isCompleted = 1 WHERE id = ?", arrayOf(actualTaskId))
                        db.close()
                    }
                } catch (e: Exception) {
                    e.printStackTrace()
                }
            }
            return
        }

        // Acquire WakeLock to keep CPU awake during execution
        val powerManager = context.getSystemService(Context.POWER_SERVICE) as? PowerManager
        val wakeLock = powerManager?.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK or PowerManager.ACQUIRE_CAUSES_WAKEUP,
            "Kinetic:AlarmWakeLock"
        )
        wakeLock?.acquire(3000) // Keep awake for 3 seconds

        // If this task is linked to Void, activate the lock regardless of alarm type
        if (sendToVoid && blockedPackages.isNotEmpty()) {
            val farFutureMs = System.currentTimeMillis() + (365L * 24 * 60 * 60 * 1000)
            val voidPrefs = context.getSharedPreferences("kinetic_void_prefs", Context.MODE_PRIVATE)
            voidPrefs.edit().apply {
                putBoolean("void_active", true)
                putString("blocked_packages", blockedPackages)
                putLong("lock_until_ms", farFutureMs)
                putString("task_id", alarmId)
                putString("task_name", title)
                putString("lock_type", "task")
                putString("lock_reason", "incomplete")
                apply()
            }

            // 1. Play looping alarm sound via foreground service
            val serviceIntent = Intent(context, AlarmService::class.java).apply {
                putExtra("alarm_id", alarmId)
                putExtra("alarm_title", "OVERDUE TASK: $title")
                putExtra("is_void_lockout", true)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(serviceIntent)
                } else {
                    context.startService(serviceIntent)
                }
            } catch (_: Exception) {}

            // 2. Launch the fullscreen Void lockout overlay
            val lockIntent = Intent(context, VoidLockActivity::class.java).apply {
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                putExtra("task_name", title)
                putExtra("task_id", alarmId)
                putExtra("lock_until_ms", farFutureMs)
                putExtra("lock_type", "task")
                putExtra("lock_reason", "incomplete")
            }
            try {
                context.startActivity(lockIntent)
            } catch (_: Exception) {}
        }

        if (type == "full_screen") {
            // Start the Foreground Service to play music and show the fullscreen notification
            val serviceIntent = Intent(context, AlarmService::class.java).apply {
                putExtra("alarm_id", alarmId)
                putExtra("alarm_title", title)
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(serviceIntent)
            } else {
                context.startService(serviceIntent)
            }
            
            // Also attempt to start the activity directly to ensure immediate visual pop
            val activityIntent = Intent(context, AlarmAlertActivity::class.java).apply {
                putExtra("alarm_id", alarmId)
                putExtra("alarm_title", title)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
            }
            context.startActivity(activityIntent)
        } else {
            // Push Notification — Samsung One UI style
            showPushNotification(context, alarmId, title)
        }
    }

    private fun showPushNotification(context: Context, alarmId: String, title: String) {
        val channelId = "kinetic_push_reminders_v9"
        val channelName = "Kinetic Task Reminders"
        val nm = context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            if (nm.getNotificationChannel(channelId) == null) {
                val soundUri = RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)
                val attrs = AudioAttributes.Builder()
                    .setUsage(AudioAttributes.USAGE_NOTIFICATION)
                    .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                    .build()
                val channel = NotificationChannel(
                    channelId,
                    channelName,
                    NotificationManager.IMPORTANCE_HIGH
                ).apply {
                    description = "High priority task and event reminder pop-ups"
                    enableVibration(true)
                    vibrationPattern = longArrayOf(0, 220, 120, 220)
                    enableLights(true)
                    lightColor = 0xFFFFB800.toInt()
                    setSound(soundUri, attrs)
                    lockscreenVisibility = android.app.Notification.VISIBILITY_PUBLIC
                }
                nm.createNotificationChannel(channel)
            }
        }

        val appIntent = Intent(context, MainActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        } else {
            PendingIntent.FLAG_UPDATE_CURRENT
        }
        val notifId = alarmId.hashCode()
        val tapPi = PendingIntent.getActivity(context, notifId, appIntent, flags)

        val snoozeIntent = Intent(context, AlarmReceiver::class.java).apply {
            action = "com.kinetic.ACTION_SNOOZE"
            putExtra("alarm_id", alarmId)
            putExtra("alarm_title", title)
        }
        val snoozePi = PendingIntent.getBroadcast(context, notifId + 1, snoozeIntent, flags)

        val completeIntent = Intent(context, AlarmReceiver::class.java).apply {
            action = "com.kinetic.ACTION_COMPLETE"
            putExtra("alarm_id", alarmId)
        }
        val completePi = PendingIntent.getBroadcast(context, notifId + 2, completeIntent, flags)

        val notification = NotificationCompat.Builder(context, channelId)
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle(title)
            .setContentText("Kinetic task reminder — tap to open or swipe to dismiss")
            .setStyle(
                NotificationCompat.BigTextStyle()
                    .bigText("$title\nScheduled Kinetic reminder. Mark done or snooze for 10 minutes.")
            )
            .setColor(0xFFFFB800.toInt())
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_REMINDER)
            .setDefaults(NotificationCompat.DEFAULT_ALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setOngoing(false)
            .setAutoCancel(true)
            .setContentIntent(tapPi)
            .addAction(android.R.drawable.ic_lock_idle_alarm, "SNOOZE 10M", snoozePi)
            .addAction(android.R.drawable.ic_menu_save, "MARK DONE", completePi)
            .build()

        nm.notify(notifId, notification)
    }
}
