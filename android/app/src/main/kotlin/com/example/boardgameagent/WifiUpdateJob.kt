package com.example.boardgameagent

import android.app.job.JobParameters
import android.app.job.JobService
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Handler
import android.os.Looper
import dev.appfoundation.app_notifications.AndroidNotifications
import io.flutter.FlutterInjector
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.MethodChannel
import org.json.JSONObject
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors

/** No installer or account credentials are registered on this channel. */
class WifiUpdateJob : JobService() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private lateinit var network: Network
    private lateinit var origin: String
    private var engine: FlutterEngine? = null
    private var params: JobParameters? = null
    @Volatile private var cancelled = false
    @Volatile private var connection: HttpURLConnection? = null
    private var requestId = 0
    private var stopped = false
    private val deadline = Runnable { finish(true) }
    private val listener = object : ConnectivityManager.NetworkCallback() {
        override fun onLost(n: Network) { if (n == network) main.post { cancelTransfer() } }
        override fun onCapabilitiesChanged(n: Network, caps: NetworkCapabilities) {
            if (n != network || !WifiJobs.eligible(caps)) main.post { cancelTransfer() }
        }
    }

    override fun onStartJob(p: JobParameters): Boolean {
        if (!WifiJobs.allowed(this) || (p.jobId == WifiJobs.CHECK && PublicReminder.snapshot(this)?.third != true)) return false
        val wifi = WifiJobs.wifi(this)
        if (!WifiJobs.available() || wifi == null) {
            main.post { jobFinished(p, p.jobId == WifiJobs.DOWNLOAD) }
            return true
        }
        network = wifi
        origin = WifiJobs.origin(this)
        params = p
        cancelled = false
        stopped = false
        WifiJobs.running = this
        main.postDelayed(deadline, 570_000)
        try {
            getSystemService(ConnectivityManager::class.java).registerDefaultNetworkCallback(listener)
            val loader = FlutterInjector.instance().flutterLoader()
            loader.startInitialization(applicationContext)
            loader.ensureInitializationComplete(applicationContext, null)
            val worker = FlutterEngine(applicationContext)
            engine = worker
            MethodChannel(worker.dartExecutor.binaryMessenger, "board_game_agent/wifi_worker")
                .setMethodCallHandler { call, result ->
                    try {
                        if (call.method == "done") {
                            val retry = call.argument<Boolean>("retry") == true
                            val path = call.argument<String>("path")
                            if (!cancelled && path != null && active() && WifiJobs.build >= WifiJobs.requested(this)) {
                                val changed = WifiJobs.ready(this,path,call.argument<Number>("size")!!.toLong(),call.argument<String>("sha")!!)
                                if (changed && PublicReminder.snapshot(this)?.third == true && !InteractionReminder.foreground) {
                                    AndroidNotifications.show(this,PublicReminder.channel,PublicReminder.RELEASE_ID,
                                        R.drawable.ic_stat_download,"新版本 ${WifiJobs.version} 已下载","点击查看并安装",
                                        JSONObject().put("target","update").put("origin",origin)
                                            .put("revision",WifiJobs.build).toString())
                                }
                            }
                            result.success(null)
                            main.post { finish(retry || cancelled || (path != null && WifiJobs.requested(this)>WifiJobs.build)) }
                            return@setMethodCallHandler
                        }
                        check(active())
                        when (call.method) {
                            "config" -> {
                                @Suppress("DEPRECATION")
                                val pkg = packageManager.getPackageInfo(packageName,0)
                                @Suppress("DEPRECATION")
                                val installed = if (Build.VERSION.SDK_INT>=28) pkg.longVersionCode else pkg.versionCode.toLong()
                                val arch = Build.SUPPORTED_ABIS.firstNotNullOfOrNull {
                                    when(it) {
                                        "arm64-v8a" -> "arm64"
                                        "armeabi-v7a","armeabi" -> "arm"
                                        "x86","x86_64" -> it
                                        else -> null
                                    }
                                } ?: error("Unsupported ABI")
                                result.success(mapOf("origin" to origin,"arch" to arch,"installed" to installed,
                                    "version" to pkg.versionName,"requested" to WifiJobs.requested(this)))
                            }
                            "begin" -> {
                                val size = call.argument<Number>("size")!!.toLong()
                                WifiJobs.build = call.argument<Number>("build")!!.toLong()
                                WifiJobs.version = call.argument<String>("version")!!
                                val enough = size > 0 && size <= filesDir.usableSpace - 32L * 1024 * 1024
                                if (enough) WifiJobs.progress = 0
                                result.success(enough)
                            }
                            "progress" -> {
                                val percent = (call.arguments as Number).toInt().coerceIn(0,100)
                                WifiJobs.progress = percent
                                if (!InteractionReminder.foreground && percent%5==0) PublicRealtimeService.current?.render(percent)
                                result.success(null)
                            }
                            "open","read","close" -> io.execute {
                                try {
                                    check(!cancelled)
                                    val value: Any? = when(call.method) {
                                        "open" -> open(call.argument<String>("url")!!,call.argument<Map<String,String>>("headers")!!)
                                        "read" -> {
                                            check(call.arguments == requestId)
                                            val bytes = ByteArray(128*1024)
                                            val count = connection!!.inputStream.read(bytes)
                                            if (count<0) null else bytes.copyOf(count)
                                        }
                                        else -> { if (call.arguments == requestId) disconnect(); null }
                                    }
                                    main.post { if (params === p) result.success(value) }
                                } catch (_: Exception) {
                                    main.post { if (params === p) result.error("transport","Transfer interrupted",null) }
                                }
                            }
                            else -> result.notImplemented()
                        }
                    } catch (_: Exception) {
                        result.error("stopped","Transfer unavailable",null)
                        if (call.method=="done") main.post { finish(true) }
                    }
                }
            worker.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint(loader.findAppBundlePath(),"wifiPrefetchMain"))
        } catch (_: Exception) { main.post { finish(true) } }
        return true
    }

    fun coversDownload() = isCurrent() && params?.jobId == WifiJobs.DOWNLOAD

    fun isCurrent() = !cancelled && params != null && WifiJobs.origin(this) == origin

    private fun active() = !cancelled && WifiJobs.allowed(this) && WifiJobs.origin(this)==origin &&
        WifiJobs.wifi(this)==network && params != null

    private fun open(url: String, headers: Map<String,String>): Map<String,Any> {
        require(url.startsWith("$origin/v1/apps/board_game_agent/releases/"))
        disconnect()
        val http = network.openConnection(URL(url)) as HttpURLConnection
        connection = http
        http.connectTimeout = 15000
        http.readTimeout = 20000
        http.instanceFollowRedirects = false
        http.useCaches = false
        http.setRequestProperty("Accept-Encoding","identity")
        for ((key,value) in headers) {
            if (key.lowercase() in setOf("range","accept","x-app-id")) http.setRequestProperty(key,value)
        }
        check(!cancelled)
        val status = http.responseCode
        val fields = mutableMapOf<String,String>()
        for (key in listOf("content-length","content-range","content-type","etag")) {
            http.getHeaderField(key)?.let { fields[key]=it }
        }
        return mapOf("id" to ++requestId,"status" to status,"headers" to fields)
    }

    private fun disconnect() { connection?.disconnect(); connection = null }
    fun cancelTransfer() {
        if (params == null || cancelled) return
        cancelled = true
        val current = connection
        if (current!=null) Thread { runCatching { current.disconnect() } }.start()
        main.removeCallbacks(deadline)
        main.postDelayed(deadline,5000)
    }

    private fun finish(retry: Boolean) {
        val p = params ?: return
        params = null
        cancelled = true
        main.removeCallbacks(deadline)
        runCatching { getSystemService(ConnectivityManager::class.java).unregisterNetworkCallback(listener) }
        engine?.destroy()
        engine = null
        io.execute { disconnect() }
        WifiJobs.running = null
        WifiJobs.progress = -1
        PublicRealtimeService.current?.render(null)
        if (!stopped) jobFinished(p,retry && WifiJobs.allowed(this) && p.jobId==WifiJobs.DOWNLOAD)
    }
    override fun onStopJob(p: JobParameters): Boolean {
        if (params?.jobId==p.jobId) { stopped=true; cancelTransfer() }
        return p.jobId==WifiJobs.DOWNLOAD && WifiJobs.allowed(this)
    }
    override fun onDestroy() {
        stopped=true
        finish(false)
        io.shutdown()
        super.onDestroy()
    }
}
