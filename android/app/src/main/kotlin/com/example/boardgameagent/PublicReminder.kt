package com.example.boardgameagent

import com.myproject.app_update.WifiJobs

import android.app.NotificationManager
import android.content.Context
import android.content.Intent
import android.os.Build
import dev.appfoundation.app_notifications.AndroidNotifications
import java.net.URI

/** Public reminders follow Android notification permission, independently of account opt-in. */
object PublicReminder {
    private const val PREFS = "public_reminder_v1"
    val channel = AndroidNotifications.Channel("board_public_releases_v1", "资料与版本提醒")
    val childIds=5141..5145
    fun catalogRevision(context: Context)=longValue(context,"catalog_revision")
    const val CATALOG_ID = 5121
    const val RELEASE_ID = 5122
    private fun prefs(context: Context) = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

    fun start(context: Context, reconnect: Boolean = false) {
        val intent = Intent(context, PublicRealtimeService::class.java)
        if (reconnect) intent.action = PublicRealtimeService.ACTION_RECONNECT
        if (Build.VERSION.SDK_INT >= 26) context.startForegroundService(intent)
        else context.startService(intent)
    }

    fun validOrigin(raw: String): String {
        val uri = URI(raw)
        require(uri.scheme == "https" && !uri.host.isNullOrEmpty() && uri.userInfo == null &&
            uri.query == null && uri.fragment == null && (uri.path.isNullOrEmpty() || uri.path == "/"))
        return URI("https", null, uri.host.lowercase(), uri.port, null, null, null).toASCIIString()
    }

    @Synchronized
    fun configure(context: Context, rawOrigin: String, checkUpdates: Boolean) {
        val origin = validOrigin(rawOrigin)
        val p = prefs(context)
        val changed = p.getString("origin", null) != origin
        AndroidNotifications.registerChannel(context, channel)
        val allowed = AndroidNotifications.isAllowed(context, channel.id)
        val wasEnabled = enabled(context)
        val updated = changed || wasEnabled != allowed || p.getBoolean("check_updates", true) != checkUpdates
        if (updated) {
            val editor = p.edit().putString("origin", origin).putBoolean("check_updates", checkUpdates)
                .putBoolean("enabled", allowed).putLong("generation", p.getLong("generation", 0) + 1)
            if (changed) editor.remove("catalog_revision").remove("release_build")
            check(editor.commit())
            WifiJobs.periodic(context)
        }
        if (changed || (!allowed && wasEnabled)) {
            InteractionReminder.reset(context)
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.cancel(CATALOG_ID)
            childIds.forEach { manager.cancel(it) }
            manager.cancel(RELEASE_ID)
        }
        val running = PublicRealtimeService.current != null
        if (!allowed || !InteractionReminder.foreground) {
            // A stale service must not continue listening to a previous origin.
            if (updated && wasEnabled) context.stopService(Intent(context, PublicRealtimeService::class.java))
        } else if (updated || !running) {
            start(context, reconnect = running)
        }
    }

    fun enabled(context: Context): Boolean = prefs(context).getBoolean("enabled", false)

    fun state(context: Context): Map<String, Any> = mapOf(
        "enabled" to enabled(context),
        "allowed" to AndroidNotifications.isAllowed(context, channel.id),
    )

    @Synchronized
    fun snapshot(context: Context): Triple<String, Long, Boolean>? {
        val p = prefs(context)
        if (!p.getBoolean("enabled", false)) return null
        val origin = p.getString("origin", null) ?: return null
        return Triple(origin, p.getLong("generation", 0), p.getBoolean("check_updates", true))
    }

    fun current(context: Context, origin: String, generation: Long): Boolean {
        val p = prefs(context)
        return p.getBoolean("enabled", false) && p.getString("origin", null) == origin && p.getLong("generation", 0) == generation
    }

    fun longValue(context: Context, key: String): Long? {
        val p = prefs(context)
        return if (p.contains(key)) p.getLong(key, 0) else null
    }

    @Synchronized
    fun applyCatalog(context: Context, origin: String, generation: Long, revision: Long,
        show: () -> Boolean): Boolean {
        if (!current(context, origin, generation)) return true
        val old = longValue(context, "catalog_revision")
        when (PublicReminderPolicy.catalog(old, revision)) {
            PublicReminderPolicy.Decision.IGNORE -> return true
            PublicReminderPolicy.Decision.NOTIFY -> if (!show()) return false
            PublicReminderPolicy.Decision.SAVE -> Unit
        }
        return prefs(context).edit().putLong("catalog_revision", revision).commit()
    }

    @Synchronized
    fun applyRelease(context: Context, origin: String, generation: Long, build: Long,
        installed: Long, show: () -> Boolean): Boolean {
        if (!current(context, origin, generation) || !prefs(context).getBoolean("check_updates", true)) return true
        val old = longValue(context, "release_build")
        when (PublicReminderPolicy.release(old, build, installed)) {
            PublicReminderPolicy.Decision.IGNORE -> return true
            PublicReminderPolicy.Decision.NOTIFY -> if (!show()) return false
            PublicReminderPolicy.Decision.SAVE -> Unit
        }
        return prefs(context).edit().putLong("release_build", build).commit()
    }
}
