package com.kinetic.kinetic_app

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.widget.RemoteViews

class ConsistencyWidgetProvider : AppWidgetProvider() {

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
                ComponentName(context, ConsistencyWidgetProvider::class.java)
            )
            for (id in ids) updateAppWidget(context, manager, id)
        }

        private fun updateAppWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences("FlutterSharedPreferences", Context.MODE_PRIVATE)
            val streak = prefs.getInt("flutter.user_streak_count", 0)

            val views = RemoteViews(context.packageName, R.layout.consistency_widget_layout)
            views.setTextViewText(R.id.widget_streak_days, "$streak DAYS")

            // Highlight days of the week based on streak count
            val dayTexts = listOf(
                R.id.day_m to "M",
                R.id.day_t to "T",
                R.id.day_w to "W",
                R.id.day_th to "T",
                R.id.day_f to "F",
                R.id.day_s to "S",
                R.id.day_su to "S"
            )

            // Simplistic visual: fill in [x] for completed days in streak
            for (i in 0 until 7) {
                val (id, label) = dayTexts[i]
                if (i < streak % 7) {
                    views.setTextViewText(id, "$label\n[x]")
                    views.setTextColor(id, android.graphics.Color.parseColor("#FFB800"))
                } else {
                    views.setTextViewText(id, "$label\n[ ]")
                    views.setTextColor(id, android.graphics.Color.parseColor("#444444"))
                }
            }

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
