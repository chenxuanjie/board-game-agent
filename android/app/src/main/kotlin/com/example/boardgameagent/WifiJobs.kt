package com.example.boardgameagent

import android.app.job.JobInfo
import android.app.job.JobScheduler
import android.content.ComponentName
import android.content.Context
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.URI

/** Both engines run in the application process. All lease changes run on its main looper. */
object WifiJobs {
    const val DOWNLOAD = 5710
    const val CHECK = 5711
    private var manual: String? = null
    var running: WifiUpdateJob? = null
    var progress = -1
    var build = 0L
    var version = ""
    private var ui: MethodChannel? = null
    private fun prefs(c: Context) = c.getSharedPreferences("wifi_updates_v1", Context.MODE_PRIVATE)
    fun origin(c: Context) = prefs(c).getString("origin", "") ?: ""
    fun requested(c: Context) = prefs(c).getLong("requested", 0)
    fun allowed(c: Context) = prefs(c).getBoolean("enabled", false) && origin(c).isNotBlank() &&
        !c.packageManager.hasSystemFeature("android.software.leanback")
    fun available() = manual == null && running == null
    private fun scheduler(c: Context) = c.getSystemService(JobScheduler::class.java)

    fun wifi(c: Context): Network? {
        val cm = c.getSystemService(ConnectivityManager::class.java)
        val network = cm.activeNetwork ?: return null
        val caps = cm.getNetworkCapabilities(network) ?: return null
        return network.takeIf { eligible(caps) }
    }

    fun eligible(caps: NetworkCapabilities) = PublicReminderPolicy.canPrefetch(
        wifi = caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI),
        internet = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET),
        validated = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_VALIDATED),
        unmetered = caps.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED)
    )

    private fun job(c: Context, id: Int) = JobInfo.Builder(id, ComponentName(c, WifiUpdateJob::class.java))
        .setRequiredNetworkType(JobInfo.NETWORK_TYPE_UNMETERED).setPersisted(true)

    fun periodic(c: Context) {
        runCatching {
            val scheduler = scheduler(c)
            if (!allowed(c) || PublicReminder.snapshot(c)?.third != true) scheduler.cancel(CHECK)
            else if (scheduler.getPendingJob(CHECK) == null) {
                scheduler.schedule(job(c, CHECK).setPeriodic(6 * 3600_000L).build())
            }
        }
    }

    @Suppress("DEPRECATION")
    fun installed(c: Context): Long {
        val pkg = c.packageManager.getPackageInfo(c.packageName, 0)
        return if (Build.VERSION.SDK_INT >= 28) pkg.longVersionCode else pkg.versionCode.toLong()
    }

    fun request(c: Context, source: String, number: Long): Boolean {
        if (!allowed(c) || origin(c) != source || number <= installed(c) || number < requested(c)) return false
        if (state(c)["build"] == number) return true
        prefs(c).edit().putLong("requested", number).apply()
        return runCatching {
            running?.coversDownload() == true || scheduler(c).getPendingJob(DOWNLOAD) != null ||
                scheduler(c).schedule(job(c, DOWNLOAD)
                    .setBackoffCriteria(60_000L, JobInfo.BACKOFF_POLICY_EXPONENTIAL)
                    .build()) == JobScheduler.RESULT_SUCCESS
        }.getOrDefault(false)
    }

    fun details(c: Context, source: String): Map<String, Any> {
        val arch = Build.SUPPORTED_ABIS.firstNotNullOfOrNull {
            when (it) {
                "arm64-v8a" -> "arm64"
                "armeabi-v7a", "armeabi" -> "arm"
                "x86_64" -> "x64"
                "x86" -> "x86"
                else -> null
            }
        } ?: error("Unsupported ABI")
        @Suppress("DEPRECATION")
        val pkg = c.packageManager.getPackageInfo(c.packageName, 0)
        return mapOf("origin" to source, "arch" to arch, "installed" to installed(c),
            "version" to (pkg.versionName ?: ""), "requested" to requested(c))
    }

    fun ready(c: Context, path: String, size: Long, sha: String): Boolean {
        val previous = prefs(c)
        val changed = previous.getLong("build", 0) != build || previous.getString("sha", null) != sha
        val file = File(path)
        require(file.parentFile == File(c.filesDir, "board_game_agent_public_updates") &&
            file.isFile && file.length() == size && file.name.endsWith(".apk", true))
        prefs(c).edit().putLong("build", build).putString("version", version)
            .putString("path", path).putLong("size", size).putString("sha", sha)
            .putLong("modified", file.lastModified()).remove("requested").apply()
        progress = -1
        ui?.invokeMethod("ready", null)
        return changed
    }

    fun cached(c: Context, number: Long): Boolean {
        val current = state(c)
        return current["ready"] == true && current["build"] == number
    }

    private fun state(c: Context): Map<String, Any> {
        if (progress >= 0 && running?.isCurrent() == true) return mapOf("build" to build, "version" to version, "percent" to progress)
        val p = prefs(c)
        val file = File(p.getString("path", "") ?: "")
        val saved = p.getLong("build", 0)
        if (saved > 0 && saved <= installed(c) && manual == null && running == null) {
            c.getSystemService(android.app.NotificationManager::class.java).cancel(DownloadProgressService.APK)
            p.edit().remove("build").apply()
        }
        if (saved == 0L || saved <= installed(c) || saved < requested(c) || !file.isFile || file.length() != p.getLong("size", -1) ||
            file.lastModified() != p.getLong("modified", -1)) return emptyMap()
        return mapOf("build" to saved, "version" to (p.getString("version", "") ?: ""), "ready" to true)
    }

    fun attach(c: Context, engine: FlutterEngine) {
        val channel = MethodChannel(engine.dartExecutor.binaryMessenger, "board_game_agent/wifi_updates")
        ui = channel
        var owner: String? = null
        engine.addEngineLifecycleListener(object : FlutterEngine.EngineLifecycleListener {
            override fun onPreEngineRestart() { if (manual == owner) manual = null }
            override fun onEngineWillDestroy() {
                if (ui == channel) ui = null
                if (manual == owner) manual = null
            }
        })
        channel.setMethodCallHandler { call, result ->
            try {
                val source = if (call.arguments is Map<*, *>) call.argument<String>("origin") else null
                when (call.method) {
                    "configure" -> {
                        val enabled = call.argument<Boolean>("enabled") == true
                        val uri = URI(source!!)
                        val valid = uri.scheme == "https" && uri.host != null && uri.userInfo == null &&
                            uri.path.isNullOrEmpty() && uri.query == null && uri.fragment == null
                        val changed = source != origin(c)
                        if (changed || !enabled || !valid) {
                            running?.cancelTransfer()
                            scheduler(c).cancel(DOWNLOAD)
                            if (changed) prefs(c).edit().clear().apply()
                        }
                        prefs(c).edit().putBoolean("enabled", enabled && valid).putString("origin", source).apply()
                        periodic(c)
                        if (requested(c) <= installed(c)) prefs(c).edit().remove("requested").apply()
                        else if (allowed(c)) request(c, source, requested(c))
                    }
                    "request" -> request(c, source!!, call.argument<Number>("build")!!.toLong())
                    "details" -> {
                        check(source == origin(c) && owner != null && manual == owner)
                        result.success(details(c, source!!))
                        return@setMethodCallHandler
                    }
                    "saved" -> {
                        check(source == origin(c) && owner != null && manual == owner)
                        build = call.argument<Number>("build")!!.toLong()
                        version = call.argument<String>("version")!!
                        check(build > installed(c) && build >= requested(c))
                        ready(c, call.argument<String>("path")!!, call.argument<Number>("size")!!.toLong(), call.argument<String>("sha")!!)
                    }
                    "cancel" -> if (source == origin(c) && manual == null && build == call.argument<Number>("build")?.toLong()) {
                        prefs(c).edit().remove("requested").apply()
                        running?.cancelByUser()
                        scheduler(c).cancel(DOWNLOAD)
                    }
                    "state" -> {
                        result.success(if (source == origin(c)) state(c) else emptyMap<String,Any>())
                        return@setMethodCallHandler
                    }
                    "manual" -> {
                        val id = call.arguments as String
                        if (manual != null) { result.success(false); return@setMethodCallHandler }
                        manual = id
                        owner = id
                        running?.cancelTransfer()
                        val handler = Handler(Looper.getMainLooper())
                        fun waitForRelease(left: Int) {
                            if (manual != id) result.success(false)
                            else if (running == null) result.success(true)
                            else if (left <= 0) { manual = null; result.success(false) }
                            else handler.postDelayed({ waitForRelease(left-1) }, 100)
                        }
                        waitForRelease(60)
                        return@setMethodCallHandler
                    }
                    "release" -> if (manual == call.argument<String>("id")) manual = null
                    else -> { result.notImplemented(); return@setMethodCallHandler }
                }
                result.success(emptyMap<String,Any>())
            } catch (_: Exception) { result.error("update_unavailable","Update unavailable",null) }
        }
    }
}
