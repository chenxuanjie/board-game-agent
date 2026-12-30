package com.example.boardgameagent

import com.myproject.app_update.WifiJobs

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.IBinder
import dev.appfoundation.app_notifications.AndroidNotifications
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel

/** A visible service. Android may stop it under background limits. */
class PublicRealtimeService : Service() {
    private var engine: FlutterEngine? = null
    private var destroyed = false

    override fun onCreate() {
        super.onCreate()
        current = this
        val manager = getSystemService(NotificationManager::class.java)
        if (Build.VERSION.SDK_INT >= 26) manager.createNotificationChannel(
            NotificationChannel(SERVICE_CHANNEL, "NAS 实时连接", NotificationManager.IMPORTANCE_LOW))
        render()
    }

    @Suppress("DEPRECATION")
    private fun render() {
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val pending = launch?.let { PendingIntent.getActivity(this, 0, it,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE) }
        val builder = if (Build.VERSION.SDK_INT >= 26) Notification.Builder(this, SERVICE_CHANNEL)
            else Notification.Builder(this)
        startForeground(SERVICE_ID, builder.setSmallIcon(R.drawable.ic_stat_download)
            .setContentTitle("桌游助手正在接收 NAS 更新")
            .setOnlyAlertOnce(true).setContentText("正在监听桌游资料更新")
            .setContentIntent(pending).setOngoing(true).build())
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (PublicReminder.snapshot(this) == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (intent?.action == ACTION_RECONNECT) {
            engine?.destroy()
            engine = null
        }
        if (engine == null) startEngine()
        return START_STICKY
    }

    private fun startEngine() {
        try {
            val flutterEngine = FlutterEngine(applicationContext)
            engine = flutterEngine
            val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            InteractionReminder.stopPrivateStream = {
                if (!destroyed && engine === flutterEngine) channel.invokeMethod("clearInteractions", null)
            }
            channel.setMethodCallHandler { call, result ->
                    try {
                        if (destroyed || engine !== flutterEngine) {
                            result.error("stale", "Reminder session ended", null)
                            return@setMethodCallHandler
                        }
                        when (call.method) {
                            "settings" -> {
                                val snapshot = PublicReminder.snapshot(this)
                                if (snapshot == null) result.error("disabled", "Reminders disabled", null)
                                else result.success(mapOf("origin" to snapshot.first, "generation" to snapshot.second, "catalogRevision" to PublicReminder.catalogRevision(this),
                                    "interactions" to InteractionReminder.settings()))
                            }
                            "revoked" -> {
                                if (InteractionReminder.settings()?.get("scope") == call.argument<String>("scope")) {
                                    InteractionReminder.reset(this)
                                }
                                result.success(null)
                            }
                            "interactions" -> {
                                val origin = call.argument<String>("origin") ?: ""
                                val generation = call.argument<Number>("generation")?.toLong() ?: -1
                                if (PublicReminder.current(this, origin, generation)) {
                                    InteractionReminder.update(this, call.argument<String>("scope") ?: "",
                                        call.argument<Number>("count")?.toInt() ?: 0,
                                        call.argument<List<Map<String,String>>>("items") ?: emptyList())
                                }
                                result.success(null)
                            }
                            "publications" -> {
                                val origin = call.argument<String>("origin") ?: ""
                                val generation = call.argument<Number>("generation")?.toLong() ?: -1
                                val items = call.argument<List<Map<String, Any?>>>("items") ?: emptyList()
                                if (items.size > 256) throw IllegalArgumentException("Too many publications")
                                for (item in items) accept(origin, generation, item)
                                result.success(null)
                            }
                            "started" -> result.success(null)
                            "waiting" -> result.success(null)
                            "failed" -> { result.success(null); stopSelf() }
                            else -> result.notImplemented()
                        }
                    } catch (_: Exception) { result.error("reminder_failed", "Unable to process publication", null) }
                }
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            flutterEngine.dartExecutor.executeDartEntrypoint(
                DartExecutor.DartEntrypoint(loader.findAppBundlePath(), "publicReminderMain"))
        } catch (_: Exception) { stopSelf() }
    }

    private fun accept(origin: String, generation: Long, item: Map<String, Any?>) {
        if (destroyed || !PublicReminder.current(this, origin, generation)) return
        val revision = (item["revision"] as? Number)?.toLong() ?: return
        if (revision < 0) return
        when (item["topic"]) {
            "catalog" -> PublicReminder.applyCatalog(this, origin, generation, revision) {
                showCatalog(origin, revision, item)
            }
            "release" -> {
                val supported = mutableSetOf<String>()
                if (Build.SUPPORTED_ABIS.contains("arm64-v8a")) supported.add("arm64")
                if (Build.SUPPORTED_ABIS.contains("armeabi-v7a")) supported.add("arm")
                if (Build.SUPPORTED_ABIS.contains("x86_64")) supported.add("x64")
                if (Build.SUPPORTED_ABIS.contains("x86")) supported.add("x86")
                if (!PublicReminderPolicy.matchesAndroidRelease(item["channel"], item["platform"], item["architecture"], supported)) return
                @Suppress("DEPRECATION")
                val info = packageManager.getPackageInfo(packageName, 0)
                @Suppress("DEPRECATION")
                val installed = if (Build.VERSION.SDK_INT >= 28) info.longVersionCode else info.versionCode.toLong()
                PublicReminder.applyRelease(this, origin, generation, revision, installed) {
                    val queued = WifiJobs.request(this, origin, revision)
                    (queued && WifiJobs.wifi(this) != null) || notifyUser(PublicReminder.RELEASE_ID, origin, revision, "发现应用新版本 · NAS 实时连接", "打开桌游助手检查更新")
                }
            }
        }
    }

    @Suppress("DEPRECATION")
    private fun showCatalog(origin: String, revision: Long, item: Map<String, Any?>): Boolean {
        val manager = getSystemService(NotificationManager::class.java)
        val channel = PublicReminder.channel
        AndroidNotifications.registerChannel(this, channel)
        if (!AndroidNotifications.isAllowed(this, channel.id)) return false
        val title = item["title"] as? String ?: "桌游资料有更新"
        val count = (item["total"] as? Number)?.toInt() ?: 0
        val children = (item["children"] as? List<*>)?.filterIsInstance<Map<*, *>>().orEmpty()
        PublicReminder.childIds.forEach { manager.cancel(it) }
        if (!PublicReminderPolicy.groupCatalog(count, children.size)) {
            val singleEditionId = if (count == 1 && children.isNotEmpty()) children.first()["id"] as? String else null
            return notifyUser(PublicReminder.CATALOG_ID, origin, revision, title, if(count==1 && children.isNotEmpty()) "查看详情" else "查看系统动态", singleEditionId)
        }
        val group = "board.catalog"
        fun post(id: Int, child: Map<*, *>?) {
            val launch = checkNotNull(packageManager.getLaunchIntentForPackage(packageName))
            val payload = org.json.JSONObject().put("target","catalog").put("origin",origin)
                .put("revision",revision).put("editionId",child?.get("id"))
            launch.addFlags(Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP)
                .putExtra("$packageName.app_notifications.payload",payload.toString())
            val intent = PendingIntent.getActivity(this,id,launch,PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
            val builder = if(Build.VERSION.SDK_INT >= 26) Notification.Builder(this,channel.id) else Notification.Builder(this)
            if(Build.VERSION.SDK_INT >= 26) builder.setGroupAlertBehavior(Notification.GROUP_ALERT_SUMMARY)
            else if(child!=null) builder.setDefaults(0).setSound(null)
            else builder.setDefaults(Notification.DEFAULT_ALL)
            manager.notify(id,builder.setSmallIcon(R.drawable.ic_stat_download).setGroup(group)
                .setGroupSummary(child==null).setContentIntent(intent).setAutoCancel(true)
                .setContentTitle(child?.get("title") as? String ?: title)
                .setContentText(child?.get("status") as? String ?: "查看全部").build())
        }
        return try {
            children.take(5).forEachIndexed { i, child -> post(PublicReminder.childIds.first+i,child) }
            post(PublicReminder.CATALOG_ID,null)
            true
        } catch (_: Exception) {
            PublicReminder.childIds.forEach { manager.cancel(it) }
            notifyUser(PublicReminder.CATALOG_ID,origin,revision,title,"查看系统动态")
        }
    }

    private fun notifyUser(id: Int, origin: String, revision: Long, title: String, text: String, editionId: String? = null): Boolean {
        val payload = org.json.JSONObject().put("target", if (id == PublicReminder.CATALOG_ID) "catalog" else "update")
            .put("origin", origin).put("revision", revision)
        if (!editionId.isNullOrEmpty()) payload.put("editionId", editionId)
        return AndroidNotifications.show(this, PublicReminder.channel, id, R.drawable.ic_stat_download, title, text, payload.toString())
    }

    override fun onDestroy() {
        destroyed = true
        if (current === this) current = null
        InteractionReminder.stopPrivateStream = null
        engine?.destroy()
        engine = null
        super.onDestroy()
    }

    override fun onTimeout(startId: Int, fgsType: Int) { stopSelf() }
    override fun onBind(intent: Intent?): IBinder? = null

    companion object {
        var current: PublicRealtimeService? = null
            private set
        const val ACTION_RECONNECT = "com.example.boardgameagent.RECONNECT_PUBLIC_REMINDERS"
        private const val CHANNEL = "board_game_agent/realtime_reminders_service"
        private const val SERVICE_CHANNEL = "board_public_connection_v1"
        private const val SERVICE_ID = 5120
    }
}
