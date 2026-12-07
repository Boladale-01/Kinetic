package com.kinetic.kinetic_app

import android.content.Context
import android.content.Intent
import android.graphics.Color
import android.widget.RemoteViews
import android.widget.RemoteViewsService
import org.json.JSONArray

class CalendarWidgetService : RemoteViewsService() {
    override fun onGetViewFactory(intent: Intent): RemoteViewsFactory {
        return CalendarWidgetFactory(applicationContext)
    }
}

class CalendarWidgetFactory(
    private val context: Context
) : RemoteViewsService.RemoteViewsFactory {

    private var agendaItems: List<AgendaItem> = emptyList()

    data class AgendaItem(
        val id: String,
        val title: String,
        val type: String,
        val time: String,
        val day: String,
        val colorCode: String,
        val isCompleted: Boolean
    )

    override fun onCreate() {
        loadData()
    }

    override fun onDataSetChanged() {
        loadData()
    }

    override fun onDestroy() {
        agendaItems = emptyList()
    }

    override fun getCount(): Int = agendaItems.size

    override fun getViewAt(position: Int): RemoteViews? {
        if (position < 0 || position >= agendaItems.size) return null
        val item = agendaItems[position]

        val views = RemoteViews(context.packageName, R.layout.calendar_widget_item)
        views.setTextViewText(R.id.item_day, item.day.uppercase())
        views.setTextViewText(R.id.item_title, item.title)
        views.setTextViewText(R.id.item_time, item.time)

        // Set accent bar color
        try {
            val color = Color.parseColor(item.colorCode)
            views.setInt(R.id.item_accent_bar, "setBackgroundColor", color)
        } catch (_: Exception) {
            views.setInt(R.id.item_accent_bar, "setBackgroundColor", Color.parseColor("#FFB800"))
        }

        // Set text styles if task is completed
        if (item.isCompleted) {
            views.setTextColor(R.id.item_title, Color.parseColor("#444444"))
            views.setTextColor(R.id.item_time, Color.parseColor("#444444"))
        } else {
            views.setTextColor(R.id.item_title, Color.parseColor("#FFFFFF"))
            views.setTextColor(R.id.item_time, Color.parseColor("#888888"))
        }

        return views
    }

    override fun getLoadingView(): RemoteViews? = null

    override fun getViewTypeCount(): Int = 1

    override fun getItemId(position: Int): Long = position.hashCode().toLong()

    override fun hasStableIds(): Boolean = true

    private fun loadData() {
        val prefs = context.getSharedPreferences("kinetic_prefs", Context.MODE_PRIVATE)
        val jsonStr = prefs.getString("weekly_agenda_json", "[]") ?: "[]"
        val newList = mutableListOf<AgendaItem>()
        try {
            val arr = JSONArray(jsonStr)
            for (i in 0 until arr.length()) {
                val obj = arr.getJSONObject(i)
                newList.add(
                    AgendaItem(
                        id = obj.optString("id", i.toString()),
                        title = obj.optString("title", ""),
                        type = obj.optString("type", "task"),
                        time = obj.optString("time", ""),
                        day = obj.optString("day", ""),
                        colorCode = obj.optString("color", "#FFB800"),
                        isCompleted = obj.optBoolean("isCompleted", false)
                    )
                )
            }
        } catch (_: Exception) {}
        agendaItems = newList
    }
}
