package com.kinetic.kinetic_app

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray

class FocusWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) updateAppWidget(context, appWidgetManager, id)
    }

    companion object {
        fun updateWidget(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, FocusWidgetProvider::class.java)
            )
            for (id in ids) updateAppWidget(context, manager, id)
        }

        private fun updateAppWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val focusPrefs = context.getSharedPreferences("kinetic_prefs", Context.MODE_PRIVATE)
            val voidPrefs  = context.getSharedPreferences("kinetic_void_prefs", Context.MODE_PRIVATE)

            val focusActive   = focusPrefs.getBoolean("focus_active", false)
            val remaining     = focusPrefs.getInt("focus_remaining", 0)
            val focusTitle    = focusPrefs.getString("focus_title", "SYS_READY") ?: "SYS_READY"
            val voidActive    = voidPrefs.getBoolean("void_active", false)
            val taskName      = voidPrefs.getString("task_name", "") ?: ""

            // Load pending tasks from shared JSON blob
            val tasksJson     = focusPrefs.getString("pending_tasks_json", "[]") ?: "[]"
            val pendingTasks  = try {
                val arr = JSONArray(tasksJson)
                (0 until arr.length()).map { arr.getString(it) }
            } catch (_: Exception) { emptyList() }

            val views = RemoteViews(context.packageName, R.layout.focus_widget_layout)

            // ── Status icon ──────────────────────────────────────────────
            when {
                voidActive -> {
                    views.setTextViewText(R.id.widget_status_icon, "[VOID]")
                    views.setTextColor(R.id.widget_status_icon, Color.parseColor("#FF3300"))
                }
                focusActive -> {
                    views.setTextViewText(R.id.widget_status_icon, "[FOCUS]")
                    views.setTextColor(R.id.widget_status_icon, Color.parseColor("#FFB800"))
                }
                else -> {
                    views.setTextViewText(R.id.widget_status_icon, "[IDLE]")
                    views.setTextColor(R.id.widget_status_icon, Color.parseColor("#444444"))
                }
            }

            // ── Task slots ───────────────────────────────────────────────
            val taskIds = listOf(R.id.widget_task1, R.id.widget_task2, R.id.widget_task3)
            if (pendingTasks.isEmpty()) {
                views.setTextViewText(R.id.widget_task1, "· No pending tasks")
                views.setViewVisibility(R.id.widget_task2, View.GONE)
                views.setViewVisibility(R.id.widget_task3, View.GONE)
            } else {
                pendingTasks.take(3).forEachIndexed { i, task ->
                    views.setTextViewText(taskIds[i], "· $task")
                    views.setViewVisibility(taskIds[i], View.VISIBLE)
                }
                for (i in pendingTasks.size until 3) {
                    views.setViewVisibility(taskIds[i], View.GONE)
                }
            }

            // ── Bottom timer ─────────────────────────────────────────────
            if (focusActive && remaining > 0) {
                val m = remaining / 60
                val s = remaining % 60
                views.setTextViewText(R.id.widget_timer_text, "%02d:%02d".format(m, s))
                views.setTextViewText(R.id.widget_preset_text, focusTitle.uppercase())
            } else {
                views.setTextViewText(R.id.widget_timer_text, if (voidActive) "VOID" else "IDLE")
                views.setTextViewText(R.id.widget_preset_text, if (voidActive) taskName.uppercase() else "SYS_READY")
            }

            // ── Sub-status line ───────────────────────────────────────────
            val subText: String
            val subColor: Int
            when {
                voidActive -> { subText = "VOID_LOCK_ACTIVE"; subColor = Color.parseColor("#FF3300") }
                focusActive -> { subText = "STRICT_LOCK_ACTIVE"; subColor = Color.parseColor("#FFB800") }
                else -> { subText = "DEVICE_RESTORED"; subColor = Color.parseColor("#00CC44") }
            }
            views.setTextViewText(R.id.widget_subtext, subText)
            views.setTextColor(R.id.widget_subtext, subColor)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
