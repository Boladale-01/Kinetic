package com.kinetic.kinetic_app

import android.accessibilityservice.AccessibilityService
import android.accessibilityservice.AccessibilityServiceInfo
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Handler
import android.os.Looper
import android.view.accessibility.AccessibilityEvent
import android.provider.Settings

class VoidOverlayService : AccessibilityService() {

    private val handler = Handler(Looper.getMainLooper())
    private var lastLaunchTime = 0L

    override fun onServiceConnected() {
        val info = AccessibilityServiceInfo().apply {
            eventTypes = AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED
            feedbackType = AccessibilityServiceInfo.FEEDBACK_GENERIC
            flags = AccessibilityServiceInfo.FLAG_INCLUDE_NOT_IMPORTANT_VIEWS
            notificationTimeout = 100
        }
        serviceInfo = info
    }

    override fun onAccessibilityEvent(event: AccessibilityEvent?) {
        if (event?.eventType != AccessibilityEvent.TYPE_WINDOW_STATE_CHANGED) return
        val pkg = event.packageName?.toString() ?: return

        // Ignore our own package and system UI
        if (pkg == packageName) return
        if (pkg == "com.android.systemui") return

        val prefs = getSharedPreferences("kinetic_void_prefs", Context.MODE_PRIVATE)
        val voidActive = prefs.getBoolean("void_active", false)
        if (!voidActive) return

        // Check temporary bypass (e.g. from emergency override PIN)
        val now = System.currentTimeMillis()
        val bypassUntil = prefs.getLong("bypass_until", 0L)
        if (now < bypassUntil) return

        val lockType = prefs.getString("lock_type", "session") ?: "session"
        val lockUntilMs = prefs.getLong("lock_until_ms", 0L)

        // For session locks: check if the timer has expired
        if (lockType == "session" && now >= lockUntilMs) return

        // Check if this package is in the blocked list
        val blockedPackagesRaw = prefs.getString("blocked_packages", "") ?: ""
        if (blockedPackagesRaw.isEmpty()) return

        val blockedPackages = blockedPackagesRaw.split(",").map { it.trim() }.filter { it.isNotEmpty() }
        if (!blockedPackages.contains(pkg)) return

        val lockReason = prefs.getString("lock_reason", "incomplete") ?: "incomplete"

        val hasOverlay = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
            Settings.canDrawOverlays(this)
        } else {
            true
        }

        if (!hasOverlay) {
            performGlobalAction(GLOBAL_ACTION_HOME)
        }

        val nowTime = System.currentTimeMillis()
        if (VoidLockActivity.isOverlayVisible || (nowTime - lastLaunchTime < 1500L)) {
            if (!hasOverlay) {
                performGlobalAction(GLOBAL_ACTION_HOME)
            }
            return
        }
        lastLaunchTime = nowTime

        val intent = Intent(this, VoidLockActivity::class.java).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            putExtra("task_name", prefs.getString("task_name", "DEEP WORK FOCUS"))
            putExtra("task_id", prefs.getString("task_id", ""))
            putExtra("lock_until_ms", lockUntilMs)
            putExtra("lock_type", lockType)
            putExtra("lock_reason", lockReason)
        }

        var startSuccess = false
        try {
            startActivity(intent)
            startSuccess = true
        } catch (e: Exception) {
            android.util.Log.e("VoidOverlayService", "Failed to start VoidLockActivity directly: $e")
        }

        if (!startSuccess) {
            performGlobalAction(GLOBAL_ACTION_HOME)
            handler.postDelayed({
                try {
                    val nm = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
                    val channelId = "VoidProtocolChannel"
                    if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                        val channel = NotificationChannel(
                            channelId,
                            "Void Lockout Service",
                            NotificationManager.IMPORTANCE_HIGH
                        ).apply {
                            description = "Active enforcement of Void app restrictions"
                            setSound(null, null)
                            enableVibration(false)
                        }
                        nm.createNotificationChannel(channel)
                    }

                    val piFlags = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.M) {
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                    } else {
                        PendingIntent.FLAG_UPDATE_CURRENT
                    }

                    val pi = PendingIntent.getActivity(this, 9999, intent, piFlags)

                    val builder = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                        android.app.Notification.Builder(this, channelId)
                    } else {
                        @Suppress("DEPRECATION")
                        android.app.Notification.Builder(this)
                    }

                    builder.setSmallIcon(android.R.drawable.ic_lock_idle_alarm)
                        .setContentTitle("VOID LOCKOUT ACTIVE")
                        .setContentText("Restricted application intercepted.")
                        .setPriority(android.app.Notification.PRIORITY_HIGH)
                        .setCategory(android.app.Notification.CATEGORY_ALARM)
                        .setFullScreenIntent(pi, true)
                        .setAutoCancel(true)

                    nm.notify(9999, builder.build())
                } catch (ex: Exception) {
                    android.util.Log.e("VoidOverlayService", "Failed to post full-screen notification fallback: $ex")
                }
            }, 80L)
        }
    }

    override fun onInterrupt() {}
}
