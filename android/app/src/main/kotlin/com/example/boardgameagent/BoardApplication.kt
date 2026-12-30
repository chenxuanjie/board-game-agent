package com.example.boardgameagent

import android.app.Application
import com.myproject.app_update.AndroidUpdateConfig
import com.myproject.app_update.WifiJobs
import dev.appfoundation.app_notifications.AndroidNotifications
import org.json.JSONObject

class BoardApplication : Application() {
    override fun onCreate() {
        super.onCreate()
        WifiJobs.initialize(AndroidUpdateConfig(
            appId = "board_game_agent",
            channel = "stable",
            directory = "board_game_agent_public_updates",
            appName = "桌游助手",
            icon = R.drawable.ic_stat_download,
            notificationChannel = "board_apk_downloads_v1",
            notificationLabel = "应用下载",
            releaseId = PublicReminder.RELEASE_ID,
            payload = """{"target":"update"}""",
            shouldCheck = { PublicReminder.snapshot(it)?.third == true },
            onReady = { context, origin, version, build ->
                AndroidNotifications.show(context, PublicReminder.channel, PublicReminder.RELEASE_ID,
                    R.drawable.ic_stat_download, "新版本 $version 已下载", "点击查看并安装",
                    JSONObject().put("target","update").put("origin",origin)
                        .put("revision",build).toString())
            }
        ))
    }
}
