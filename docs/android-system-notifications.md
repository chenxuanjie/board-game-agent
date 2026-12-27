# Android NAS 实时更新提醒

Android 手机自动接收公开更新提醒。应用使用单独的 Flutter 后台引擎和独立的公开 PowerSync 数据库订阅已有发布水位，不读取账号或密码，也不扫描资料文件。未登录可以使用；手机必须能够连接所配置的 NAS 应用服务及其 PowerSync 入口。

- 系统允许通知时自动启动，不提供应用内开关。Android 13 及以上首次需要时申请通知权限，拒绝后不反复询问。在系统设置中重新授权后，回到应用即可恢复。连接期间保留前台服务通知，点击可返回应用。
- 网络及服务正常且后台服务存活时，发布变化经 PowerSync 传送；断线后由 PowerSync 重连及恢复公开水位。并不保证即时或必达，设备离线、强行停止、系统回收、厂商省电及连接故障均可能中断；重新打开应用可再次尝试启动。首次资料水位建立基线，不把现有资料当作新发布。
- 面向 Android 15 或更高版本的应用，其 `dataSync` 前台服务在后台受系统六小时限制，且下载服务共享同一类型的预算；到期后服务会停止。不得借用不符合用途的服务类型来规避系统限制。
- 发布新资料或适用于本机的 Android 程序版本时显示独立通知，标题标记“NAS 实时连接”；同一来源同一版本不重复提示。关闭“检查程序更新”后仅停止程序版本提醒。Wi-Fi 预下载受独立设置控制，安装需用户确认。下载进度使用独立的下载通知，常驻通知只显示监听状态。点击下载通知会在当前页面打开更新弹窗。
- 测试时预期并行的 Google FCM 通道尚未接入；当前不能比较两条通道的到达情况。回复与 @ 提醒按账号单独选择。
- 使用现有公开 PowerSync 订阅及后台接口；本次 NAS 通道无需修改 FastAPI、数据库、Compose 或 PowerSync 规则。需要重新构建 Android APK；后台存活、断线恢复和系统通知尚须在实际手机和 NAS 上验证。

具体限制以 Android 官方的 [前台服务时长限制](https://developer.android.com/develop/background-work/services/fgs/timeout) 与 [通知权限](https://developer.android.com/develop/ui/compose/notifications/notification-permission) 为准。
