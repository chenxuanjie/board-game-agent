package com.example.boardgameagent

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Context
import android.content.Intent
import android.os.Build
import dev.appfoundation.app_notifications.AndroidNotifications
import java.util.UUID

/** Main looper only. No bearer is written to storage, intents or notifications. */
object InteractionReminder {
    const val ID = 5123
    private const val CHANNEL = "board_comment_interactions_v1"
    private const val TAP = "boardInteractionTap"
    private var credentials: Map<String, String>? = null
    private var scope: String? = null
    private var lastId: String? = null
    private var pendingTap: String? = null
    private var destination: Map<String, String>? = null
    private var selected: Map<String, String>? = null
    var foreground = false

    fun settings(): Map<String,String>? = credentials

    fun capture(intent: Intent?) {
        val nonce = intent?.getStringExtra(TAP) ?: return
        if (nonce == pendingTap) {
            selected = destination
            pendingTap = null
        }
    }

    fun take(): Map<String,String>? = selected.also { selected = null }

    var stopPrivateStream: (() -> Unit)? = null

    fun reset(context: Context) {
        if (credentials != null) runCatching { stopPrivateStream?.invoke() }
        credentials = null
        scope = null
        lastId = null
        pendingTap = null
        destination = null
        selected = null
        context.getSystemService(NotificationManager::class.java).cancel(ID)
    }

    fun bind(context: Context, origin: String, account: String, user: String, grant: String) {
        val snapshot = PublicReminder.snapshot(context)
        if (snapshot == null || snapshot.first != origin || account.isBlank()) {
            reset(context)
            return
        }
        if (scope != account) reset(context)
        scope = account
        if (credentials != null || grant.isBlank() || user.isBlank()) return
        credentials = mapOf("grant" to grant, "user" to user, "scope" to account)
        try {
            PublicReminder.start(context, reconnect = true)
        } catch (error: Exception) {
            reset(context)
            throw error
        }
    }

    fun update(context: Context, account: String, count: Int, items: List<Map<String,String>>) {
        if (scope != account || credentials == null) return
        val manager = context.getSystemService(NotificationManager::class.java)
        require(count >= 0 && items.size == minOf(count, 5))
        val visible = manager.activeNotifications.any { it.id == ID }
        val latest = items.firstOrNull()?.getValue("id")
        val created = items.firstOrNull()?.getValue("created").orEmpty()
        val newArrival = latest != lastId && (lastId == null || created > lastCreated ||
            items.any { it["id"] == lastId })
        lastId = latest
        lastCreated = created
        val action = InteractionPolicy.decide(count, visible, foreground, newArrival)
        when (action) {
            InteractionPolicy.Action.CANCEL -> {
                manager.cancel(ID)
                pendingTap = null
                destination = null
                return
            }
            InteractionPolicy.Action.IGNORE -> return
            else -> Unit
        }
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(
            NotificationChannel(CHANNEL, "回复与 @ 提醒", NotificationManager.IMPORTANCE_DEFAULT))
        if (!AndroidNotifications.isAllowed(context, CHANNEL)) return
        val nonce = UUID.randomUUID().toString()
        destination = if (count == 1) mapOf("scope" to account, "id" to items.first().getValue("id"),
            "game" to items.first().getValue("game"), "comment" to items.first().getValue("comment"))
            else mapOf("scope" to account)
        pendingTap = nonce
        val launch = Intent(context, MainActivity::class.java)
            .addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
            .putExtra(TAP, nonce)
        val tap = PendingIntent.getActivity(context, ID, launch,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val title = if (count == 1) items.first().getValue("title") else "桌游助手 · ${count} 条回复与 @"
        val style = Notification.InboxStyle()
        for (item in items) style.addLine(listOf(item.getValue("title"), item.getValue("excerpt"))
            .filter { it.isNotEmpty() }.joinToString(" · "))
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(context, CHANNEL)
            else Notification.Builder(context)
        manager.notify(ID, builder.setSmallIcon(R.drawable.ic_stat_download)
            .setContentTitle(title).setContentText(items.first().getValue("excerpt"))
            .setStyle(style).setNumber(count).setContentIntent(tap).setAutoCancel(true)
            .setVisibility(Notification.VISIBILITY_PRIVATE)
            .setOnlyAlertOnce(action == InteractionPolicy.Action.UPDATE).build())
    }
    private var lastCreated = ""
}
