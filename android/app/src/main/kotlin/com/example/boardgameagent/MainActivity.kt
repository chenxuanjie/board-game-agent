package com.example.boardgameagent

import com.myproject.app_update.WifiJobs
import com.myproject.app_update.ApkProgressService
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import androidx.core.view.WindowCompat
import androidx.core.view.WindowInsetsCompat
import androidx.core.view.WindowInsetsControllerCompat
import android.Manifest
import android.app.NotificationManager
import android.app.UiModeManager
import android.content.Intent
import android.content.pm.PackageManager
import android.content.res.Configuration
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.ResultReceiver
import dev.appfoundation.app_notifications.AndroidNotifications

class MainActivity : FlutterActivity() {
    private var pendingPermission: Pair<Map<String, Any?>, MethodChannel.Result>? = null
    private val permissionRequest = 4100
    private val reminderPermissionRequest = 4103
    private var requestingReminderPermission = false

    override fun onNewIntent(intent: Intent) {
        InteractionReminder.capture(intent)
        super.onNewIntent(intent)
    }

    override fun onPause() {
        InteractionReminder.foreground = false
        super.onPause()
    }

    override fun onResume() {
        InteractionReminder.foreground = true
        InteractionReminder.capture(intent)
        super.onResume()
    }

    private fun isTelevision(): Boolean =
        getSystemService(UiModeManager::class.java)?.currentModeType ==
            Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            intent?.hasCategory(Intent.CATEGORY_LEANBACK_LAUNCHER) == true

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && isTelevision()) {
            WindowCompat.getInsetsController(window, window.decorView).apply {
                systemBarsBehavior = WindowInsetsControllerCompat.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
                hide(WindowInsetsCompat.Type.systemBars())
            }
        }
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        WifiJobs.attach(applicationContext, flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "board_game_agent/device").setMethodCallHandler { call, result ->
            when (call.method) {
                "isTelevision" -> result.success(isTelevision())
                else -> result.notImplemented()
            }
        }
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger,
            "board_game_agent/public_reminders").setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "interactionTap" -> result.success(InteractionReminder.take())
                    "interactionAccount" -> {
                        InteractionReminder.bind(this, call.argument<String>("origin") ?: "",
                            call.argument<String>("scope") ?: "", call.argument<String>("user") ?: "",
                            call.argument<String>("grant") ?: "")
                        result.success(InteractionReminder.settings() != null)
                    }
                    "configure" -> {
                        if (!isTelevision()) {
                            PublicReminder.configure(this, call.argument<String>("origin") ?: "",
                                call.argument<Boolean>("checkUpdates") ?: true)
                            requestReminderPermissionOnce()
                        }
                        result.success(null)
                    }
                    "state" -> result.success(PublicReminder.state(this))
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                result.error("reminder_unavailable", "Unable to configure reminders", null)
            }
        }
        ApkProgressService.attach(flutterEngine, ::requestDownload, ::cancelPermission)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "board_game_agent/download_progress")
            .setMethodCallHandler { call, result ->
                val args = (call.arguments as? Map<*, *>)?.entries?.associate {
                    it.key.toString() to it.value
                } ?: emptyMap()
                if (args["id"] != "library") {
                    result.error("invalid_task", "Unknown download task", null)
                    return@setMethodCallHandler
                }
                when (call.method) {
                    "start" -> requestDownload(args, result)
                    "progress" -> {
                        DownloadProgressService.active?.update(args)
                        result.success(null)
                    }
                    "finish" -> {
                        cancelPermission("library")
                        DownloadProgressService.active?.finish(args)
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun cancelPermission(id: String) {
        pendingPermission?.takeIf { it.first["id"] == id }?.let {
            pendingPermission = null
            it.second.error("cancelled", "Download start cancelled", null)
        }
    }

    private fun requestDownload(args: Map<String, Any?>, result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < 33 ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) == PackageManager.PERMISSION_GRANTED) {
            return startDownload(args, result)
        }
        if (pendingPermission != null || requestingReminderPermission) {
            result.error("permission_pending", "Notification permission pending", null)
            return
        }
        pendingPermission = args to result
        try {
            requestPermissions(arrayOf(Manifest.permission.POST_NOTIFICATIONS), permissionRequest)
        } catch (_: Exception) {
            pendingPermission = null
            result.error("permission_failed", "Unable to request notification permission", null)
        }
    }

    private fun requestReminderPermissionOnce() {
        val prefs = getSharedPreferences("notification_permissions", MODE_PRIVATE)
        val ask = PublicReminderPolicy.shouldAskPermission(
            foreground = InteractionReminder.foreground,
            granted = AndroidNotifications.hasPermission(this),
            asked = prefs.getBoolean("requested", false),
            pending = requestingReminderPermission || pendingPermission != null
        )
        if (!ask) return
        requestingReminderPermission = true
        try {
            AndroidNotifications.requestPermission(this, reminderPermissionRequest)
            prefs.edit().putBoolean("requested", true).apply()
        } catch (error: Exception) {
            requestingReminderPermission = false
            throw error
        }
    }

    private fun startDownload(args: Map<String, Any?>, result: MethodChannel.Result) {
        if (args["id"] == "apk") return ApkProgressService.start(this, args, result)
        val manager = getSystemService(NotificationManager::class.java)
        DownloadProgressService.createChannel(this)
        if (!manager.areNotificationsEnabled() || (Build.VERSION.SDK_INT >= 26 &&
                manager.getNotificationChannel(DownloadProgressService.CHANNEL)?.importance == NotificationManager.IMPORTANCE_NONE)) {
            result.error("notifications_disabled", "Enable download notifications in settings", null)
            return
        }
        val receiver = object : ResultReceiver(Handler(Looper.getMainLooper())) {
            override fun onReceiveResult(code: Int, data: Bundle?) {
                if (code == 0) result.success(null)
                else result.error("foreground_failed", "Unable to start foreground download", null)
            }
        }
        val intent = Intent(this, DownloadProgressService::class.java)
            .putExtra("id", args["id"] as String)
            .putExtra("title", args["title"] as? String ?: "下载更新")
            .putExtra("message", args["message"] as? String ?: "正在下载")
            .putExtra("total", (args["total"] as? Number)?.toLong() ?: 0L)
            .putExtra("receiver", receiver)
        try {
            if (Build.VERSION.SDK_INT >= 26) startForegroundService(intent) else startService(intent)
        } catch (_: Exception) {
            result.error("foreground_failed", "Unable to start foreground download", null)
        }
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<out String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == reminderPermissionRequest) {
            requestingReminderPermission = false
            // Flutter reconfigures on resume, including after a system settings change.
            return
        }
        if (requestCode != permissionRequest) return
        val pending = pendingPermission ?: return
        pendingPermission = null
        if (grantResults.firstOrNull() == PackageManager.PERMISSION_GRANTED) startDownload(pending.first, pending.second)
        else pending.second.error("permission_denied", "Notification permission denied", null)
    }

    override fun onDestroy() {
        pendingPermission?.second?.error("activity_closed", "Activity closed", null)
        pendingPermission = null
        super.onDestroy()
    }
}
