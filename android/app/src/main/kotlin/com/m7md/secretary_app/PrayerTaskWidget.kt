package com.m7md.secretary_app

import android.app.AlarmManager
import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.os.Build
import android.os.Bundle
import android.view.View
import android.widget.RemoteViews
import org.json.JSONArray
import java.util.Calendar

class PrayerTaskWidget : AppWidgetProvider() {

    private data class Item(val source: String, val time: Long, val name: String)

    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        for (id in ids) render(context, manager, id)
        scheduleNextRefresh(context)
    }

    override fun onAppWidgetOptionsChanged(
        context: Context, manager: AppWidgetManager, id: Int, newOptions: Bundle
    ) {
        render(context, manager, id)
        super.onAppWidgetOptionsChanged(context, manager, id, newOptions)
    }

    override fun onDisabled(context: Context) {
        super.onDisabled(context)
        try {
            val am = context.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            am.cancel(refreshIntent(context, intArrayOf()))
        } catch (_: Exception) {}
    }

    override fun onReceive(context: Context, intent: Intent) {
        super.onReceive(context, intent)
        if (intent.action == Intent.ACTION_BOOT_COMPLETED || intent.action == Intent.ACTION_MY_PACKAGE_REPLACED) {
            val mgr = AppWidgetManager.getInstance(context)
            val ids = mgr.getAppWidgetIds(ComponentName(context, PrayerTaskWidget::class.java))
            if (ids.isNotEmpty()) {
                onUpdate(context, mgr, ids)
            }
        }
    }

    // ───────────────────────── الرسم ─────────────────────────
    private fun render(ctx: Context, mgr: AppWidgetManager, id: Int) {
        val prefs = ctx.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
        val views = RemoteViews(ctx.packageName, R.layout.prayer_task_widget)

        // الضغط على الويدجت يفتح التطبيق
        val launch = ctx.packageManager.getLaunchIntentForPackage(ctx.packageName)
        if (launch != null) {
            val pi = PendingIntent.getActivity(
                ctx, 0, launch, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            views.setOnClickPendingIntent(R.id.widget_root, pi)
        }

        val enabled = prefs.getBoolean("w_enabled", true)
        val use24h = prefs.getBoolean("w_24h", false)
        val showTask = prefs.getBoolean("w_show_task", true)
        val showEvent = prefs.getBoolean("w_show_event", true)
        val showPrayer = prefs.getBoolean("w_show_prayer", true)

        // الحجم → عدد الخانات
        val minH = mgr.getAppWidgetOptions(id).getInt(AppWidgetManager.OPTION_APPWIDGET_MIN_HEIGHT, 70)
        val sizeKey = when {
            minH < 110 -> "small"
            minH < 180 -> "medium"
            else -> "large"
        }
        val slotCount = when (sizeKey) { "small" -> 1; "medium" -> 2; else -> 3 }

        val slotIds = arrayOf(
            intArrayOf(R.id.row1, R.id.ic1, R.id.nm1, R.id.dy1, R.id.tm1),
            intArrayOf(R.id.row2, R.id.ic2, R.id.nm2, R.id.dy2, R.id.tm2),
            intArrayOf(R.id.row3, R.id.ic3, R.id.nm3, R.id.dy3, R.id.tm3)
        )

        // إخفاء كل الصفوف الأول
        for (s in slotIds) views.setViewVisibility(s[0], View.GONE)
        views.setViewVisibility(R.id.empty_msg, View.GONE)

        if (!enabled) {
            views.setTextViewText(R.id.empty_msg, "الويدجت متوقف من إعدادات التطبيق")
            views.setViewVisibility(R.id.empty_msg, View.VISIBLE)
            mgr.updateAppWidget(id, views)
            return
        }

        val sources = readSlots(prefs.getString("w_slots", null), sizeKey, slotCount)
        val items = readItems(prefs.getString("w_items", null))
        val currentMillis = System.currentTimeMillis()
        val now = currentMillis - 60_000 // نسيب الحدث لحد دقيقة بعد معاده

        var shown = 0
        for (i in 0 until slotCount) {
            val src = sources[i]
            if (src == "none") continue
            shown++
            val ids5 = slotIds[i]
            views.setViewVisibility(ids5[0], View.VISIBLE)

            val item = pickItem(items, src, now)
            if (item == null) {
                views.setTextViewText(ids5[1], iconFor(src))
                views.setTextViewText(ids5[2], "لا يوجد قادم")
                views.setTextViewText(ids5[3], "")
                views.setTextViewText(ids5[4], "")
                continue
            }

            val name = when (item.source) {
                "prayer" -> if (showPrayer) "صلاة ${item.name}" else "الصلاة القادمة"
                "event" -> if (showEvent) item.name else "مناسبة قادمة"
                else -> if (showTask) item.name else "مهمة قادمة"
            }
            val cal = Calendar.getInstance().apply { timeInMillis = item.time }
            val dayText = dayLabel(cal)
            val remText = remainingLabel(item.time, currentMillis)

            views.setTextViewText(ids5[1], iconFor(item.source))
            views.setTextViewText(ids5[2], name)
            views.setTextViewText(ids5[3], "$dayText • $remText")
            views.setTextViewText(ids5[4], fmtTime(cal, use24h))
        }

        if (shown == 0) {
            views.setTextViewText(R.id.empty_msg, "اضبط الويدجت من إعدادات التطبيق")
            views.setViewVisibility(R.id.empty_msg, View.VISIBLE)
        }

        mgr.updateAppWidget(id, views)
    }

    // ───────────────────────── البيانات ─────────────────────────
    private fun readSlots(json: String?, sizeKey: String, count: Int): List<String> {
        val defaults = when (sizeKey) {
            "small" -> listOf("prayer")
            "medium" -> listOf("prayer", "mix")
            else -> listOf("prayer", "task", "event")
        }
        if (json.isNullOrEmpty()) return defaults
        return try {
            val arr = org.json.JSONObject(json).getJSONArray(sizeKey)
            val list = ArrayList<String>()
            for (i in 0 until count) list.add(if (i < arr.length()) arr.getString(i) else "none")
            list
        } catch (_: Exception) { defaults }
    }

    private fun readItems(json: String?): List<Item> {
        if (json.isNullOrEmpty()) return emptyList()
        val out = ArrayList<Item>()
        try {
            val arr = JSONArray(json)
            for (i in 0 until arr.length()) {
                val o = arr.getJSONObject(i)
                out.add(Item(o.optString("s"), o.optLong("t"), o.optString("n")))
            }
        } catch (_: Exception) {}
        return out
    }

    private fun pickItem(items: List<Item>, src: String, now: Long): Item? {
        val pool = when (src) {
            "prayer" -> items.filter { it.source == "prayer" }
            "task" -> items.filter { it.source == "task" }
            "weekly" -> items.filter { it.source == "weekly" }
            "event" -> items.filter { it.source == "event" }
            "mix" -> items.filter { it.source == "task" || it.source == "weekly" || it.source == "event" }
            else -> emptyList()
        }
        return pool.filter { it.time >= now }.minByOrNull { it.time }
    }

    private fun iconFor(src: String) = when (src) {
        "prayer" -> "🕌"
        "task" -> "📅"
        "weekly" -> "📆"
        "event" -> "⭐"
        else -> "🎯"
    }

    private fun fmtTime(cal: Calendar, use24h: Boolean): String {
        val h = cal.get(Calendar.HOUR_OF_DAY)
        val m = cal.get(Calendar.MINUTE)
        val mm = if (m < 10) "0$m" else "$m"
        return if (use24h) {
            (if (h < 10) "0$h" else "$h") + ":" + mm
        } else {
            val h12 = if (h % 12 == 0) 12 else h % 12
            "$h12:$mm " + (if (h < 12) "ص" else "م")
        }
    }

    private fun dayLabel(cal: Calendar): String {
        val today = Calendar.getInstance()
        val tomorrow = Calendar.getInstance().apply { add(Calendar.DAY_OF_YEAR, 1) }
        fun same(a: Calendar, b: Calendar) =
            a.get(Calendar.YEAR) == b.get(Calendar.YEAR) && a.get(Calendar.DAY_OF_YEAR) == b.get(Calendar.DAY_OF_YEAR)
        if (same(cal, today)) return "اليوم"
        if (same(cal, tomorrow)) return "غدًا"
        val names = arrayOf("الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت")
        return names[cal.get(Calendar.DAY_OF_WEEK) - 1] + " " +
            cal.get(Calendar.DAY_OF_MONTH) + "/" + (cal.get(Calendar.MONTH) + 1)
    }

    private fun remainingLabel(targetTime: Long, nowMillis: Long): String {
        val diff = targetTime - nowMillis
        if (diff <= 0) return "الآن"

        val totalMinutes = diff / 60_000
        if (totalMinutes < 1) return "أقل من دقيقة"
        if (totalMinutes < 60) return "فاضل $totalMinutes د"

        val hours = totalMinutes / 60
        val mins = totalMinutes % 60
        if (hours < 24) {
            return if (mins == 0L) "فاضل $hours س" else "فاضل $hours س و$mins د"
        }

        val days = hours / 24
        val remHours = hours % 24
        return if (remHours == 0L) "فاضل $days يوم" else "فاضل $days ي و$remHours س"
    }

    // ───────────────────────── التحديث الدوري للعداد ─────────────────────────
    private fun refreshIntent(ctx: Context, ids: IntArray): PendingIntent {
        val intent = Intent(ctx, PrayerTaskWidget::class.java).apply {
            action = AppWidgetManager.ACTION_APPWIDGET_UPDATE
            putExtra(AppWidgetManager.EXTRA_APPWIDGET_IDS, ids)
        }
        return PendingIntent.getBroadcast(
            ctx, 7421, intent, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
    }

    private fun scheduleNextRefresh(ctx: Context) {
        try {
            val mgr = AppWidgetManager.getInstance(ctx)
            val ids = mgr.getAppWidgetIds(ComponentName(ctx, PrayerTaskWidget::class.java))
            if (ids.isEmpty()) return

            val prefs = ctx.getSharedPreferences("HomeWidgetPreferences", Context.MODE_PRIVATE)
            if (!prefs.getBoolean("w_enabled", true)) return

            val items = readItems(prefs.getString("w_items", null))
            val now = System.currentTimeMillis()
            val hasUpcoming = items.any { it.time >= now - 60_000 }
            if (!hasUpcoming) return

            // تحديث كل دقيقة طالما يوجد موعد قادم
            val nextTick = now + 60_000
            val am = ctx.getSystemService(Context.ALARM_SERVICE) as AlarmManager
            val pi = refreshIntent(ctx, ids)
            val canExact = if (Build.VERSION.SDK_INT >= 31) am.canScheduleExactAlarms() else true
            if (canExact) am.setExactAndAllowWhileIdle(AlarmManager.RTC, nextTick, pi)
            else am.setAndAllowWhileIdle(AlarmManager.RTC, nextTick, pi)
        } catch (_: Exception) {}
    }
}
