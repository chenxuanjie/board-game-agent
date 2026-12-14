# Riverpod 深度重构与阶段性改造交接方案

> 更新：2026-12-14 · 适用分支：`refactor/riverpod-architecture`（基于 `develop@00b0c29`）
>
> **文档定位**：本文件是 `board-game-agent` 引入 Riverpod、拆解单体 `AppController` 与 `AccountService`、并为后续**共享扫码配对通道、投屏/电视遥控、登录与账号系统扩展**铺路的阶段性实施蓝图与 AI 交接清单。本文件**不构成另一套开发标准**；所有工程边界、异步取消、数据与账号隔离、UI/动效、验证及交付规则仍以 [桌游助手开发规范与标准](development-standards.md) 为唯一准绳。

---

## 目录

1. [重构背景与不可违背红线](#constraints)
2. [Phase 0 基线](#phase-0-done) 与 [Phase 0.5 工作区保护](#phase-05)
3. [目标架构全景与 `codex/android-tv` 盘点](#target-architecture)
4. [Phase 1 – 3 实施记录与 Phase 4 – 6 路线](#phases)
5. [给接手 AI 的执行规范与高危坑位速查](#handoff-guide)

---

<a id="constraints"></a>
## 1. 重构背景与不可违背红线

### 1.1 改造前的痛点（develop 基线）

- **单体 `AppController` 伪拆分**：`lib/app/state/app_controller.dart`（1,121 行）与 15 个 `part` 文件共 **6,161 行**，全部共享同一个 `ChangeNotifier` 的私有状态与广播通道；`lib/` 下共 82 个文件（其中 UI 层 58 个文件）及 `test/` 下 30+ 个测试文件直接依赖它。
- **双中心循环依赖**：`lib/main.dart` 通过 `late final` 与闭包将 `AppController` 与 `AccountService`（908 行）双向绑定；`AccountService` 内部混杂认证状态机、服务地址配置、PowerSync 个人库同步、公共同步流（`BoardPublicSync`）和评论服务（`GameCommentsService`）。
- **投屏与配对强侵入旧架构**：历史分支 `codex/android-tv`（`bf46c61`）已实现完整的局域网/中继投送与电视登录协议（`tv-lan-v1`），但在旧架构下被迫给 `AccountService` 额外塞入 **+376 行**、给 `main.dart` 塞入 **+123 行**，且 `connect_tv_screen.dart` 膨胀到 1,080 行。

### 1.2 不可违背的工程红线

接手后续阶段的任何修改都必须守住以下底线：

1. **手写 Riverpod 3.x，不引入 `build_runner` 代码生成**：统一使用 `NotifierProvider`、`AsyncNotifierProvider`、`Provider`、`.family`、`.autoDispose`，保持零代码生成，避免拖慢本地测试与 Docker Web 构建层。
2. **禁止修改 `../apps/app-foundation` 引入 Riverpod**：`app_identity`、`app_ai_assistant`、`app_ai_assistant_services`、`app_client`、`app_core`、`app_update`、`webdav_settings` 为多应用共享包，必须保持纯 Dart/Flutter，只在 `board-game-agent` 内部用 Riverpod 适配器包装。
3. **关闭 Riverpod 3 默认隐式重试**：所有生产容器与测试容器必须通过 `createAppProviderContainer` / `wrapWithTestProviderScope` 应用 `disableImplicitProviderRetry`，重试由各业务域按 [development-standards.md](development-standards.md#async) 显式有界控制，禁止认证/权限/格式错误后台盲试。
4. **严禁依赖 `ref.onDispose` 做异步排空**：Riverpod 的 `ref.onDispose` 是同步的。账号切换与更新安装前的本地落盘、流式中止、语音停止必须走 `WorkspaceLifecycleCoordinator` 两阶段屏障，排空成功前绝不发布新的 `ActiveAccountScope`。
5. **守住高频流式与音频电平隔离**：AI 文字增量（约 40ms 合批）和听写电平（`speechLevel`）必须保持独立细粒度订阅，绝不触发 `MaterialApp`、桌面/手机壳层、侧栏或输入栏重建。
6. **切完即清，不留永久双轨**：每个域迁入 Riverpod 并通过测试后，立即移除 `AppController` / `AccountService` 中的旧重复状态与兼容包装，不在 Phase 5 之前留下死代码，在 Phase 5 彻底删除 `AppController` 与 `AccountScope`。
7. **本轮不做路由大改版**：保留现有 `DesktopWorkspace`、`HomeScreen`、`SpatialWorkspace` 的页面路由、窗口框架、封面衔接和 Agent 导航回执，壳层仅升级为 `ConsumerStatefulWidget` 精确订阅状态。

---

<a id="phase-0-done"></a>
## 2. Phase 0 与 Phase 0.5

Phase 0 引入容器和协调器。审查时 8 项原测试通过，另加的 4 个故障注入场景均复现了竞态。Phase 0 与 0.5 合并为一个可交接基线，以下文件清单反映修复后的接口，原始测试结果单列在 §2.2。基线提交为 `ee1363f`。后续变更见 [Phase 1 实施记录](#phase-1)。

### 2.1 Phase 0 文件清单与接口契约

| 文件 | 状态 | 职责与核心导出 |
| --- | --- | --- |
| [pubspec.yaml](../pubspec.yaml) / `pubspec.lock` | 已修改 | 引入 `flutter_riverpod: ^3.3.0`（锁定 `flutter_riverpod 3.3.0`、`riverpod 3.2.1`），未引入 `build_runner`。 |
| [lib/app/state/provider_runtime.dart](../lib/app/state/provider_runtime.dart) | 新增 | ① `disableImplicitProviderRetry`：关闭隐式指数退避重试；② `createAppProviderContainer`：统一根容器工厂；③ 过渡期桥接 `legacyAppControllerProvider`、`legacyAccountServiceProvider`（Phase 1 已移除）。 |
| [lib/app/state/workspace_lifecycle.dart](../lib/app/state/workspace_lifecycle.dart) | 新增 | `ActiveAccountScope` 固定账号与存储。通过 `initialAccountScopeProvider` 注入初始值，`workspaceLifecycleProvider` 协调切换、回刷和更新。下游订阅 `activeAccountScopeProvider` 或 `workspaceMutationsBlockedProvider`。参与协议见 §2.3。 |
| [lib/main.dart](../lib/main.dart) | 已修改 | Phase 0 时 `BoardGameAgentApp` 支持可选 `providerContainer` 与 `providerOverrides`；在 `initState`/`dispose` 管理根 `ProviderContainer`，用 `UncontrolledProviderScope` 包裹整棵应用树（零破坏兼容既有根测试）；`_createUpdateService().beforeInstall` 已接入 `workspaceLifecycleProvider.notifier.prepareForAppUpdate()`。 |
| [test/support/riverpod_test_harness.dart](../test/support/riverpod_test_harness.dart) | 新增 | `createTestProviderContainer`（自动 `addTearDown(dispose)`）与 `wrapWithTestProviderScope`，与生产共享同一重试策略。 |
| [lib/features/settings/services/workspace_update_service.dart](../lib/features/settings/services/workspace_update_service.dart) | 新增 | 包装原有安装服务，校验后获取写锁，平台交接结束、失败或取消后释放，保留进度与取消接口。 |
| [test/workspace_lifecycle_coordinator_test.dart](../test/workspace_lifecycle_coordinator_test.dart) | 新增 | 协调器行为、异常恢复、并发时序、容器重试策略。 |

### 2.2 Phase 0 验证事实（2026-12-14）

| 检查项 | 结果 | 说明 |
| --- | --- | --- |
| `dart format --output=none --set-exit-if-changed`（5 个相关文件） | 通过 | 0 差异 |
| `flutter analyze` | 通过 | `No issues found!` |
| `flutter test --no-pub test/workspace_lifecycle_coordinator_test.dart` | 通过 | 8/8 通过 |
| 完整 `flutter test --no-pub` | 通过 | **913/913 全部通过**（含 `desktop_account_navigation_test.dart` 对 `MaterialApp` 无多余重建的保护） |
| 平台产物构建（APK / EXE / Web Docker） | 不适用 | Phase 0 为纯内部状态底座，未要求构建 |
| 真机 / 真实 NAS 联调 | 未验证 | Phase 0 未更改网络协议、存储格式或平台通道 |

<a id="phase-05"></a>
### 2.3 Phase 0.5 工作区保护与迁移契约

`ready` 允许写入。切换、回刷、准备安装与切换失败等待重试期间分别进入 `switching`、`reloading`、`preparingUpdate`、`failed`。个人操作在等待前捕获 `epoch`，必要时调用 `awaitMutationsAllowed(epoch)` 等待回刷，进入本地队列前同步复核 `canMutate(epoch)`。复核与入队之间不得再挂起。

| 审查复现 | 修复与后续调用要求 |
| --- | --- |
| 同账号内回刷超过 15 秒，新编辑被迟到快照覆盖 | `readForReload(scope, hint)` 只读，返回同步、不抛错的提交闭包。不得在读取时更新内存、持久化或推进增量基线。协调器等待全部快照，核对本轮回刷标识、切换代际、账号 epoch 与参与者版本后才执行闭包。超时或读取失败丢弃整批结果。回刷返回 false 或抛错时，调度方保留失效意图。 |
| 用户和环境不变，换数据集或重开数据库仍指向旧实例 | 显式 `switchScope` 总是重绑。真实个人库传 `targetDatasetId`，`targetUserId` 为身份 ID，`targetScopeKey` 为环境与用户联合键。偏好和会话存储的 `identityUserId` 均取联合键，两者必须引用同一个目标库。游客身份和键均为 null。校验失败保留旧域并锁写。 |
| 首次取消未结束，第二次空操作已放行新账号 | 立即启动 `abortTransientWork`，并发切换和超时重试共享仍在运行的 Future。等待实际取消和当前回刷结束，再执行 `drainLocalWrites`，最后打开并发布最新目标。排空失败须在原域重试，不丢弃脏数据。 |
| 一条队列已排空，另一条仍忙时新写入成功 | `prepareForAppUpdate` 先检查交互阻断原因，再锁写并排空，完成后复核空闲状态。返回绑定本次准备的幂等释放函数。由 `WorkspaceUpdateService.install` 的 finally 释放，覆盖 Android 再次等待前台与 Windows 启动安装器。准备失败自动解锁。 |

**数据库归属**　打开函数在返回前负责自身失败清理，成功返回候选域后由协调器负责。过期、校验失败或超时后迟到的候选库会被清理。切换提交后才释放原库，复用同一实例时不关闭。默认调用 `personalStore.close()`，传入 `closeScope` 时由该回调替代默认关闭。业务 Provider 只借用存储。15 秒是各次等待的默认上限，超时不会终止底层 I/O。安装排空超时后，旧排空仍在运行时拒绝再次交接，完成后须重新排空。

**Phase 0.5 接线范围（历史）**　安装入口已保护旧控制器的个人操作、AI 发送与配置、皮肤、昵称和评论写入，并保留现有队列排空。真实登录切换、PowerSync 调度和业务存储仍由旧路径管理。此阶段未将生产账号接入协调器，也未改变存储格式、网络协议和公共包。正式迁移前，不能把默认访客域当作生产登录态使用。

### 2.4 Phase 0.5 验收

专项命令覆盖协调器、原有个人数据、评论、皮肤、账号导航及平台更新路径。

```powershell
flutter test --no-pub test/workspace_lifecycle_coordinator_test.dart test/identity_scope_storage_test.dart test/account_service_test.dart test/account_personal_refresh_test.dart test/desktop_account_navigation_test.dart test/game_comments_api_test.dart test/android_background_update_test.dart test/windows_update_test.dart test/public_app_update_test.dart test/skin_shop_test.dart
```

2026-12-14 在 Windows 开发环境执行，15 个相关 Dart 文件格式检查通过，`flutter analyze --no-pub` 无问题。专项 139/139 通过（含协调器 19 项），全量 `flutter test --no-pub` 927/927 通过。取消与安装交接使用模拟服务，未启动实际安装器。未构建平台产物，未验证真机、浏览器或真实 NAS。

---

<a id="target-architecture"></a>
## 3. 目标架构全景与 `codex/android-tv` 盘点

### 3.1 目标单向依赖图（DAG）

```mermaid
flowchart TD
    S0["Scope 0 · 设备与进程级\nappSettings / serviceConnection / aiConfig / appUpdate"]
    S1["Scope 1 · 公开服务源级 (随 origin 变)\ncatalog / libraryResources / libraryUpdates / publicSync / rankings / public comments"]
    S2["Scope 2 · 纯身份认证级 (features/identity)\nauthSession / savedLogins / tokenProvider"]
    COORD["WorkspaceLifecycleCoordinator\n两阶段异步排空屏障 · reloadIfIdle · prepareForAppUpdate"]
    S3["Scope 3 · 活跃账号工作区 (不可变 ActiveAccountScope)\nuserProfile / favorites / browsingHistory / activities / skinShop / gallery / browseSession / comment drafts and commands"]
    S4["Scope 4 · AI 助手域 (细粒度高频流隔离)\nconversations / messages.family / aiRun.family / streamingReply.family / voice / assistantSession / agentTools"]
    PAIR["共享配对通道 (features/pairing)\nQR 与 URI 解析 · 6位码 · tv.hello 校验 · 凭证库 · NAS 配对客户端"]
    TV["投屏与电视遥控域 (features/television)\ntvLanDiscovery(.autoDispose) / tvRemoteSession / tvLanReceiver / 离线局域网 + 同账号中继回退"]

    S0 --> S1
    S0 --> S2
    S2 --> COORD
    COORD --> S3
    S1 --> S3
    S3 --> S4
    S0 --> S4
    S1 --> S4

    PAIR --> S2
    PAIR --> TV
    S2 -. "可选：仅 LAN 失败时同账号中继回退" .-> TV
    COORD -. "ScopedWorkParticipant：切号清理私有中继" .-> TV
    S1 --> TV
```

### 3.2 `codex/android-tv`（`bf46c61`）盘点与重整映射

`codex/android-tv` 分叉自 `5.0.0+55`，而 `develop` 已演进至 `5.5.1+73`（含 `app_core`/`app_ai_assistant`/`app_update` 统一包与 AG-UI 工具）。**不要直接 `git merge codex/android-tv` 到旧 `AccountService`**；应在 Phase 5 清退旧控制器后，在 Phase 6 按下表将已验证的协议与 UI 模块化迁入新骨架：

| `codex/android-tv` 原文件 | 现状问题 | 目标归属与拆解方式 |
| --- | --- | --- |
| `docs/protocols/tv-lan-v1.md` + `.examples.json` | 协议清晰且已验证，需保留 | 原样迁入 `docs/protocols/`，继续作为 JSON-RPC 2.0 合约基线 |
| `features/identity/services/tv_pairing_client.dart`（449L） | 混在 `identity/` 下，被 `AccountService` 直接持有 | 迁入 `lib/features/pairing/`，拆分共享配对传输与扫码授权接口 |
| `features/television/tv_lan_protocol.dart`、`tv_lan_store.dart` | 承载本地握手与凭证 | `tv_lan_protocol.dart` 保留协议定义；凭证与配对入口收口到 `lib/features/pairing/` |
| `features/identity/services/tv_remote_session.dart`（130L）+ `AccountService` 新增的 376 行（`_localTv` / `connectLocalTv` / `_localTvStatus` / Relay 回退） | 强行塞进 `AccountService`，导致离线局域网投屏与账号服务耦合 | 全部独立到 `lib/features/television/state/tv_remote_session_provider.dart`；默认可离线运行局域网连接，仅在局域网不可用时按需 `ref.read(authSessionProvider)` 发起同账号 NAS 中继回退，并注册 `ScopedWorkParticipant` 保证切号清会话 |
| `features/television/tv_lan_discovery.dart`、`tv_lan_client.dart`、`tv_lan_receiver*.dart` | 依赖页面手动生命周期管理 | 包装为 `tvLanDiscoveryProvider.autoDispose`、`tvLanReceiverProvider` |
| `ui/mobile/connect_tv_screen.dart`（1,080L） | 单页混杂发现、扫码、6 位码、登录确认、遥控连接 | 拆为独立配对控制器 + 扫码/配对码入口组件 + 发现列表组件，共享配对通道既能给电视登录也能发起投屏遥控 |
| `ui/tv/*`、`ui/mobile/tv_remote_screen.dart`、`ui/shared/tv_cast_button.dart`、`features/library/services/tv_reading_history.dart` | 直接依赖 `AccountScope` 与 `AppController` | 改为 `ConsumerWidget` / `ConsumerStatefulWidget`，按需订阅 `tvRemoteSessionProvider`、`catalogProvider`、`authSessionProvider` |

---

<a id="phases"></a>
## 4. Phase 1 – 3 实施记录与 Phase 4 – 6 路线

各阶段完成后执行 `dart format`、`flutter analyze`、专项回归和全量 `flutter test --no-pub`。检查通过后按用户授权独立提交，不把下个阶段的修改混入当前基线。

---

<a id="phase-1"></a>
### Phase 1  外围业务、服务连接与社区状态（1A、1B 已完成）

2026-12-14 完成。本阶段提交为 `e53eb72`，后续迁移见 [Phase 2](#phase-2)。下表的“迁出源”指改造前的位置。

- **容器与入口**　[AppController](../lib/app/state/app_controller.dart) 通过 `createAppProviderContainer` 装配真实偏好、会话存储、AI 服务与语言联动，测试可传 `providerOverrides`。应用根节点、账号和独立页面共用 `controller.providers`。根节点只订阅语言和配色，更新开关使用独立监听。两个 `legacy*` 桥接 Provider 已删除。
- **个人域与回刷**　[账号服务](../lib/features/identity/services/account_service.dart) 分发目标，[工作区桥接](../lib/app/state/app_controller/identity_scope.dart) 调用协调器。旧域先取消任务、排空本地写入，再在 `openNextScope` 内开库。发布后仍锁写，直到 `activateScope` 完成。安装锁释放时重试最新目标。PowerSync 保留 250 ms 合批，调用 `reloadIfIdle`。会话版本头、收藏、最近浏览和投票基线跟随整批投影提交。
- **社区边界**　[公共同步](../lib/features/community/state/public_sync_provider.dart) 在同一 origin 下复用。游戏页通过 [评论 Provider](../lib/features/community/state/game_comments_provider.dart) 的 `gameCommentsProvider(slug)` 订阅读取公开行，不携带个人点赞或待发送内容。最后一位订阅者离开时解除游戏监听，账号命令队列保留到切换排空。登录、退出及会话恢复仍由账号服务发起。
- **当时的边界**　Phase 1 保留旧控制器中的会话、收藏与排行，以及 `AccountService` 中的认证、个人 PowerSync 和昵称。

#### 1A. 外围业务域迁出 `AppController`

| 目标模块 | 迁出源 | 核心 Provider 与职责 | 改造调用方 |
| --- | --- | --- | --- |
| `lib/features/settings/state/app_settings_provider.dart` | `app_controller.dart` 中 `_language`、`_colorScheme`、`_checkForUpdates` | `appSettingsProvider`（`Notifier<AppSettingsState>`），派生 `appLanguageProvider`、`appCopyProvider`、`appPaletteProvider`、`colorSchemeProvider`、`checkForUpdatesProvider`。注意切换语言时联动 `catalog` / `tts` 的协调点。 | `lib/main.dart`（`MaterialApp` 改为 `select` 监听外观与更新开关）、`settings_pane.dart`、`settings_screen.dart` |
| `lib/features/skins/state/skin_shop_provider.dart` | `app_controller/skin_shop.dart`（186L） | `skinShopProvider`（`Notifier<SkinShopState>`），监听 `activeAccountScopeProvider` 并注册 `ScopedWorkParticipant`（处理签到、解锁、装备、限时免费自动装配）。**作为首个真实 UI 完整试点页**。 | `ui/shared/skin_shop_screen.dart`、`ui/desktop/settings_pane.dart`、`ui/desktop/settings/preferences_cards.dart`、`ui/mobile/settings_screen.dart`、`ui/shared/assistant/assistant_presentation.dart`、`sky_scene.dart` |
| `lib/features/activities/state/activities_provider.dart` | `app_controller.dart` 中 `_activities`、`_activitySaveQueue`、`_drainActivityWrites` | `activitiesProvider`（`Notifier<ActivitiesState>`）+ `unreadActivityCountProvider`，作为首个真实写队列验证 `drainLocalWrites`、`readForReload` 与同步提交闭包。 | `ui/desktop/activity_popup.dart`、`ui/desktop/workspace.dart`、`ui/mobile/home_screen.dart`、`ui/shared/spatial/spatial_workspace.dart` |
| `lib/features/assistant/state/ai_config_provider.dart` | `app_controller/ai_configuration.dart`（231L）+ `assistant_model_catalog.dart`（84L）+ `service_status.dart` 中 AI 检测部分 | `aiConfigProvider`（BYOK + Loomex 默认配置、自定义预设）、`aiModelCatalogProvider`、`aiConnectivityProvider`。 | 解耦 `SettingsTransferService`、`DesktopAiSettingsService`、`ui/desktop/settings/ai_service_card.dart`、`ui/shared/settings_transfer_screen.dart`、`ui/shared/assistant/model_selector.dart` |

#### 1B. 拆解 `AccountService` 第一刀

| 目标模块 | 迁出源 | 核心 Provider 与职责 |
| --- | --- | --- |
| `lib/features/identity/state/service_connection_provider.dart` | `AccountService` 中 `_serviceConfiguration`、`configureService`、`clearConfiguration`、`serviceOriginKey` | 独立管理服务端 `origin`（Web 同源 vs Native 持久化配置），不再与登录态混写。 |
| `lib/features/community/state/game_comments_provider.dart` | `AccountService._comments`、`GameCommentsService` | Scope 1 的 `gameCommentsProvider.family(String gameSlug)` 只读公开数据，`.autoDispose` 配对 `watchGame` / `unwatchGame`。Scope 3 的 `commentsControllerProvider` 管理草稿、点赞、乐观投影、命令与拒绝记录，按账号隔离并注册 `drainLocalWrites`。页面关闭不销毁待写队列。 |
| `lib/features/community/state/public_sync_provider.dart` | `AccountService._startPublicSync`、`retryPublicSync`、`BoardPublicSync` | 绑定 `serviceConnectionProvider`（游客和登录用户共用），将公开发布水位分发给 `catalog`、`rankings`、`comments` 和 `publicReleaseMonitorProvider`。 |

#### Phase 1 必跑回归
```powershell
flutter test --no-pub test/workspace_lifecycle_coordinator_test.dart test/identity_scope_storage_test.dart test/account_personal_refresh_test.dart test/android_background_update_test.dart test/skin_shop_test.dart test/skin_shop_kit_test.dart test/app_activity_test.dart test/settings_transfer_test.dart test/ai_api_config_test.dart test/comment_queue_recovery_test.dart test/comment_recovery_ui_test.dart test/game_comments_api_test.dart test/board_public_sync_test.dart test/desktop_account_navigation_test.dart test/account_service_test.dart test/windows_update_test.dart test/public_app_update_test.dart test/account_menu_test.dart test/account_screen_test.dart test/saved_login_store_test.dart test/comment_skeleton_test.dart
```
78 个变更的 Dart 文件格式检查通过，`flutter analyze --no-pub` 无问题。专项回归 242/242 通过，全量 `flutter test --no-pub` 934/934 通过。新增 [账号与回刷集成测试](../test/account_personal_refresh_test.dart) 覆盖同账号换库、取消安装后继续退出、评论订阅释放与活动写入隔离。[账号服务测试](../test/account_service_test.dart) 覆盖 Web 同源、写失败恢复和公共订阅跨账号复用。[评论测试](../test/game_comments_api_test.dart) 验证公开行不泄露私人状态。测试使用本地数据库、模拟网关与模拟安装服务，未连接真实 NAS 或构建平台产物。

---

<a id="phase-2"></a>
### Phase 2  账号工作区、个人数据与排行（2A、2B 已完成）

2026-12-14 从 `e53eb72` 继续，本阶段提交为 `17b4714`。后续迁移见 [Phase 3](#phase-3)。表中“迁出源”指本轮改造前的位置。

- **工作区交接**　认证会话发布目标账号与数据集。`AccountWorkspaceBridge` 对请求排序，处理安装锁和过期请求。`workspaceTransitionProvider` 通过 `switchScope` 排空旧写入、打开个人库、绑定偏好和会话存储并恢复新域。同账号换数据集也需更换工作区。
- **生命周期**　[PersonalProjection](../lib/app/state/personal_projection.dart) 按 `activeAccountScopeProvider` 绑定个人域，注册和注销工作区参与者。PowerSync 回刷先读取各域快照，协调器核对代际后统一发布。切号或切换失败期间，两类推荐均隐藏上个工作区的数据。
- **过渡边界**　`AccountService` 使用共享容器，保留应用生命周期、连接装配与 `AccountScope` 通知，不再接收 `AppController`。`workspacePortsProvider` 注入存储和未迁出业务的回调。本阶段结束时，`identity_scope.dart` 还负责旧目录请求的取消与 AI 会话交接。已删除旧 `collections.dart`、`gallery.dart` 和 `rankings.dart`。旧页面暂通过控制器获取当前 Provider 引用，`main.dart` 的 AI 工具与资源服务仍通过回调读取账号信息，分别随 Phase 4 和 Phase 3 迁移。Phase 5 清退壳层。
- **目录衔接**　[catalogSnapshotProvider](../lib/features/games/state/catalog_provider.dart) 供推荐与排行使用。Phase 3 已将它改为 `catalogProvider` 的只读投影。

#### 2A. 认证、工作区与同步

| 实现模块 | 迁出源 | 当前职责 |
| --- | --- | --- |
| `lib/features/identity/state/auth_session_provider.dart` | `AccountService` 中 `IdentityController`、`_loginGeneration`、`signIn`、`cancelSignIn`、`signOut`、`restore`、`savedLogins`、`aiAccessToken` | 纯认证状态机：`AuthSessionState`（`status`、`user`、`trust`、`needsOtp`、`error`、`savedLogins`）+ `accessToken()`。异步取令牌后再次核对账号和登录代际。 |
| `lib/features/identity/state/user_profile_provider.dart` | `AccountService._nickname`、`saveNickname`、`nicknameKey` | 订阅 `activeAccountScopeProvider`，读写个人库 `preferences.nickname`，昵称写入固定在发起时的个人库，切换前等待落盘。 |
| `lib/features/identity/state/account_workspace_bridge.dart` | Phase 1 唯一桥接入口 | 由 `authSessionProvider` 提供目标账号、环境与数据集，沿用 `switchScope` 开库、交接和关闭契约，移除 `AccountService` 对 `AppController` 的构造依赖。 |
| `lib/features/identity/state/personal_sync_provider.dart` | `AccountService._schedulePersonalRefresh`、`_PersonalRefresh`、`BoardSyncConnector` | 监听活跃域的 `personalStore`，建立 PowerSync 连接、监听表失效通知、保持 250ms 合批定时器与前后台暂停/恢复，到期调用 `ref.read(workspaceLifecycleProvider.notifier).reloadIfIdle(hint: ScopeReloadHint(...))`。 |

#### 2B. 个人业务与排行域迁出 `AppController`

| 目标模块 | 迁出源 | 核心 Provider 与职责 | 重点修复点 |
| --- | --- | --- | --- |
| `lib/features/games/state/favorites_provider.dart` | `app_controller/collections.dart`（收藏部分）+ `app_controller.dart` 推荐缓存 | `favoritesProvider`（串行写队列 + `ScopedWorkParticipant`）+ **纯派生 `personalizedRecommendationsProvider`**（监听 `catalog` + `favorites`，删除手工 `_personalizedCatalog` 缓存）。 | 保持未登录/个人权限校验与乐观反馈失败回滚 |
| `lib/features/games/state/browsing_history_provider.dart` | `collections.dart`（搜索历史、最近浏览）+ `app_controller.dart` 每日推荐 | `searchHistoryProvider`、`recentGamesProvider`、`dailyRecommendationsProvider`（均注册 `ScopedWorkParticipant`）。 | 目录就绪、工作区激活、恢复前台与本地午夜显式调用 `generate()`。页面只读 `dailyRecommendedGamesProvider`，空目录不覆盖历史，写入失败在排空时重试。 |
| `lib/features/games/state/rankings_provider.dart` | `app_controller/rankings.dart`（97L）+ `gameVotes` + `nationalDayList` | `favoriteRankingsProvider`、`gameVotesProvider`、`nationalDayListProvider`（由 `rankingsProvider` 共享一个工作区参与者），与 `publicSyncProvider` 单向联动。 | 保持私人失败不污染公开排行、游客可看公开汇总的边界 |
| `lib/features/games/state/gallery_selections_provider.dart` | `app_controller/gallery.dart`（35L） | 按游戏保存图集选中项，随 `activeAccountScopeProvider` 隔离。 | — |
| `lib/app/state/browse_session_provider.dart` | `app_controller.dart` 中 `browseSession` | 仅内存保存的当前浏览筛选、排序与滚动锚点，监听 `activeAccountScopeProvider` 自动重置。 | — |

#### Phase 2 回归记录

```powershell
flutter test --no-pub test/workspace_lifecycle_coordinator_test.dart test/identity_scope_storage_test.dart test/account_personal_refresh_test.dart test/account_service_test.dart test/account_screen_test.dart test/account_menu_test.dart test/saved_login_store_test.dart test/game_ranking_test.dart test/game_vote_service_test.dart test/game_vote_refresh_test.dart test/national_day_ranking_test.dart test/daily_game_recommender_test.dart test/personal_game_recommender_test.dart test/desktop_account_navigation_test.dart test/catalog_availability_test.dart
```

57 个变更的 Dart 文件格式检查通过，`flutter analyze --no-pub` 无问题。专项 183/183 通过，全量 `flutter test --no-pub` 938/938 通过。[账号与回刷测试](../test/account_personal_refresh_test.dart) 覆盖昵称写入未完成时同账号换库、浏览会话和排行对象重建。[每日推荐测试](../test/daily_game_recommender_test.dart) 覆盖重复读取零写入、跨日、目录暂时为空、切换失败隐藏旧数据和写失败阻止安装。测试使用本地数据库与模拟服务，未连接真实 NAS 或构建平台产物。

---

<a id="phase-3"></a>
### Phase 3  公开目录、资料库与资源服务（已完成）

2026-12-14 从 `17b4714` 继续。下一步为 [Phase 4](#phase-4)。下列迁出源均指原 `lib/app/state/app_controller/` 下的文件。

| 当前实现 | 迁出源 | 职责 |
| --- | --- | --- |
| [library_source_provider.dart](../lib/features/library/state/library_source_provider.dart) | 应用入口与控制器中的服务地址和资源配置 | `remoteAssetServiceProvider` 按 `serviceConnectionProvider` 的 origin 创建匿名传输并负责释放。`librarySourceProvider` 提供对应资源入口。 |
| [catalog_provider.dart](../lib/features/games/state/catalog_provider.dart) | `catalog.dart`、`documents.dart` 和控制器中的游戏列表与选中项 | `catalogProvider` 恢复快照、合并同语言同版本的请求、取消旧请求、保留失败前的可用目录。`selectedGameIdProvider` 与 `selectedGameProvider` 单独管理选中项。 |
| [library_resources_provider.dart](../lib/features/library/state/library_resources_provider.dart) | `library.dart` 和 `documents.dart` | `libraryResourcesProvider` 从目录元数据生成本地化资料索引，管理封面预热、路径缓存和桌面下载。索引刷新不下载正文。 |
| [library_updates_provider.dart](../lib/features/library/state/library_updates_provider.dart) | `library_updates.dart` | `libraryUpdatesProvider` 合并快速与完整检查，保留检查期间到达的更高版本，等待实际目录版本达到发布水位才确认。弹窗抑制可嵌套，释放可重复调用。 |
| [document_resolver_provider.dart](../lib/features/library/state/document_resolver_provider.dart) | `documents.dart`、`library.dart` | `documentResolverProvider` 负责规则书和 FAQ 候选排序、按需缓存、字节与文本读取、格式解析。阅读器继续负责显示和定位。 |
| [service_connectivity_provider.dart](../lib/features/library/state/service_connectivity_provider.dart) | `service_status.dart` | `serviceConnectivityProvider` 负责资源连通性、版本探测与综合刷新。旧请求忽略取消信号时，换源也能结束等待。AI 错误与引用文案留在 `assistant_errors.dart`，随 Phase 4 处理。 |

- **服务与账号边界**　同一服务内登录、退出和换库保留公开目录。换源时重建目录、索引与状态，丢弃旧地址或旧内容版本的迟到结果。应用入口按地址变化启动资源检查，`publicSyncProvider` 直接向资料更新模块传递发布水位。
- **页面和过渡接线**　目录提示、资料检查、桌面资料列表与封面已改用 Riverpod 订阅。旧页面仍可通过 `AppController` 获取各域的 Provider 引用。它还负责衔接每日推荐、活动记录与会话元数据，异步任务开始时固定活动和会话回调的账号代际。Phase 4 迁移会话时接管 `catalogReloadedProvider` 回调，Phase 5 清退旧壳。
- **回归修复**　桌面登录测试加载完整推荐后，窄卡片的时长字段出现溢出。时长现按剩余宽度缩放，保留完整文字。

#### Phase 3 回归记录

```powershell
flutter test --no-pub test/catalog_availability_test.dart test/public_library_service_test.dart test/library_update_flow_test.dart test/remote_library_update_test.dart test/desktop_library_download_test.dart test/desktop_library_index_test.dart test/public_release_monitor_test.dart test/pdf_first_open_test.dart test/document_failure_view_test.dart test/cancellable_asset_bytes_test.dart test/desktop_account_navigation_test.dart test/daily_game_recommender_test.dart test/settings_transfer_test.dart
```

69 个变更的 Dart 文件格式检查通过，`flutter analyze --no-pub` 无问题。专项 105/105 通过，全量 `flutter test --no-pub` 943/943 通过。桌面退出测试仍有两条 `local save incomplete during service disposal` 日志，Phase 2 的全量日志也有同样记录，Phase 4 迁移会话时应复查。

[资料更新回归](../test/library_update_flow_test.dart) 新增同源切号、旧源更新确认、迟到的文档和封面路径、取消受阻的目录与连通性探测、传输更换与弹窗嵌套释放五项测试。使用本地缓存和模拟服务，未连接真实 NAS 或构建平台产物。

---

<a id="phase-4"></a>
### Phase 4：AI 助手域深度拆解（最复杂核心，最后攻坚）

**目标**：拆解剩余 AI 与会话代码（`assistant.dart`、`conversations.dart`、`assistant_run.dart`、`assistant_generation.dart`、`assistant_errors.dart`、`assistant_session_controller.dart`），同时**严格保持流式性能、并发多会话生成、跨布局草稿/听写连续性和 Agent 工具写入确认机制零退化**。

| 目标模块 | 迁出源 | 核心 Provider 与职责 | 关键不变量 |
| --- | --- | --- | --- |
| `lib/features/assistant/state/conversations_provider.dart` | `app_controller/conversations.dart`（676L） | `conversationListProvider`（会话元数据列表、选中 ID、新建/删除、回答模式偏好）+ `conversationMessagesProvider.family(String id)`。内部持有 `BoardHistoryStorage` 与串行写队列，注册 `ScopedWorkParticipant`。 | 发模型前按真实 UTF-8 字节预算确认本机提交；同步回刷不得覆盖未提交会话；空白新会话草稿不入库 |
| `lib/features/assistant/state/ai_run_provider.dart` | `app_controller/assistant.dart`（发送/重试/停止）+ `assistant_run.dart` + `assistant_generation.dart` | `aiRunControllerProvider` + `aiRunStateProvider.family(String conversationId)`（`isSending`、`runId`、`runStatus`、`events`、`runExpanded`、取消令牌、Provider stream cleanup 跟踪）。注册 `ScopedWorkParticipant`（`updateBlockingReason` 阻断生成中装包；`abortTransientWork` 终止流并排空 cleanup）。 | 切会话后台继续生成；多会话可并发、单会话串行；失败保留 `_failureNotice` 与已确认引用 |
| `lib/features/assistant/state/streaming_reply_provider.dart` | `AppController.assistantContentChanges` + 40ms 合批缓冲 | **`streamingReplyProvider.family(String conversationId)`**（高频流式正文与尾块增量，保留 40ms 合批），仅由当前正在生成的 `MessageBubble` 订阅。 | 绝不通知 `conversationListProvider` 或应用外壳，保证历史消息与流式增量不重播 |
| `lib/features/assistant/state/voice_provider.dart` | `app_controller/assistant.dart`（听写/TTS）+ `_speechLevelNotifier` | `voiceControllerProvider`（听写启停、朗读状态 `spokenMessageId`、`playingVoice`、自动朗读仅限当前会话）+ **`speechLevelProvider`**（高频音频电平隔离）。注册 `ScopedWorkParticipant`（切号/更新前取消听写与 TTS）。 | 后台完成回答不自动朗读；手动改稿/切会话/退出页面停止听写并拒绝迟到回调 |
| `lib/features/assistant/state/assistant_session_provider.dart` | `lib/app/state/assistant_session_controller.dart`（191L） | 薄适配器，继续继承/包装 `app_ai_assistant` 的 `AssistantSessionState`（草稿、选区、阅读锚点、听写插入、搜索高亮），通过 `Ref` 调用上述细粒度 Provider。 | **不修改 `app-foundation` 公共包**；宽窄屏与空间影院切换保持同一草稿和阅读位置 |
| `lib/features/assistant/services/app_agent_tools.dart` | 现直接吃 `AppController` + `AccountService` | 重构为接收窄接口 `AppAgentToolContext`（由 Riverpod Provider 装配，按 `Ref` 读取 `catalog`、`favorites`、`rankings`、`comments`、`aiRun`、`authSession`）。 | 保留删评二次确认、作用域与 `isCurrentAgentRun` 鉴权、72 KiB 证据包上限 |
| `lib/ui/shared/assistant/assistant_workspace.dart` | 现为 `mixin on State<T>` 强依赖 `AppController` | 升级为面向 `ConsumerState<T>` 的 mixin（或读取细粒度 Provider），移除 `AppController` 依赖。 | 保留四套输入栏皮肤与两套界面氛围共用同一输入框 |

#### Phase 4 必跑回归
```powershell
flutter test --no-pub test/conversation_drawer_test.dart test/assistant_scroll_follow_test.dart test/assistant_motion_test.dart test/assistant_draft_geometry_test.dart test/assistant_mode_test.dart test/mobile_assistant_interaction_test.dart test/ag_ui_conversation_test.dart test/ai_run_orchestrator_test.dart test/ai_run_activity_test.dart test/responses_rules_workflow_test.dart test/responses_context_window_test.dart test/board_game_ai_service_test.dart test/ai_error_presenter_test.dart test/message_bubble_test.dart
```
再跑全量 `flutter test --no-pub` 与 `flutter analyze`；必要时运行 `flutter test --no-pub test/probes/personal_sync_profile.dart` 核对本地投影开销无明显回退。

---

### Phase 5：清退旧壳与依赖透传 + 文档同步

**目标**：完成架构收口，实现“零单体控制器、零兼容双轨”。

1. **删除旧核心与桥接**：
   - 删除 `lib/app/state/app_controller.dart` 及 `lib/app/state/app_controller/` 剩余的 `part` 文件。
   - 删除 `lib/features/identity/services/account_service.dart` 与 `lib/ui/shared/account_scope.dart`。
   - 将根容器装配与释放职责从 `AppController` 迁至应用入口，保留统一重试策略及测试覆盖。
2. **清理 UI 构造函数透传**：
   - 将原 58 个 UI 文件中层层透传的 `required this.controller` 移除，页面与子组件改为 `ConsumerWidget` / `ConsumerStatefulWidget`，按需使用 `ref.watch(provider.select(...))` 精确订阅。
   - 清理 `lib/main.dart` 中残留的 `_handleControllerChange` / `_handleAccountChange` 手动差异比较逻辑，改为声明式 `ref.watch` / `ref.listen`。
3. **测试收口与文档更新**：
   - 将剩余直接构造 `AppController` 的测试迁到 `createTestProviderContainer` / `wrapWithTestProviderScope`。
   - 同步更新 [development-standards.md](development-standards.md#architecture) 中的代码归属表与 [system-architecture.md](system-architecture.md) 中的系统全景图。
4. **验收**：`flutter analyze` 0 issues、全量 `flutter test --no-pub` 全部通过，`rg -w 'AppController|AccountScope' lib test` 无旧类型引用，保留新类型 `ActiveAccountScope`。

---

### Phase 6：基于新架构接入“共享配对通道 + 电视投屏/遥控 + 账号能力扩展”

**目标**：在干净的 Riverpod 边界上，按模块化方式重整并接回 `codex/android-tv`（`bf46c61`）的能力，并支持后续账号扩展。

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

---

<a id="handoff-guide"></a>
## 5. 给接手 AI 的执行规范与高危坑位速查

### 5.1 接手后第一时间要做的 4 件事

1. 先读 [development-standards.md](development-standards.md)（特别是 §1、§2、§6、§7、§11、§12）与本文件。
2. 检查 `git status --short --branch` 和 `git log -1 --oneline`，核对 `refactor/riverpod-architecture` 上的 [Phase 3 实施记录](#phase-3)，保护后续未提交工作。
3. 通读 [lib/app/state/workspace_lifecycle.dart](../lib/app/state/workspace_lifecycle.dart) 和 [test/workspace_lifecycle_coordinator_test.dart](../test/workspace_lifecycle_coordinator_test.dart)，确保新迁出的每个个人域都按 `ScopedWorkParticipant` 注册并清理（`ref.onDispose(coordinator.registerParticipant(...))`）。
4. 涉及 Phase 6 电视/配对移植前，先用只读命令核对 `codex/android-tv` 的最新协议与测试：
   ```powershell
   git show codex/android-tv:docs/protocols/tv-lan-v1.md
   $mb = git merge-base develop codex/android-tv
   git diff "$mb..codex/android-tv" --stat
   ```

### 5.2 高危坑位速查表

| 坑位 | 表现 / 风险 | 正确做法 |
| --- | --- | --- |
| **Riverpod 3 `Override` 导入路径** | `flutter_riverpod.dart` 主入口在 3.3.0 中不直接导出 `Override` / `KeepAliveLink` | 从 `package:flutter_riverpod/misc.dart` 导入 `Override`、`KeepAliveLink` 等类型 |
| **Riverpod 3 隐式自动重试** | 失败的异步 Provider 默认启动指数退避重试定时器，导致 `flutter_test` 报 `A Timer is still pending` 或认证失败无限重试 | 始终使用 `createAppProviderContainer` / `createTestProviderContainer` / `wrapWithTestProviderScope`（已设 `disableImplicitProviderRetry`） |
| **`dailyRecommendedGames` 隐藏写副作用** | 原代码在 `build()` 读取的 getter 中修改 `_dailyRecommendationHistory` 并排队写盘 | Phase 2 已改为显式生成。Phase 3 在有效目录发布后调用 `generate()`，不要在读取或页面构建时触发写盘 |
| **PowerSync 回刷与本地写竞态** | 迟到的快照覆盖新编辑，或旧读取提前推进基线 | 按 [Phase 0.5 契约](#phase-05) 在入队前复核 `canMutate(epoch)`。后台调用 `reloadIfIdle(hint: hint)`，只在返回的同步闭包内提交快照与基线 |
| **切换账号期间误触发新 Provider 重建** | 若下游监听 `workspaceLifecycleProvider` 整体而非 `activeAccountScopeProvider`，则 `switching`/`reloading` 阶段就会反复重建销毁 | 下游个人域只 `ref.watch(activeAccountScopeProvider)`；需要判断禁用写入的 UI 或动作才单独读取 `workspaceMutationsBlockedProvider` |
| **Windows/Android `flutter pub get` 副作用** | 离线/在线 `pub get` 可能改动 `android/.../GeneratedPluginRegistrant.java`（加入 dev 依赖 `integration_test`） | 每次改 `pubspec.yaml` 后检查 `git status`，勿将无关生成的 Android 文件混入提交 |
