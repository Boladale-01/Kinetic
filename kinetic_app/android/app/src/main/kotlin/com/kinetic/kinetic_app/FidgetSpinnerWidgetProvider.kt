package com.kinetic.kinetic_app

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.widget.RemoteViews

class FidgetSpinnerWidgetProvider : AppWidgetProvider() {

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray
    ) {
        for (id in appWidgetIds) updateAppWidget(context, appWidgetManager, id)
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == "SPIN_ACTION") {
            // Increment spin frame
            val prefs = context.getSharedPreferences("kinetic_spinner_prefs", Context.MODE_PRIVATE)
            val currentFrame = prefs.getInt("spinner_frame", 0)
            val nextFrame = (currentFrame + 1) % spinnerFrames.size
            prefs.edit().putInt("spinner_frame", nextFrame).apply()

            // Update all widgets
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, FidgetSpinnerWidgetProvider::class.java)
            )
            for (id in ids) updateAppWidget(context, manager, id)
        }
    }

    companion object {
        private val spinnerFrames = listOf(
            "[    |    ]",
            "[   /   ]",
            "[  -  ]",
            "[   \\   ]",
            "[    |    ]",
            "[   /   ]",
            "[  -  ]",
            "[   \\   ]"
        )

        fun updateWidget(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(
                ComponentName(context, FidgetSpinnerWidgetProvider::class.java)
            )
            for (id in ids) updateAppWidget(context, manager, id)
        }

        private fun updateAppWidget(
            context: Context,
            appWidgetManager: AppWidgetManager,
            appWidgetId: Int
        ) {
            val prefs = context.getSharedPreferences("kinetic_spinner_prefs", Context.MODE_PRIVATE)
            val frameIdx = prefs.getInt("spinner_frame", 0)
            val frameArt = spinnerFrames.getOrElse(frameIdx) { spinnerFrames[0] }

            val views = RemoteViews(context.packageName, R.layout.fidget_spinner_widget_layout)
            views.setTextViewText(R.id.widget_spinner_art, frameArt)

            // Intent to trigger SPIN_ACTION broadcast
            val spinIntent = Intent(context, FidgetSpinnerWidgetProvider::class.java).apply {
                action = "SPIN_ACTION"
            }
            val pendingIntent = PendingIntent.getBroadcast(
                context,
                appWidgetId,
                spinIntent,
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.M)
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_MUTABLE
                else PendingIntent.FLAG_UPDATE_CURRENT
            )
            views.setOnClickPendingIntent(R.id.btn_spin, pendingIntent)

            appWidgetManager.updateAppWidget(appWidgetId, views)
        }
    }
}
