# 电视遥控协议 v1

适用于 Android TV 和 Windows 原生接收端。手机 App、Flutter Web 或 React 等控制端均可实现这份契约。部署模式、账号登录与资料分发独立于协议。

## 连接与发现

- 电视在电视模式打开时提供 `ws://<私网 IPv4>:8765/ws`。一条 WebSocket 文本消息包含一个 JSON-RPC 2.0 对象。请求 ID 为字符串或整数。单帧上限 8192 字符。v1 逐条请求，不使用 JSON-RPC 批处理。
- Android / Windows 发布 `_boardgame-tv._tcp` DNS-SD 服务，端口来自 SRV，TXT 中 `id` 为每安装实例保存的 UUID，`v=1` 为版本。IP 来自解析结果。设备名称使用服务实例名。
- 已登录的电视可在 NAS 心跳中同时报告私网地址、端口和名称。目录返回 `lan: {id, host, port, name}`。同一个 `id` 合并到一行。NAS 可能仍返回无法从当前网络访问的候选地址。
- 网页扫码入口为 `https://<Web 来源>/#/connect-tv?id=<uuid>&host=<IPv4>&port=<端口>&code=<六位数字>`。电视显示的二维码在 URL 片段中携带配对码。手动输入为 `IPv4[:port]`。当前 Chrome 从 HTTPS 页面发起连接并处理局域网权限。部署在其他来源时，将原生接收端构建参数 `BOARD_TV_WEB_ORIGIN` 配置为完整 HTTPS 来源，默认 `https://cznas.pp.ua:8084`。
- Windows 电视模式使用系统专用网络的入站规则开放 TCP 8765。
- 局域网传输故障才能在 NAS 可用时回退到同一个设备 ID。配对失败和设备身份不匹配由调用端提示。现有 HTTP 中继沿用同一电视执行入口。切换通道后不重发结果未知的指令。

## 握手与指令

| 方法 | params | result |
| --- | --- | --- |
| `tv.hello` | `{version: 1}` | `{version: 1, deviceId, name}` |
| `tv.pair` | `{code}` | `{credential}` |
| `tv.authenticate` | `{credential}` | `{authorized: true}` |
| `tv.state` | `{}` | 当前完整状态 |
| `tv.key` | `{key}` | `{accepted: true, revision}` |
| `tv.open` | `{gameId, target}` | `{accepted: true, revision}` |

先握手。有预期设备 ID 时，控制端在提交配对码或已保存凭证前核对电视回执。首次配对由电视生成有效期两分钟的六位码，成功使用一次后失效，最多尝试六次。电视本地保存授权，客户端按 TV ID 保存凭证，后续连接无需 NAS。认证完成后才可接收状态或发送指令。

`key` 为 `up`、`down`、`left`、`right`、`select`、`back`、`home`、`previousPage` 或 `nextPage`。`target` 为 `detail` 或 `rulebook`。投送回执表示电视接受了导航指令，文件是否成功打开以随后状态为准。

电视顺序执行多个客户端的指令。进入新页面或规则书页码变化时，向已认证客户端发送 `tv.stateChanged` 通知。状态是 `{revision, screen, gameId, page}`。`screen` 为 `discover`、`catalog`、`detail` 或 `rulebook`，无对应项目时 `gameId` 与 `page` 为 `null`。页码从 1 开始。`revision` 在本次接收服务运行期间递增。每次重连重新查询状态，再比较同一连接里的版本，忽略较旧快照。

| 错误码 | 含义 |
| --- | --- |
| -32600 / -32601 / -32602 | 请求、方法或参数无效 |
| -32001 | 需要本地配对 |
| -32002 | 配对码无效、过期或已使用 |
| -32003 | 客户端确认的设备 ID 不匹配 |
| -32004 | 协议版本不兼容 |
| -32005 | 连接不可用或超时，连接阶段可尝试同设备 NAS 回退 |
| -32006 | 电视无法执行指令 |
| -32007 | 电视指令队列繁忙 |

[语言无关的请求和响应示例](tv-lan-v1.examples.json) 随协议提交，可供 React 接入和合约测试。局域网离线配对与遥控要求网页已加载，首次加载网页以及打开未缓存资料仍需可访问相应资源。

## 验证

`flutter test test/tv_lan_socket_test.dart` 使用应用的接收器和真实 TCP socket 验证合约、离线配对和多客户端。在 Windows 本机设置 `BOARD_TV_CHROME_TEST` 为 Chrome 可执行文件，`BOARD_TV_TEST_ADDRESS` 为可绑定的私网 IPv4，再运行同一测试，可在隔离的临时 Chrome 配置中验证 HTTPS 页面拒绝和允许局域网权限的行为。此浏览器探针使用 Node.js 原生 WebSocket 与 OpenSSL，并在临时 HTTPS 页面中运行同一协议。
