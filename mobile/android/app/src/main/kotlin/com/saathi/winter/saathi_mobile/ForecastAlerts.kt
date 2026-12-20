package com.saathi.winter.saathi_mobile

import android.Manifest
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.job.JobInfo
import android.app.job.JobParameters
import android.app.job.JobScheduler
import android.app.job.JobService
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Network
import android.os.Build
import android.os.Handler
import android.os.Looper
import org.json.JSONObject
import java.net.URL
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.TimeZone
import javax.net.ssl.HttpsURLConnection

internal class ForecastAlerts(private val context: Context) {
    private val prefs = context.getSharedPreferences("forecast-advisories", Context.MODE_PRIVATE)
    private val jobs = context.getSystemService(JobScheduler::class.java)
    private val notifications = context.getSystemService(NotificationManager::class.java)

    fun region() = prefs.getString("region", null)

    fun setRegion(city: String, lat: Double, lon: Double) = synchronized(lock) {
        require(city.length in 1..80 && lat in -90.0..90.0 && lon in -180.0..180.0)
        val value = JSONObject().put("city",city).put("lat",lat).put("lon",lon).toString()
        if (region() != value) {
            prefs.edit().putString("region",value).remove("seen").apply()
            notifications.cancel(NOTICE)
            if (canCheck()) jobs.schedule(task(INITIAL).setMinimumLatency(1L).build())
        }
    }

    fun needsPermission() = Build.VERSION.SDK_INT >= 33 &&
        context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED

    fun status(): String = when {
        Build.VERSION.SDK_INT < 26 -> "unsupported"
        !prefs.getBoolean("enabled", false) || region() == null -> "off"
        !allowed() -> "blocked"
        jobs.getPendingJob(PERIODIC) != null -> "scheduled"
        else -> "unavailable"
    }

    private fun allowed(): Boolean = Build.VERSION.SDK_INT >= 26 &&
        !needsPermission() && notifications.areNotificationsEnabled() &&
        notifications.getNotificationChannel(CHANNEL)?.importance != NotificationManager.IMPORTANCE_NONE

    fun setEnabled(enabled: Boolean, language: String): String = synchronized(lock) {
        if (Build.VERSION.SDK_INT < 26) return@synchronized "unsupported"
        if (!enabled) {
            prefs.edit().putBoolean("enabled", false).remove("seen").apply()
            jobs.cancel(PERIODIC)
            jobs.cancel(INITIAL)
            notifications.cancel(NOTICE)
            return@synchronized "off"
        }
        if (region() == null) return@synchronized "unavailable"
        notifications.createNotificationChannel(NotificationChannel(
            CHANNEL, "Local forecast advisories", NotificationManager.IMPORTANCE_DEFAULT,
        ))
        if (!allowed()) return@synchronized "blocked"
        prefs.edit().putBoolean("enabled", true)
            .putString("language", language.takeIf { it in setOf("hi", "hinglish") } ?: "en").apply()
        if (jobs.getPendingJob(PERIODIC) == null) {
            val periodic = jobs.schedule(task(PERIODIC).setPeriodic(60 * 60 * 1000L).setPersisted(true).build())
            if (periodic != JobScheduler.RESULT_SUCCESS) {
                prefs.edit().putBoolean("enabled", false).apply()
                return@synchronized "unavailable"
            }
            jobs.schedule(task(INITIAL).setMinimumLatency(1L).build())
        }
        "scheduled"
    }

    private fun task(id: Int) = JobInfo.Builder(id, ComponentName(context, ForecastAlertJob::class.java))
        .setRequiredNetworkType(JobInfo.NETWORK_TYPE_ANY)

    fun canCheck() = region() != null && prefs.getBoolean("enabled", false) && allowed()

    fun applyForecast(hours: List<WeatherHour>) = synchronized(lock) {
        if (!canCheck() || Build.VERSION.SDK_INT < 26) return@synchronized
        val advisory = ForecastAlertPolicy.assess(hours, System.currentTimeMillis() / 1000)
            ?: return@synchronized
        if (advisory.flags == 0) {
            prefs.edit().remove("seen").apply()
            notifications.cancel(NOTICE)
            return@synchronized
        }
        val seen = prefs.getInt("seen", 0)
        val fresh = ForecastAlertPolicy.novel(advisory.flags, seen)
        val validUntil = advisory.lastHour * 1000
        if (fresh == 0) return@synchronized
        val language = prefs.getString("language", "en")
        val labels = listOf(
            Triple(ForecastAlertPolicy.FREEZING, "freezing feels-like temperature", "जमाव जैसी ठंड"),
            Triple(ForecastAlertPolicy.COLD, "very cold", "काफ़ी ठंड"),
            Triple(ForecastAlertPolicy.SNOW, "snow", "बर्फ़बारी"),
            Triple(ForecastAlertPolicy.RAIN, "heavy or freezing rain", "तेज़ या जमने वाली बारिश"),
            Triple(ForecastAlertPolicy.STORM, "thunderstorms", "गरज वाले तूफ़ान"),
            Triple(ForecastAlertPolicy.WIND, "strong winds", "तेज़ हवा"),
        )
        val summary = labels.filter { (flag) ->
            advisory.flags and flag != 0 &&
                !(flag == ForecastAlertPolicy.COLD && advisory.flags and ForecastAlertPolicy.FREEZING != 0)
        }.joinToString(", ") { if (language == "hi") it.third else it.second }
        val valid = SimpleDateFormat("d MMM, h:mm a", Locale.ENGLISH).apply {
            timeZone = TimeZone.getTimeZone("Asia/Kolkata")
        }.format(Date(validUntil))
        val city = JSONObject(region() ?: return@synchronized).getString("city")
        val title = when (language) {
            "hi" -> "$city मौसम पूर्वानुमान"
            "hinglish" -> "$city weather forecast"
            else -> "$city forecast advisory"
        }
        val body = when (language) {
            "hi" -> "Open-Meteo का अनुमान: $summary। $valid IST तक। आधिकारिक चेतावनी के लिए IMD देखें।"
            "hinglish" -> "Open-Meteo ka estimate: $summary, $valid IST tak. Official warnings ke liye IMD dekhein."
            else -> "Open-Meteo model forecast: $summary through $valid IST. Check IMD for official warnings."
        }
        val open = PendingIntent.getActivity(context, NOTICE, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT)
        val notification = Notification.Builder(context, CHANNEL)
            .setSmallIcon(android.R.drawable.ic_menu_info_details)
            .setContentTitle(title).setContentText(body)
            .setStyle(Notification.BigTextStyle().bigText(body))
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .setContentIntent(open).setAutoCancel(true)
            .setTimeoutAfter((validUntil - System.currentTimeMillis()).coerceAtLeast(1))
            .build()
        notifications.notify(NOTICE, notification)
        prefs.edit().putInt("seen", seen or advisory.flags).apply()
    }

    companion object {
        private const val CHANNEL = "saathi-local-forecast"
        private const val PERIODIC = 4601
        private const val INITIAL = 4602
        private const val NOTICE = 4603
        private val lock = Any()
    }
}

class ForecastAlertJob : JobService() {
    private val handler = Handler(Looper.getMainLooper())
    private val active = mutableMapOf<Int, Any>()

    override fun onStartJob(params: JobParameters): Boolean {
        val alerts = ForecastAlerts(applicationContext)
        if (!alerts.canCheck()) return false
        val region = alerts.region() ?: return false
        val token = Any()
        active[params.jobId] = token
        val network = if (Build.VERSION.SDK_INT >= 28) params.network else null
        Thread {
            val forecast = runCatching { loadLocalForecast(network, JSONObject(region)) }.getOrNull()
            handler.post {
                if (active[params.jobId] === token) {
                    active.remove(params.jobId)
                    if (forecast != null && alerts.region() == region) runCatching { alerts.applyForecast(forecast) }
                    jobFinished(params, false)
                }
            }
        }.start()
        return true
    }

    override fun onStopJob(params: JobParameters): Boolean {
        active.remove(params.jobId)
        return false
    }
}

private fun loadLocalForecast(network: Network?, region: JSONObject): List<WeatherHour> {
    val url = URL("https://api.open-meteo.com/v1/forecast?latitude=${region.getDouble("lat")}&longitude=${region.getDouble("lon")}" +
        "&hourly=apparent_temperature,weather_code,wind_speed_10m&forecast_hours=8&timeformat=unixtime&timezone=GMT")
    val connection = (network?.openConnection(url) ?: url.openConnection()) as HttpsURLConnection
    connection.connectTimeout = 4000
    connection.readTimeout = 4000
    connection.instanceFollowRedirects = false
    return try {
        check(connection.responseCode == 200)
        val text = connection.inputStream.bufferedReader(Charsets.UTF_8).use { reader ->
            val buffer = CharArray(1024)
            val body = StringBuilder()
            while (true) {
                val count = reader.read(buffer)
                if (count < 0) break
                check(body.length + count <= 32768)
                body.append(buffer, 0, count)
            }
            body.toString()
        }
        val payload = JSONObject(text)
        check(payload.getInt("utc_offset_seconds") == 0)
        val units = payload.getJSONObject("hourly_units")
        check(units.getString("time") == "unixtime" &&
            units.getString("apparent_temperature") == "°C" &&
            units.getString("weather_code") == "wmo code" &&
            units.getString("wind_speed_10m") == "km/h")
        val hourly = payload.getJSONObject("hourly")
        val time = hourly.getJSONArray("time")
        val feels = hourly.getJSONArray("apparent_temperature")
        val code = hourly.getJSONArray("weather_code")
        val wind = hourly.getJSONArray("wind_speed_10m")
        check(time.length() in 6..12 && listOf(feels, code, wind).all { it.length() == time.length() })
        List(time.length()) { i ->
            WeatherHour(time.getLong(i), feels.getDouble(i), code.getInt(i), wind.getDouble(i))
        }
    } finally {
        connection.disconnect()
    }
}
