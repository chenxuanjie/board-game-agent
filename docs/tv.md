# Android TV 与 Web 电视模式

手机、平板和电视使用同一个 APK。电视通过 Leanback 入口、电视 UI 模式或 Leanback 系统特性识别。手机横屏仍使用原有应用界面。电视启动后由 Flutter 在 WebView 中打开 APK 内置的 tv-web 页面，桌游目录、封面地址、账号和规则书沿用应用服务。页面资源可离线加载，未缓存的内容仍需要网络。

Web 在浏览器全屏或根页面全屏且视口宽度至少 720、高度至少 360、宽大于高时打开同一套页面。退出全屏或切换到窄屏会卸载电视层。视频等子元素的全屏不触发切换。直接访问 /tv/ 会重定向到 /?tv=1，供单独展示使用，该入口不随全屏状态退出。

## 配对和投送

- 未登录时，进入 Web 电视模式或启动 Android TV 会先显示扫码登录页。用已登录的手机在「连接电视」中扫码或输入八位配对码，确认登录后进入牌台。已登录用户直接进入牌台。
- 按确认键或点击「暂不连接」只跳过本次扫码。退出 Web 全屏后重新进入会再次检查登录状态。扫码页的账号登录码与 Android TV 局域网配对码用途不同。

- Android TV 首页按方向上、确认，打开「连接手机」。手机在桌游助手中打开「连接电视」，扫描局域网二维码，也可选择发现的电视并输入六位配对码。两端需在同一局域网，允许 TCP 8765。自动发现使用 mDNS。配对码定时更新，离开配对页后失效。
- Android TV 和 Web 电视模式都支持同账号连接。电视端选择「扫码登录账号」，手机完成授权后选择在线设备。此流程依赖现有账号服务的 TV 接口。浏览器电视端使用账号通道，不监听局域网端口。
- 连接后使用手机遥控方向、确认、返回和首页。从桌游详情选择投送详情或规则书。投送传递桌游 ID 和目标页面，电视从自己的内容服务读取文档。
- Android TV 可在「连接手机」页解除全部局域网配对。仅在可信网络使用局域网连接。

## 构建与验证

使用 Flutter 项目环境和 Node.js 22.12+ 或 24、npm。保留 tv-web/package-lock.json。

- Android 沿用项目 APK 构建命令。Gradle 的 preBuild 自动在 build/app/tvFrontend 安装依赖、检查 TypeScript 并生成 assets/tv。调试和发布使用相同的生成步骤。
- 本机 Web 执行 pwsh -NoProfile -File scripts/build-web-preview.ps1。使用其他 Flutter 发布脚本时可传 -Builder 指定路径。GitHub 的 web-ghcr 工作流也会在 Flutter 构建之后执行 npm --prefix tv-web ci 和 npm --prefix tv-web run build。只执行 flutter build web 会缺少电视前端。
- Android 构建完成后可执行 node tv-web/android-smoke.mjs 检查本地资源和消息交互。Web 在 8083 端口启动完整预览服务后执行 node tv-web/fullscreen-smoke.mjs，可用 WEB_PREVIEW_URL 指定地址。测试使用本机 Chrome，需要先执行 npm --prefix tv-web ci。
- npm --prefix tv-web run dev 单独预览样式，从相邻的 apps/board_game_library 读取开发数据。发布构建不需要这个目录，也不包含 preview.json。
