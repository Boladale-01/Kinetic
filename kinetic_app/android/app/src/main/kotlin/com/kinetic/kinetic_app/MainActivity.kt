package com.kinetic.kinetic_app

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.content.ComponentName
import android.media.MediaScannerConnection
import android.os.Build
import android.provider.Settings
import android.net.Uri
import android.os.Environment
import android.os.PowerManager
import android.os.VibrationEffect
import android.os.Vibrator
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    private val FOCUS_CHANNEL  = "com.kinetic.app/samsung_background_service"
    private val ALARM_CHANNEL  = "com.kinetic.app/alarm_service"
    private val VOID_CHANNEL   = "com.kinetic.app/void_control"
    private val PREFS_CHANNEL  = "com.kinetic.app/prefs"
    private val MEDIA_CHANNEL  = "com.kinetic.app/media"

    private var launchTool: String? = null

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        handleIntent(intent)
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        handleIntent(intent)
    }

    private fun handleIntent(intent: Intent?) {
        val t = intent?.getStringExtra("tool")
        if (t != null) {
            launchTool = t
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)

        // ── 1. Focus Session Channel ──────────────────────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, FOCUS_CHANNEL)
            .setMethodCallHandler { call, result ->
                val prefs = getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
                when (call.method) {
                    "startService" -> {
                        val title    = call.argument<String>("title") ?: "Focus Session"
                        val duration = call.argument<Int>("duration") ?: 1500
                        val intent = Intent(this, FocusService::class.java).apply {
                            action = "START"
                            putExtra("title", title)
                            putExtra("duration", duration)
                            putExtra("remaining", duration)
                        }
                        startForegroundService(intent)
                        prefs.edit().apply {
                            putString("flutter.focus_title", title)
                            putInt("flutter.focus_duration", duration)
                            putInt("flutter.focus_remaining", duration)
                            putBoolean("flutter.focus_active", true)
                            apply()
                        }
                        FocusWidgetProvider.updateWidget(this)
                        result.success(null)
                    }
                    "updateTimer" -> {
                        val remaining = call.argument<Int>("remaining") ?: 0
                        prefs.edit().putInt("flutter.focus_remaining", remaining).apply()
                        val intent = Intent(this, FocusService::class.java).apply {
                            action = "UPDATE"
                            putExtra("remaining", remaining)
                        }
                        startService(intent)
                        FocusWidgetProvider.updateWidget(this)
                        result.success(null)
                    }
                    "stopService" -> {
                        stopService(Intent(this, FocusService::class.java))
                        prefs.edit().apply {
                            putBoolean("flutter.focus_active", false)
                            putInt("flutter.focus_remaining", 0)
                            apply()
                        }
                        FocusWidgetProvider.updateWidget(this)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }

        // ── 2. Alarm Scheduling Channel ───────────────────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, ALARM_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scheduleAlarm" -> {
                        val id            = call.argument<String>("id") ?: ""
                        val title         = call.argument<String>("title") ?: "Reminder"
                        val triggerTimeMs = call.argument<Long>("triggerTimeMs") ?: 0L
                        val type          = call.argument<String>("type") ?: "push"
                        val sendToVoid    = call.argument<Boolean>("sendToVoid") ?: false
                        val blockedPkgs   = call.argument<String>("blockedPackages") ?: ""

                        if (id.isEmpty() || triggerTimeMs == 0L) { result.success(false); return@setMethodCallHandler }

                        val am = getSystemService(Context.ALARM_SERVICE) as? AlarmManager
                            ?: run { result.success(false); return@setMethodCallHandler }

                        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        else PendingIntent.FLAG_UPDATE_CURRENT

                        val pi = PendingIntent.getBroadcast(
                            this, id.hashCode(),
                            Intent(this, AlarmReceiver::class.java).apply {
                                putExtra("alarm_id", id)
                                putExtra("alarm_title", title)
                                putExtra("alarm_type", type)
                                putExtra("send_to_void", sendToVoid)
                                putExtra("blocked_packages", blockedPkgs)
                            }, flags
                        )

                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S && am.canScheduleExactAlarms())
                                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerTimeMs, pi)
                            else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                                am.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerTimeMs, pi)
                            else
                                am.setExact(AlarmManager.RTC_WAKEUP, triggerTimeMs, pi)
                            result.success(true)
                        } catch (e: Exception) {
                            try { am.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, triggerTimeMs, pi); result.success(true) }
                            catch (ex: Exception) { result.success(false) }
                        }
                    }
                    "cancelAlarm" -> {
                        val id = call.argument<String>("id") ?: ""
                        if (id.isEmpty()) { result.success(false); return@setMethodCallHandler }
                        val am = getSystemService(Context.ALARM_SERVICE) as? AlarmManager
                            ?: run { result.success(false); return@setMethodCallHandler }
                        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                        else PendingIntent.FLAG_UPDATE_CURRENT
                        val pi = PendingIntent.getBroadcast(this, id.hashCode(), Intent(this, AlarmReceiver::class.java), flags)
                        am.cancel(pi)
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }

        // ── 3. Void Control Channel ───────────────────────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, VOID_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "requestOverlayPermission" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION).apply {
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            })
                        }
                        result.success(null)
                    }
                    "requestAccessibilityPermission" -> {
                        startActivity(Intent(Settings.ACTION_ACCESSIBILITY_SETTINGS).apply {
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        })
                        result.success(null)
                    }
                    "isOverlayPermissionGranted" -> {
                        val granted = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                            Settings.canDrawOverlays(this) else true
                        result.success(granted)
                    }
                    "isAccessibilityPermissionGranted" -> {
                        val service = ComponentName(this, VoidOverlayService::class.java)
                        val expectedShort = service.flattenToShortString()
                        val expectedLong = service.flattenToString()
                        val enabledServices = Settings.Secure.getString(
                            contentResolver,
                            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
                        )
                        var enabled = false
                        if (enabledServices != null) {
                            val splitter = android.text.TextUtils.SimpleStringSplitter(':')
                            splitter.setString(enabledServices)
                            while (splitter.hasNext()) {
                                val item = splitter.next()
                                if (item.equals(expectedShort, ignoreCase = true) || 
                                    item.equals(expectedLong, ignoreCase = true)) {
                                    enabled = true
                                    break
                                }
                                val component = ComponentName.unflattenFromString(item)
                                if (component != null && 
                                    component.packageName == packageName && 
                                    component.className.endsWith("VoidOverlayService")) {
                                    enabled = true
                                    break
                                }
                            }
                        }
                        result.success(enabled)
                    }
                    "setActiveVoidLock" -> {
                        val packages     = call.argument<List<String>>("packages") ?: emptyList()
                        val lockUntilMs  = call.argument<Long>("lockUntilMs") ?: 0L
                        val taskId       = call.argument<String>("taskId") ?: ""
                        val taskName     = call.argument<String>("taskName") ?: ""
                        val lockType     = call.argument<String>("lockType") ?: "task"
                        val lockReason   = call.argument<String>("lockReason") ?: "incomplete"
                        val voidPrefs    = getSharedPreferences("kinetic_void_prefs", Context.MODE_PRIVATE)
                        voidPrefs.edit().apply {
                            putBoolean("void_active", true)
                            putString("blocked_packages", packages.joinToString(","))
                            putLong("lock_until_ms", lockUntilMs)
                            putString("task_id", taskId)
                            putString("task_name", taskName)
                            putString("lock_type", lockType)
                            putString("lock_reason", lockReason)
                            apply()
                        }
                        result.success(null)
                    }
                    "clearVoidLock" -> {
                        val voidPrefs = getSharedPreferences("kinetic_void_prefs", Context.MODE_PRIVATE)
                        voidPrefs.edit().apply {
                            putBoolean("void_active", false)
                            putString("blocked_packages", "")
                            apply()
                        }
                        result.success(null)
                    }
                    "isBatteryOptimizationIgnoring" -> {
                        val pm = getSystemService(Context.POWER_SERVICE) as PowerManager
                        val ignoring = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            pm.isIgnoringBatteryOptimizations(packageName)
                        } else {
                            true
                        }
                        result.success(ignoring)
                    }
                    "requestIgnoreBatteryOptimization" -> {
                        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            try {
                                startActivity(Intent(Settings.ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS).apply {
                                    data = Uri.parse("package:$packageName")
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                })
                            } catch (e: Exception) {
                                try {
                                    startActivity(Intent(Settings.ACTION_IGNORE_BATTERY_OPTIMIZATION_SETTINGS).apply {
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    })
                                } catch (_: Exception) {}
                            }
                        }
                        result.success(null)
                    }
                    "vibrate" -> {
                        val duration = call.argument<Int>("duration") ?: 50
                        val amplitude = call.argument<Int>("amplitude") ?: 128
                        val vibrator = getSystemService(Context.VIBRATOR_SERVICE) as? Vibrator
                        if (vibrator != null && vibrator.hasVibrator()) {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                vibrator.vibrate(VibrationEffect.createOneShot(duration.toLong(), amplitude))
                            } else {
                                @Suppress("DEPRECATION")
                                vibrator.vibrate(duration.toLong())
                            }
                        }
                        result.success(null)
                    }
                    "openNotificationSettings" -> {
                        val intent = Intent().apply {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                                action = Settings.ACTION_APP_NOTIFICATION_SETTINGS
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                            } else {
                                action = "android.settings.APP_NOTIFICATION_SETTINGS"
                                putExtra("app_package", packageName)
                                putExtra("app_uid", applicationInfo.uid)
                            }
                            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                        }
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    "openLockScreenNotificationSettings" -> {
                        // On Android 8+ open the specific notification channel settings page
                        // so the user can toggle "Show on lock screen" for our focus channel
                        val intent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                            Intent(Settings.ACTION_CHANNEL_NOTIFICATION_SETTINGS).apply {
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                putExtra(Settings.EXTRA_CHANNEL_ID, "KineticFocusChannel_v5")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        } else {
                            Intent().apply {
                                action = Settings.ACTION_APP_NOTIFICATION_SETTINGS
                                putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                        }
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // ── 4. SharedPreferences Persistence Channel ──────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, PREFS_CHANNEL)
            .setMethodCallHandler { call, result ->
                val voidPrefs = getSharedPreferences("kinetic_void_state", Context.MODE_PRIVATE)
                when (call.method) {
                    "saveVoidState" -> {
                        val taskId              = call.argument<String>("taskId") ?: ""
                        val taskName            = call.argument<String>("taskName") ?: ""
                        val intensity           = call.argument<String>("intensity") ?: "standard"
                        val lockStartMs         = call.argument<Long>("lockStartMs") ?: 0L
                        val lockDurationMinutes = call.argument<Int>("lockDurationMinutes") ?: 25
                        val blockedPackages     = call.argument<List<String>>("blockedPackages") ?: emptyList()
                        voidPrefs.edit().apply {
                            putBoolean("void_active", true)
                            putString("task_id", taskId)
                            putString("task_name", taskName)
                            putString("intensity", intensity)
                            putLong("lock_start_ms", lockStartMs)
                            putInt("lock_duration_minutes", lockDurationMinutes)
                            putString("blocked_packages", blockedPackages.joinToString(","))
                            apply()
                        }
                        // Also update widget
                        FocusWidgetProvider.updateWidget(this)
                        result.success(null)
                    }
                    "loadVoidState" -> {
                        if (!voidPrefs.getBoolean("void_active", false)) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        val map = mapOf(
                            "taskId"              to (voidPrefs.getString("task_id", "") ?: ""),
                            "taskName"            to (voidPrefs.getString("task_name", "") ?: ""),
                            "intensity"           to (voidPrefs.getString("intensity", "standard") ?: "standard"),
                            "lockStartMs"         to voidPrefs.getLong("lock_start_ms", 0L),
                            "lockDurationMinutes" to voidPrefs.getInt("lock_duration_minutes", 25),
                            "blockedPackages"     to (voidPrefs.getString("blocked_packages", "") ?: "")
                        )
                        result.success(map)
                    }
                    "clearVoidState" -> {
                        voidPrefs.edit().clear().apply()
                        FocusWidgetProvider.updateWidget(this)
                        result.success(null)
                    }
                    "savePendingTasks" -> {
                        val titles = call.argument<List<String>>("titles") ?: emptyList()
                        val focusPrefs = getSharedPreferences("kinetic_prefs", Context.MODE_PRIVATE)
                        val jsonArr = org.json.JSONArray(titles).toString()
                        focusPrefs.edit().putString("pending_tasks_json", jsonArr).apply()
                        FocusWidgetProvider.updateWidget(this)
                        result.success(null)
                    }
                    "saveWeeklyAgenda" -> {
                        val agendaJson = call.argument<String>("agendaJson") ?: "[]"
                        val focusPrefs = getSharedPreferences("kinetic_prefs", Context.MODE_PRIVATE)
                        focusPrefs.edit().putString("weekly_agenda_json", agendaJson).apply()
                        CalendarWidgetProvider.updateWidget(this)
                        result.success(null)
                    }
                    "getInstalledApps" -> {
                        java.util.concurrent.Executors.newSingleThreadExecutor().execute {
                            try {
                                val pm = packageManager
                                val launcherIntent = Intent(Intent.ACTION_MAIN, null).apply {
                                    addCategory(Intent.CATEGORY_LAUNCHER)
                                }
                                val resolved = pm.queryIntentActivities(launcherIntent, 0)
                                val seen = HashSet<String>()
                                val list = mutableListOf<Map<String, Any>>()
                                for (ri in resolved) {
                                    val ai = ri.activityInfo?.applicationInfo ?: continue
                                    if (!seen.add(ai.packageName)) continue
                                    val isSystem = (ai.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0
                                    val label = ri.loadLabel(pm)?.toString() ?: ai.packageName
                                    list.add(mapOf(
                                        "packageName" to ai.packageName,
                                        "name" to label,
                                        "isSystem" to isSystem
                                    ))
                                }
                                val sorted = list.sortedBy { (it["name"] as? String)?.lowercase() ?: "" }
                                runOnUiThread { result.success(sorted) }
                            } catch (e: Exception) {
                                runOnUiThread { result.success(emptyList<Map<String, Any>>()) }
                            }
                        }
                    }
                    "getLaunchTool" -> {
                        val t = launchTool
                        launchTool = null // Consume it
                        result.success(t)
                    }
                    "getAppIcon" -> {
                        val packageName = call.argument<String>("packageName") ?: ""
                        if (packageName.isEmpty()) {
                            result.success(null)
                            return@setMethodCallHandler
                        }
                        java.util.concurrent.Executors.newCachedThreadPool().execute {
                            val bytes = getAppIconBytes(packageName)
                            runOnUiThread { result.success(bytes) }
                        }
                    }
                    "getNotificationHealth" -> {
                        val nm = getSystemService(Context.NOTIFICATION_SERVICE) as android.app.NotificationManager
                        val notifEnabled = androidx.core.app.NotificationManagerCompat.from(this).areNotificationsEnabled()
                        val promotedEnabled = try {
                            if (Build.VERSION.SDK_INT >= 35) {
                                val method = android.app.NotificationManager::class.java.getMethod("canPostPromotedNotifications")
                                (method.invoke(nm) as? Boolean) ?: notifEnabled
                            } else {
                                notifEnabled
                            }
                        } catch (_: Exception) {
                            notifEnabled
                        }
                        val alarmManager = getSystemService(Context.ALARM_SERVICE) as AlarmManager
                        val exactAlarms = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                            alarmManager.canScheduleExactAlarms()
                        } else {
                            true
                        }
                        val pm = getSystemService(Context.POWER_SERVICE) as android.os.PowerManager
                        val batteryIgnored = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M) {
                            pm.isIgnoringBatteryOptimizations(packageName)
                        } else {
                            true
                        }
                        val enabledServices = Settings.Secure.getString(
                            contentResolver,
                            Settings.Secure.ENABLED_ACCESSIBILITY_SERVICES
                        ) ?: ""
                        val accessibilityEnabled = enabledServices.contains(packageName, ignoreCase = true)

                        result.success(mapOf(
                            "notificationsEnabled" to notifEnabled,
                            "promotedEnabled" to promotedEnabled,
                            "exactAlarms" to exactAlarms,
                            "batteryIgnored" to batteryIgnored,
                            "accessibilityEnabled" to accessibilityEnabled,
                            "sdkInt" to Build.VERSION.SDK_INT
                        ))
                    }
                    "openPromotedNotificationSettings" -> {
                        try {
                            val intent = if (Build.VERSION.SDK_INT >= 35) {
                                Intent("android.settings.MANAGE_APP_PROMOTED_NOTIFICATIONS").apply {
                                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                            } else {
                                Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                            }
                            startActivity(intent)
                            result.success(true)
                        } catch (_: Exception) {
                            try {
                                val fallback = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                    putExtra(Settings.EXTRA_APP_PACKAGE, packageName)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(fallback)
                                result.success(true)
                            } catch (_: Exception) {
                                result.success(false)
                            }
                        }
                    }
                    "getDeviceAbi" -> {
                        result.success(Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a")
                    }
                    "getUpdateCacheDir" -> {
                        val dir = File(cacheDir, "updates")
                        if (!dir.exists()) dir.mkdirs()
                        result.success(dir.absolutePath)
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        if (path.isEmpty()) {
                            result.success(false)
                            return@setMethodCallHandler
                        }
                        try {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
                                val permIntent = Intent(
                                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                    Uri.parse("package:$packageName")
                                ).apply {
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(permIntent)
                                result.success(false)
                                return@setMethodCallHandler
                            }
                            val file = File(path)
                            val uri = androidx.core.content.FileProvider.getUriForFile(
                                this,
                                "$packageName.fileprovider",
                                file
                            )
                            val installIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(uri, "application/vnd.android.package-archive")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            startActivity(installIntent)
                            result.success(true)
                        } catch (e: Exception) {
                            result.error("INSTALL_ERROR", e.message, null)
                        }
                    }
                    else -> result.notImplemented()
                }
            }

        // ── 5. Media / File Scanner Channel ──────────────────────────────
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, MEDIA_CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "scanFile" -> {
                        val path = call.argument<String>("path") ?: ""
                        if (path.isEmpty()) { result.success(null); return@setMethodCallHandler }
                        MediaScannerConnection.scanFile(
                            this,
                            arrayOf(path),
                            null
                        ) { _, uri ->
                            result.success(uri?.toString())
                        }
                    }
                    "openDownloads" -> {
                        try {
                            // Try to open the specific Kinetic sub-folder in Downloads
                            val kineticDir = File(
                                Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS),
                                "Kinetic"
                            )
                            val intent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(Uri.fromFile(kineticDir), "resource/folder")
                                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                            }
                            try {
                                startActivity(intent)
                            } catch (_: Exception) {
                                // Fallback: open system Downloads via DocumentsUI
                                val fallback = Intent(Intent.ACTION_VIEW).apply {
                                    data = Uri.parse("content://com.android.providers.downloads.documents/root/downloads")
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                try { startActivity(fallback) }
                                catch (_: Exception) {
                                    val generic = Intent(android.provider.MediaStore.ACTION_REVIEW_SECURE).apply {
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    startActivity(generic)
                                }
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun getAppIconBytes(packageName: String): ByteArray? {
        return try {
            val pm = packageManager
            val icon = pm.getApplicationIcon(packageName)
            val bitmap = if (icon is android.graphics.drawable.BitmapDrawable) {
                icon.bitmap
            } else {
                val width = icon.intrinsicWidth.takeIf { it > 0 } ?: 96
                val height = icon.intrinsicHeight.takeIf { it > 0 } ?: 96
                val bmp = android.graphics.Bitmap.createBitmap(width, height, android.graphics.Bitmap.Config.ARGB_8888)
                val canvas = android.graphics.Canvas(bmp)
                icon.setBounds(0, 0, canvas.width, canvas.height)
                icon.draw(canvas)
                bmp
            }
            val resized = android.graphics.Bitmap.createScaledBitmap(bitmap, 96, 96, true)
            val stream = java.io.ByteArrayOutputStream()
            resized.compress(android.graphics.Bitmap.CompressFormat.PNG, 100, stream)
            stream.toByteArray()
        } catch (e: Exception) {
            null
        }
    }
}
