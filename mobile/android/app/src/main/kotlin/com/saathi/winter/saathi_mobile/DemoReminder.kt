package com.saathi.winter.saathi_mobile

import android.Manifest
import android.app.AlarmManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import org.json.JSONObject
import java.util.Calendar
import java.util.GregorianCalendar
import java.util.TimeZone

internal class DemoReminder(private val context: Context) {
    companion object {
        const val FIRE = "com.saathi.winter.saathi_mobile.REMINDER"
        private const val CHANNEL = "saathi_demo_reminders"
        private const val NOTIFICATION = 5142
        private const val HOUR = 3_600_000L
    }

    private data class Target(val key: String, val revision: Int, val visitAt: Long) {
        val dueAt get() = visitAt - HOUR
    }

    private val alarms = context.getSystemService(AlarmManager::class.java)!!
    private val notifications = context.getSystemService(NotificationManager::class.java)!!
    private val state = context.getSharedPreferences("saathi-demo-reminder", Context.MODE_PRIVATE)

    private fun target(): Target? {
        val saved = DemoBookingStore(context).read() ?: return null
        val ledger = JSONObject(saved)
        if (ledger.optInt("version") != 1 || ledger.optString("owner") != "demo-owner" ||
            ledger.optString("provider") != "demo-provider" ||
            !ledger.has("pending") || !ledger.isNull("pending")) return null
        val receipt = ledger.optJSONObject("confirmed") ?: return null
        val revision = receipt.optInt("revision")
        if (revision < 1 || revision != ledger.optInt("reminderRevision")) return null
        val operation = receipt.optString("operation")
        if (!Regex("demo-[1-9][0-9]{0,8}").matches(operation) ||
            receipt.optString("reference") != "TEST-$operation") return null
        val date = GregorianCalendar(TimeZone.getTimeZone("Asia/Kolkata")).apply { clear() }
        when (receipt.optString("slot")) {
            "monday" -> date.set(2026, Calendar.DECEMBER, 21, 10, 0)
            "tuesday" -> date.set(2026, Calendar.DECEMBER, 22, 11, 30)
            else -> return null
        }
        return Target("saathi-reminder://demo/$operation/$revision", revision, date.timeInMillis)
    }

    fun needsPermission(): Boolean = synchronized(DemoBookingStore.lock) {
        val selected = target()
        Build.VERSION.SDK_INT >= 33 && selected != null &&
            selected.dueAt > System.currentTimeMillis() &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED
    }

    private fun alarm(key: String, flags: Int): PendingIntent? = PendingIntent.getBroadcast(
        context, NOTIFICATION,
        Intent(context, DemoReminderReceiver::class.java).setAction(FIRE).setData(Uri.parse(key)),
        flags or PendingIntent.FLAG_IMMUTABLE,
    )

    private fun cancelAlarm(key: String) {
        alarm(key, PendingIntent.FLAG_NO_CREATE or PendingIntent.FLAG_ONE_SHOT)?.let {
            alarms.cancel(it)
            it.cancel()
        }
    }

    private fun write(key: String, result: String) {
        check(state.edit().putString("key", key).putString("result", result).commit())
    }

    private fun allowed(): Boolean {
        if (Build.VERSION.SDK_INT >= 33 &&
            context.checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) !=
            PackageManager.PERMISSION_GRANTED) return false
        if (!notifications.areNotificationsEnabled()) return false
        if (Build.VERSION.SDK_INT >= 26) {
            notifications.createNotificationChannel(
                NotificationChannel(
                    CHANNEL, context.getString(R.string.demo_reminder_channel),
                    NotificationManager.IMPORTANCE_DEFAULT,
                ),
            )
            return notifications.getNotificationChannel(CHANNEL)?.importance !=
                NotificationManager.IMPORTANCE_NONE
        }
        return true
    }

    fun reconcile(): Map<String, Any?> = synchronized(DemoBookingStore.lock) {
        val selected = target()
        val previous = state.getString("key", null)
        if (previous != null && previous != selected?.key) {
            cancelAlarm(previous)
            notifications.cancel(NOTIFICATION)
            check(state.edit().clear().commit())
        }
        if (selected == null) return@synchronized mapOf("state" to "off")
        val result = when {
            previous == selected.key && state.getString("result", null) == "posted" -> "posted"
            previous == selected.key && state.getString("result", null) == "posting" ->
                if (notifications.activeNotifications.any { it.id == NOTIFICATION }) "posted" else "unknown"
            !allowed() -> {
                cancelAlarm(selected.key)
                "blocked"
            }
            selected.dueAt <= System.currentTimeMillis() -> {
                cancelAlarm(selected.key)
                "missed"
            }
            else -> {
                val operation = requireNotNull(alarm(selected.key, PendingIntent.FLAG_ONE_SHOT))
                alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, selected.dueAt, operation)
                "scheduled"
            }
        }
        if (result != "unknown") write(selected.key, result)
        mapOf("revision" to selected.revision, "state" to result)
    }

    @Suppress("DEPRECATION")
    fun deliver(key: String?) = synchronized(DemoBookingStore.lock) {
        val selected = target() ?: return@synchronized
        if (key != selected.key || state.getString("key", null) != key ||
            state.getString("result", null) != "scheduled") return@synchronized
        val now = System.currentTimeMillis()
        if (now < selected.dueAt) return@synchronized
        if (now >= selected.visitAt || !allowed()) {
            write(selected.key, if (now >= selected.visitAt) "missed" else "blocked")
            return@synchronized
        }
        write(selected.key, "posting")
        val openApp = PendingIntent.getActivity(
            context, NOTIFICATION, Intent(context, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE,
        )
        val notification = if (Build.VERSION.SDK_INT >= 26) {
            Notification.Builder(context, CHANNEL)
        } else {
            Notification.Builder(context).setDefaults(Notification.DEFAULT_ALL)
        }
        notifications.notify(
            NOTIFICATION,
            notification.setSmallIcon(android.R.drawable.ic_popup_reminder)
                .setContentTitle(context.getString(R.string.demo_reminder_title))
                .setContentText(context.getString(R.string.demo_reminder_body))
                .setVisibility(Notification.VISIBILITY_PUBLIC)
                .setContentIntent(openApp)
                .setAutoCancel(true)
                .build(),
        )
        if (notifications.activeNotifications.any { it.id == NOTIFICATION }) {
            write(selected.key, "posted")
        }
    }
}

class DemoReminderReceiver : BroadcastReceiver() {
    override fun onReceive(context: Context, intent: Intent) {
        runCatching {
            val reminder = DemoReminder(context)
            when (intent.action) {
                DemoReminder.FIRE -> reminder.deliver(intent.dataString)
                Intent.ACTION_BOOT_COMPLETED, Intent.ACTION_MY_PACKAGE_REPLACED,
                Intent.ACTION_TIME_CHANGED, Intent.ACTION_TIMEZONE_CHANGED -> reminder.reconcile()
            }
        }
    }
}
