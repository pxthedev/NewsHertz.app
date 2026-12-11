package app.radar.radar

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.graphics.Color
import android.widget.RemoteViews
import es.antonborri.home_widget.HomeWidgetProvider
import org.json.JSONObject
import java.time.DayOfWeek
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.temporal.ChronoUnit

private const val LIME = "#D4FF3A"
private const val AMBER = "#FF9F0A"
private const val MUTED = "#8E8E93"
private const val WHITE = "#FFFFFF"

/** A partir desta hora, sem leitura no dia, a sequência aparece "em risco". */
private const val RISK_HOUR = 18

/**
 * Sequência vista agora, a partir do retrato gravado pelo app
 * (lib/services/streak_widgets.dart, chave streak_state). O widget deduz a
 * virada do dia sozinho: quem leu ontem e ainda não hoje segue com a
 * sequência, mas pendente; depois de um dia inteiro sem leitura ela zera.
 */
internal data class StreakView(
    val days: Int,
    val readToday: Boolean,
    val atRisk: Boolean,
    val hoursLeft: Int,
    val perDay: List<Int>,
    val scoops: Int,
    val todayIndex: Int,
)

internal fun streakView(raw: String?, now: LocalDateTime = LocalDateTime.now()): StreakView? {
    if (raw == null) return null
    return try {
        val json = JSONObject(raw)
        val day = LocalDate.parse(json.getString("day"))
        val today = now.toLocalDate()
        val storedDays = json.optInt("streakDays").coerceAtLeast(0)
        val lastRead = when {
            json.optBoolean("readToday") -> day
            storedDays > 0 -> day.minusDays(1)
            else -> null
        }
        val sinceLastRead = lastRead?.let { ChronoUnit.DAYS.between(it, today).coerceAtLeast(0) }
        val readToday = sinceLastRead == 0L
        val days = if (sinceLastRead == null || sinceLastRead >= 2) 0 else storedDays
        val sameWeek = day.with(DayOfWeek.MONDAY) == today.with(DayOfWeek.MONDAY)
        val stored = json.optJSONArray("perDay")
        val perDay = (0 until 7).map { i -> if (sameWeek) stored?.optInt(i) ?: 0 else 0 }
        StreakView(
            days = days,
            readToday = readToday,
            atRisk = !readToday && days > 0 && now.hour >= RISK_HOUR,
            hoursLeft = 24 - now.hour,
            perDay = perDay,
            scoops = if (sameWeek) json.optInt("scoops") else 0,
            todayIndex = today.dayOfWeek.value - 1,
        )
    } catch (e: Exception) {
        null
    }
}

internal fun statusText(view: StreakView): String = when {
    view.readToday -> "✓ Lido hoje"
    view.atRisk && view.hoursLeft <= 1 -> "Leia hoje: falta menos de 1 h"
    view.atRisk -> "Leia hoje: faltam ${view.hoursLeft} h"
    view.days > 0 -> "Leia hoje para manter"
    else -> "Leia uma matéria para começar"
}

private val dotIds = intArrayOf(R.id.dot0, R.id.dot1, R.id.dot2, R.id.dot3, R.id.dot4, R.id.dot5, R.id.dot6)

private fun openApp(context: Context, requestCode: Int): PendingIntent {
    val intent = Intent(context, MainActivity::class.java).apply {
        flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
    }
    return PendingIntent.getActivity(
        context, requestCode, intent, PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
    )
}

/** Parte comum aos dois tamanhos: número, status, cor da borda e pontos da semana. */
private fun bind(views: RemoteViews, view: StreakView?) {
    if (view == null) {
        views.setTextViewText(R.id.streak_days, "–")
        views.setTextViewText(R.id.streak_status, "Abra o app para ver sua sequência")
        views.setTextColor(R.id.streak_status, Color.parseColor(MUTED))
        dotIds.forEach { views.setImageViewResource(it, R.drawable.streak_dot_off) }
        return
    }
    views.setInt(
        R.id.widget_root, "setBackgroundResource",
        if (view.atRisk) R.drawable.streak_widget_bg_risk else R.drawable.news_widget_bg,
    )
    views.setTextViewText(R.id.streak_days, view.days.toString())
    views.setTextColor(R.id.streak_days, Color.parseColor(if (view.atRisk) WHITE else LIME))
    views.setTextViewText(R.id.streak_unit, if (view.days == 1) "dia" else "dias")
    views.setTextViewText(R.id.streak_status, statusText(view))
    views.setTextColor(
        R.id.streak_status,
        Color.parseColor(
            when {
                view.readToday -> LIME
                view.atRisk -> AMBER
                else -> MUTED
            },
        ),
    )
    dotIds.forEachIndexed { i, id ->
        val drawable = when {
            view.perDay[i] > 0 -> R.drawable.streak_dot_on
            i == view.todayIndex -> if (view.atRisk) R.drawable.streak_dot_risk else R.drawable.streak_dot_today
            else -> R.drawable.streak_dot_off
        }
        views.setImageViewResource(id, drawable)
    }
}

/** Widget pequeno: dias seguidos, se já leu hoje e a semana em pontos. */
class StreakWidgetSmall : HomeWidgetProvider() {
    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val view = streakView(widgetData.getString("streak_state", null))
        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.streak_widget_small)
            bind(views, view)
            views.setOnClickPendingIntent(R.id.widget_root, openApp(context, 5000 + widgetId))
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}

/** Widget médio: a sequência e a semana dia a dia, com os furos lidos. */
class StreakWidgetMedium : HomeWidgetProvider() {
    private val dayIds = intArrayOf(R.id.day0, R.id.day1, R.id.day2, R.id.day3, R.id.day4, R.id.day5, R.id.day6)

    override fun onUpdate(
        context: Context,
        appWidgetManager: AppWidgetManager,
        appWidgetIds: IntArray,
        widgetData: SharedPreferences,
    ) {
        val view = streakView(widgetData.getString("streak_state", null))
        for (widgetId in appWidgetIds) {
            val views = RemoteViews(context.packageName, R.layout.streak_widget_medium)
            bind(views, view)
            dayIds.forEachIndexed { i, id ->
                views.setTextColor(id, Color.parseColor(if (view?.todayIndex == i) WHITE else MUTED))
            }
            val summary = if (view == null) {
                ""
            } else {
                val daysRead = view.perDay.count { it > 0 }
                val scoops = if (view.scoops == 1) "1 furo" else "${view.scoops} furos"
                "$daysRead de 7 dias · $scoops"
            }
            views.setTextViewText(R.id.week_summary, summary)
            views.setOnClickPendingIntent(R.id.widget_root, openApp(context, 6000 + widgetId))
            appWidgetManager.updateAppWidget(widgetId, views)
        }
    }
}
