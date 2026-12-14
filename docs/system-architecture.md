# 桌游导师系统架构

[返回 README](../README.md) · [系统全景](#system) · [跨应用分工](assistant-ag-ui.md#shared-agent) · [助手现状](#assistant-current) · [交互与验收](#assistant-target)

更新于 2026-12-14。三张图分别展示系统全景、助手状态归属和发送与重试流程。Web 构建与部署流程另见 [Web 交付说明](web-ghcr.md)。

<a id="system"></a>
## 1. 当前系统全景

[main.dart](../lib/main.dart) 调用 [createWorkspace](../lib/app/state/app_bootstrap.dart) 创建根容器，通过 [bindAccount](../lib/features/identity/state/account_runtime.dart) 接入账号。桌面、手机和空间影院在同一个 `UncontrolledProviderScope` 内读取业务状态。[应用根组件](../lib/app/board_game_agent_app.dart) 等待工作区排空后释放容器。

```mermaid
flowchart TD
    Entry["main.dart"] --> Root["ProviderContainer · 应用根作用域"]
    Root --> Startup["AppBootstrap · 启动、恢复与关闭"]
    Root --> UI["Flutter 界面 · 桌面 / 手机 / 空间影院"]
    UI --> Library["游戏目录与资料 Provider"]
    UI --> Personal["账号、个人数据和同步 Provider"]
    UI --> Assistant["会话、生成与语音 Provider"]
    Personal --> Lifecycle["WorkspaceLifecycleCoordinator · 切换和回刷"]
    Lifecycle -->|取消任务、排空写入、激活新账号| Assistant
    Assistant --> AI["BoardGameAiService · 规则问答"]
    Library --> Catalog["公开目录 API 与资源缓存"]
    Personal --> Store["登录用户的 PowerSync 本机库"]
    Store --> Sync["应用 API 上传与 PowerSync 同步"]
    AI -->|需要规则依据| Library
    AI -->|账号模型| Domain["AgUiConversation · 桌游工具与规则证据"]
    Domain --> Runner["app_ai_assistant · AgUiToolRunner"]
    Runner --> Client["AgUiClient · HTTP 与 SSE"]
    Client --> Auth["AccountAiHttpClient · 账号和路由校验"]
    Auth --> Services["app_ai_assistant_services · 授权转发"]
    Services --> Agent["Loomex · AG-UI"]
    AI -->|自带密钥| Access["app_ai_assistant · model_access.dart"]
    Access -->|Chat Completions / Responses| Provider["用户配置的模型服务"]
```

| 要了解的问题 | 从哪里看 |
| --- | --- |
| 桌游列表和规则书从哪里来？ | [目录恢复](../lib/features/games/state/catalog_provider.dart) 读取已发布目录，[RemoteAssetService](../lib/features/library/services/remote_asset_service.dart) 按需读取和校验资源。游客也能浏览[公开资料](catalog-client.md)。 |
| 会话保存在哪里？ | [ConversationStore](../lib/features/assistant/services/conversation_store.dart) 将游客会话保存在本机文件或浏览器存储中。登录后通过 [BoardPersonalStore](../lib/features/identity/services/board_personal_store.dart) 读写个人库。本机提交与远端同步分开进行。 |
| 模型请求走哪条路？ | [BoardGameAiService](../lib/features/assistant/services/board_game_ai_service.dart) 根据回答模式、资料和模型配置选择路径。账号模型走 [AG-UI](assistant-ag-ui.md)，自带密钥的请求在 Web 上经[同源代理](web-ai.md)转发，原生端使用应用 HTTP 客户端。 |

<a id="assistant-current"></a>
## 2. 宽窄屏怎样共享当前会话？

本节的 `AssistantWorkspace` 是桌游应用内的界面逻辑。小车使用的同名类来自公共包。两端共用协议层、会话交互状态和聊天界面组件。桌游控制器继承公共包的 `AssistantSessionState`，小车的公共工作区持有这个类的实例。两端还共用[可选服务](assistant-ag-ui.md#shared-services)，保留自己的数据库和业务规则。详见[阶段 2 的边界和验收](assistant-ag-ui.md#session-state)。

[assistantSessionProvider](../lib/features/assistant/state/assistant_session_provider.dart) 管理 `AssistantSessionController`，与 [BrowseSession](../lib/app/state/browse_session.dart) 分开保存聊天和浏览状态。桌面、空间影院和手机通过 [ensureAssistantSession](../lib/features/assistant/state/conversations_provider.dart) 确保当前会话可用。没有可用会话时，助手在账号切换完成后创建未保存的通用草稿。切换宽窄屏、返回首页或浏览其他桌游时，原会话和生成任务继续存在。桌游会话按绑定的游戏回答，通用会话开启“参考当前桌游资料”后，下一轮提问才使用新浏览的桌游。切换或新建会话后，原会话在应用内继续生成。不同会话可以同时提问，同一会话一次只生成一条回复。每次请求按发出时的会话 ID 保存回答，只有当前选中的会话可以触发自动朗读。退出应用或切换账号会终止仍在运行的请求。

```mermaid
flowchart TD
    Wide["DesktopAssistantPane · 宽屏"] --> Binding["AssistantWorkspace · 共用页面逻辑"]
    Narrow["AssistantChatScreen · 窄屏"] --> Binding
    Wide --> UI["app_ai_assistant · 聊天布局、气泡、输入框、历史列表"]
    Narrow --> UI
    CarPage["小车 · AssistantPage"] --> UI
    CarPage --> Car
    Binding -->|输入与操作| Session["AssistantSessionController · 桌游适配"]
    Session -->|继承| Shared["app_ai_assistant · AssistantSessionState<br/>草稿、选区、阅读位置、听写与搜索"]
    Car["小车 · 公共 AssistantWorkspace"] -->|持有| Shared
    History["会话历史 / 通知定位"] --> Session
    Binding -->|订阅| HistoryState["conversationListProvider · 历史与选择"]
    HistoryState -->|同步选择| Session
    Session -->|会话操作| HistoryState
    Session -->|发送、重试、取消| Runs["aiRunControllerProvider · 生成任务"]
    Runs --> Catalog["AssistantModelCatalog · 模型列表"]
    Runs -->|提交消息| HistoryState
    HistoryState --> HistoryStore["BoardHistoryStorage · 会话增量和本机快照"]
    HistoryStore --> Save["ConversationStore · 个人库或游客存储"]
    Runs --> AI["BoardGameAiService · 流式回答"]
```

- **切换布局**。[普通 Web 外壳](../lib/main.dart) 根据[宽、高和宽高比](../lib/ui/desktop/desktop_responsive.dart)切换桌面与手机首页。[空间影院](../lib/ui/shared/spatial/spatial_business_pages.dart) 在 760 逻辑像素处切换助手组件。两处都由用户主动选择会话，页面初始化不会强制打开全局助手。
- **输入草稿**。[宽屏](../lib/ui/desktop/assistant/assistant_pane.dart)和[窄屏](../lib/ui/mobile/assistant_chat_screen.dart)通过 [AssistantWorkspace](../lib/ui/shared/assistant/assistant_workspace.dart) 共享页面逻辑。输入时即时记录文字、光标和选区，页面单独持有输入框、滚动控制器和焦点。输入法的组词状态只在当前输入框有效。
- **阅读历史**。上滑后记录可见消息 ID 和消息内的相对位置。恢复时先按原像素偏移跳转，再按消息重新定位。找不到原消息时保留偏移作为回退。原本在底部的会话继续跟随新内容。
- **数据边界**。草稿和阅读位置只保存在内存，刷新网页或重启应用后不会恢复。同账号同步保留尚未发送的会话，删除会话或切换账号时清理对应临时状态。账号排空屏障与 PowerSync 写入队列保持原有职责。

### 聊天界面由谁维护

桌游的桌面、手机和空间影院共用公共包的聊天主体。小车通过默认页面接入这些组件。修改消息操作、输入法处理、历史列表或停靠断点时，先查[公共组件与宿主的分工](assistant-ag-ui.md#shared-ui)。桌游专有的规则引用、PDF 跳页、游戏分组和皮肤仍在应用内维护。

### 模型、语音和历史记录由谁维护

[AssistantModelCatalog](../lib/features/assistant/state/assistant_model_catalog.dart) 负责桌游模型列表、过滤与错误状态。[BoardHistoryStorage](../lib/features/assistant/services/board_history_storage.dart) 将会话变更交给原有存储，切换账号后使用新的实例。桌游和小车从 `app_ai_assistant_services` 复用模型请求去重、语音、账号请求转发和历史增量接口。具体分工与复验方法见[阶段 4](assistant-ag-ui.md#shared-services)。

两端的消息滚动、阅读锚点和搜索定位由公共 `AssistantScrollFollowController` 处理，顶栏、录音条、回答设置与会话内搜索由公共 `AssistantHeaderTitle`、`AssistantRecordingBanner`、`showAssistantContextMenu` 和 `showAssistantMessageSearchDialog` 提供。桌游与公共模型客户端通过 `app_core/http_client.dart` 创建默认 HTTP 客户端。各应用保留的业务差异和本地包路径检查见[阶段 5](assistant-ag-ui.md#cleanup)。

### 一条问题如何变成回答

1. [共用输入栏](../lib/ui/shared/assistant/assistant_presentation.dart) 经共用工作区调用 `AssistantSessionController.submit`。控制器检查当前会话是否正在提交，再由[业务层](../lib/features/assistant/state/ai_run_provider.dart)校验模型和消息，等待[本机提交](../lib/features/assistant/state/conversations_provider.dart)成功后才启动回答。
2. 模型返回的文字按会话 [每 40 ms 合批](../lib/features/assistant/state/streaming_reply_provider.dart)，消息气泡独立订阅正文。[MessageBubble](../lib/ui/shared/assistant/message_bubble.dart) 将桌游消息交给公共 `AssistantMessageBubble`，由 `AssistantMarkdown` 渲染正文，复用已完成的段落，生成结束后统一渲染全文。
3. 手动朗读或开启自动语音回复时，[TtsService](../lib/features/assistant/services/tts_service.dart) 将语言和消息传给公共语音服务。公共包的 `AssistantSpeechText` 从 Markdown 语法树提取可读文本，保留消息原文。

<a id="assistant-target"></a>
## 3. 助手交互与验收

**重试前先校验**。原先重试会先删除问题和失败提示，模型不可用时可能丢掉两条消息。现在发送和重试共用校验逻辑。

```mermaid
flowchart TD
    Send["发送草稿"] --> Gate["检查会话、账号和进行中的请求"]
    Retry["重试失败或中断的回答"] --> Gate
    Gate --> Validate["校验模型、重试目标与消息内容"]
    Validate -->|未通过| Keep["保留原消息与重试入口<br/>普通发送恢复未被改写的草稿"]
    Validate -->|通过| Commit["更新内存消息并提交本机存储"]
    Commit -->|保存失败| Failed["显示可重试的失败提示"]
    Commit -->|保存成功且未取消| Run["开始模型请求并接收流式回答"]
```

| 场景 | 责任与行为 |
| --- | --- |
| 输入动作 | `AssistantComposerActionSpec` 判定发送、停止与听写动作，`AssistantInputState` 负责长文编辑。桌面独立麦克风和手机单按钮共用这套规则。 |
| 规则依据 | [规则面板](../lib/ui/desktop/assistant/rule_sources_panel.dart)复用公共 `AssistantReferenceFrame` 和 `AssistantCitationLink`，宿主负责游戏资料、文档打开和 PDF 定位。 |
| 提交与取消 | [生成状态](../lib/features/assistant/state/assistant_generation.dart)记录首个停止原因。手动停止已发出的请求时，保留部分正文或显示可重试提示。发送后可输入下一条，旧请求失败时不会覆盖新草稿。重试成功复用配对问题的 ID，保留输入栏中尚未发送的内容。 |
| 模型选择 | [桌游适配器](../lib/ui/shared/assistant/model_selector.dart)将账号服务、自带密钥预设及支持的模型能力传给公共 `AssistantModelMenu`。服务保存和请求配置仍由宿主管理。 |
| 会话操作 | [历史抽屉和桌面侧栏](../lib/ui/shared/assistant/conversation_drawer.dart)共用公共 `AssistantHistoryView`，通过桌游会话控制器操作会话。删除确认仍由界面展示，保存失败保留会话。侧栏用进度圈、抽屉用“生成中”标识运行中的会话。手动停止只影响当前会话。 |
| 听写 | 识别结果替换原选区。宽窄屏交接时沿用同一次听写，手动编辑、切换会话或退出助手后，旧结果失效。切账号仍由[工作区协调器](../lib/app/state/workspace_lifecycle.dart)排空语音与写入任务。 |
| 查找与通知 | [桌面](../lib/ui/desktop/workspace.dart)和[空间影院](../lib/ui/shared/spatial/spatial_workspace.dart)直接向会话控制器传递目标消息 ID。当前布局负责滚动，定位成功后高亮 3 秒。旧定位回调无法清除更新的高亮。 |
| 皮肤 | 壁炉、霜雪、晴空与阿马尔菲海岸复用同一个输入框。皮肤只消费焦点、动画信号等呈现信息，不持有草稿或输入控制器。 |

### 如何验证改造

[会话切换测试](../test/conversation_drawer_test.dart)覆盖普通布局和空间影院反复跨断点、生成中保留草稿与反向选区，以及并发时独立停止、保存和朗读。[滚动测试](../test/assistant_scroll_follow_test.dart)覆盖宽窄屏互换后的阅读位置与跟随状态。[账号测试](../test/identity_scope_storage_test.dart)覆盖同账号刷新和跨账号隔离。

第二阶段新增[重试与并发操作测试](../test/identity_scope_storage_test.dart)、[跨布局听写测试](../test/mobile_assistant_interaction_test.dart)、[四套皮肤共用输入框测试](../test/skin_shop_test.dart)和[长列表定位测试](../test/desktop/desktop_assistant_design_test_cases.dart)。可在编辑草稿时切换皮肤，检查选区和焦点，也可在已有下一条草稿时重试失败的回答。

第三阶段增加两组 Flutter 组件测试。运行 `flutter test --no-pub test/conversation_drawer_test.dart` 可复查。

- [流式回答与布局切换](../test/assistant/assistant_session_flow_cases.dart)在普通布局和空间影院中模拟模型逐段返回回答。先缩窄窗口，从抽屉切到全局会话，再放宽窗口，从侧栏返回桌游会话。测试检查两份草稿、光标和反向选区，确认切走前后的流式内容连续，再手动停止、跨布局重试和取消。
- [无障碍测试](../test/assistant/assistant_accessibility_cases.dart)覆盖空会话和历史消息、默认和 1.5 倍字号。用 `meetsGuideline` 检查操作标签和点击区域。手机按 Android 48、iOS 44 逻辑像素检查，桌面紧凑控件按 32 逻辑像素检查。另在 320 逻辑像素宽的窗口检查生成、取消与重试操作。
- 两种字号都按关键文字和背景的实际配色检查至少 4.5:1 的对比度。小号中文的抗锯齿边缘可能干扰 Flutter 的取色判断，因此只在 1.5 倍字号下额外运行 `textContrastGuideline`。这些检查不替代真机读屏验收。

手动体验时，先在桌游专属会话发起提问，生成中输入第二个问题并选中几个字。反复缩放窗口，检查会话、选区和回答是否延续。再上滑阅读旧消息并切换布局，确认新回答不会把阅读位置拉到底部。
