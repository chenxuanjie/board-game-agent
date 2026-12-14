# Riverpod 改造交接

工程规范见[桌游助手开发规范与标准](development-standards.md)，现有组件归属见[系统架构](system-architecture.md#system)。

<a id="phase-5"></a>
## 已完成的迁移

阶段 0–5 已完成，基线为 `refactor/riverpod-architecture` 的 `098cb69`。逐阶段记录可用 `git show 098cb69:docs/riverpod-refactor-plan.md` 查阅。阶段 5 静态分析通过，全量测试 945/945 通过。

- [根入口](../lib/main.dart) 装配依赖，[应用根组件](../lib/app/board_game_agent_app.dart) 管理启动与容器释放，[Agent 页面路由](../lib/app/agent_page_routes.dart) 维护 AI 工具产生的页面入口。
- [工作区协调器](../lib/app/state/workspace_lifecycle.dart) 协调切换账号、PowerSync 回刷、更新交接和退出排空。写入前核对账号代际。异步排空在关闭流程中显式等待，`ref.onDispose` 只做同步清理。
- [设置导入导出和 WebDAV 配置](../lib/features/settings/state/settings_transfer_provider.dart) 按根容器共享。Windows 的显式 WebDAV 备用更新实现保留。
- 保留手写 Riverpod 及根容器禁用隐式重试的设置。AI 按会话合批流式正文，音频电平独立订阅。`app-foundation` 保持框架无关。

<a id="phase-6"></a>
## Phase 6 共享配对、电视遥控与账号扩展（暂缓）

恢复开发时，以 `codex/android-tv` 的 `bf46c61` 为协议参考，按以下归属移植。先核对协议文档和 socket 测试。

| `codex/android-tv` 原文件 | 现状问题 | 目标归属与拆解方式 |
| --- | --- | --- |
| `docs/protocols/tv-lan-v1.md` + `.examples.json` | 协议清晰且已验证，需保留 | 原样迁入 `docs/protocols/`，继续作为 JSON-RPC 2.0 合约基线 |
| `features/identity/services/tv_pairing_client.dart`（449L） | 混在 `identity/` 下，被 `AccountService` 直接持有 | 迁入 `lib/features/pairing/`，拆分共享配对传输与扫码授权接口 |
| `features/television/tv_lan_protocol.dart`、`tv_lan_store.dart` | 承载本地握手与凭证 | `tv_lan_protocol.dart` 保留协议定义；凭证与配对入口收口到 `lib/features/pairing/` |
| `features/identity/services/tv_remote_session.dart`（130L）+ `AccountService` 新增的 376 行（`_localTv` / `connectLocalTv` / `_localTvStatus` / Relay 回退） | 强行塞进 `AccountService`，导致离线局域网投屏与账号服务耦合 | 全部独立到 `lib/features/television/state/tv_remote_session_provider.dart`；默认可离线运行局域网连接，仅在局域网不可用时按需 `ref.read(authSessionProvider)` 发起同账号 NAS 中继回退，并注册 `ScopedWorkParticipant` 保证切号清会话 |
| `features/television/tv_lan_discovery.dart`、`tv_lan_client.dart`、`tv_lan_receiver*.dart` | 依赖页面手动生命周期管理 | 包装为 `tvLanDiscoveryProvider.autoDispose`、`tvLanReceiverProvider` |
| `ui/mobile/connect_tv_screen.dart`（1,080L） | 单页混杂发现、扫码、6 位码、登录确认、遥控连接 | 拆为独立配对控制器 + 扫码/配对码入口组件 + 发现列表组件，共享配对通道既能给电视登录也能发起投屏遥控 |
| `ui/tv/*`、`ui/mobile/tv_remote_screen.dart`、`ui/shared/tv_cast_button.dart`、`features/library/services/tv_reading_history.dart` | 直接依赖 `AccountScope` 与 `AppController` | 改为 `ConsumerWidget` / `ConsumerStatefulWidget`，按需订阅 `tvRemoteSessionProvider`、`catalogProvider`、`authSessionProvider` |


1. **6A. 建立共享扫码配对通道（`lib/features/pairing/`）**
   - 引入所需依赖（按 `codex/android-tv` 基线核查版本：`mobile_scanner`、`qr_flutter`、`bonsoir`、`web_socket_channel`）。
   - 统一实现二维码/片段 URI（`#/connect-tv?id=...&host=...&port=...&code=...`）与 6 位配对码解析、`tv.hello` 握手与设备 ID 校验、本地设备凭证存储（`tv_lan_store`）和 NAS 配对客户端（`tv_pairing_client`）。
   - 定义统一的配对意图分发：同一套扫码/配对码入口可根据目标模式路由到“跨端账号登录授权”或“局域网/在线电视遥控连接”。
2. **6B. 账号与登录系统扩展（`lib/features/identity/`）**
   - 复用 `lib/features/pairing/` 接入 **手机扫码/配对码/近场免扫码登录电视**，仅调用 `authSessionProvider` 签发授权令牌，不向认证模块引入任何电视遥控状态。
   - 后续新增多账号快速切换、OAuth/Passkey、设备会话管理、个人资料/权益字段时，只在 `authSessionProvider` / `userProfileProvider` 内演进，下游所有域继续无感复用 `WorkspaceLifecycleCoordinator` 与 `activeAccountScopeProvider`。
3. **6C. 电视投屏与遥控域（`lib/features/television/` + `lib/ui/tv/`）**
   - 独立提供：
     - `tvLanDiscoveryProvider.autoDispose`（DNS-SD `_boardgame-tv._tcp` 扫描，关页自动释放）。
     - `tvRemoteSessionProvider`（跨路由保活、局域网 WebSocket JSON-RPC 2.0 优先、仅在传输故障且已登录时按需读取 `authSessionProvider` 切换同账号 NAS HTTP 中继回退、切通道不重发结果未知指令）。
     - `tvLanReceiverProvider`（Android TV / Windows 原生接收端监听与指令顺序执行，推送 `tv.stateChanged`）。
     - `tvReadingHistoryProvider`（规则书阅读进度接续）。
   - `tvRemoteSessionProvider` 注册 `ScopedWorkParticipant`：账号切换/退出时自动断开私有中继会话；未登录时离线局域网配对与规则书投送继续可用。
   - 将原 1,080 行的 `connect_tv_screen.dart` 拆解为清晰子视图；在 `game_detail` / `pdf_document_screen` / `markdown_document_screen` 仅通过轻量 `TvCastButton`（`ConsumerWidget`）接入。
4. **Phase 6 验收**：
   - 移植并跑通 `codex/android-tv` 的真实 socket 合约测试 `test/tv_lan_socket_test.dart`（含离线配对、多客户端、设备 ID 校验、版本乱序忽略）。
   - 补齐“登录态下局域网→中继回退”与“切换账号时清理私有中继会话、不影响离线局域网边界”行为回归测试。
   - 按 [development-standards.md](development-standards.md#validation) 执行 `flutter analyze` 与全量 `flutter test --no-pub`；如需真机 Android TV / Windows 局域网联调与 Chrome LAN 权限探针，单独记录实测证据。
