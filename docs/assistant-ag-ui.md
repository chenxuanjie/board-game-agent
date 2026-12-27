# 账号 Loomex 与 Flutter AG-UI

账号 Loomex 从正式客户端入口直接使用 AG-UI。原生端连接已登录的账号服务，Web 通过同源 `/api/` 转发。默认使用 GPT‑6.1 Sol Low。用户选择的模型与档位随新用户轮提交，由后端校验，续接工具时沿用同轮设置。

- Flutter 使用现有聊天界面，导航、目录、收藏、投票和评论沿用业务服务及同步队列。明确可验证的收藏、投票和评论指令直接执行。发布评论需要用户明确给出正文。删除评论会确认。
- 新运行按应用会话生成稳定的线程键。API 重启后，配置 PostgreSQL 的后台能恢复已提交的状态。客户端可用原消息 ID 查询等待中断或已完成结果。断线重试提交已保存的回执。用户显式停止会丢弃当前运行，显式清空会更换线程版本。
- 每条线程最多 32 个用户轮次，单个用户轮允许 8 次工具恢复。空闲回收或达到轮次上限后，Flutter 可用最近的有界聊天历史继续。工具调用和结果成对进入模型上下文。
- 账号 Loomex 模型发现使用 `GET /ai/agent/models`。旧 `/ai/loomex/v1/*` 路径统一退役。需要配套更新 FastAPI 与 Flutter。BYOK 仍用用户配置的服务。
- 账号服务按会话传递三档来源模式、当前桌游和已保存的扩展。检索工具只提供候选，客户端核对 `finalize_rule_evidence` 的证据 ID、内容和发布版本后保存引用。历史引用按发布版本、资源 ID 和文件摘要获取，PDF 打开指定页，BGG 使用具体发言链接。
- 扩展选择按账号、会话线程和基础版保存在设备上。仅由用户通过界面修改，未选择时只查基础版。规则工具使用该轮已选范围，模型不可添加、临时查询或排除扩展。自定义服务保留普通聊天，已绑定游戏的新版规则查询引导切换账号服务。
- M3 的验收范围和剩余问题见 [隔离评测记录](m3-rule-evaluation.md)。

SSE 解析通过公共助手的 `AgUiClient` 调用锁定的 `openai_dart`，中断和恢复使用当前 AG-UI Python 适配器的 `resume[]`、`RUN_FINISHED.outcome`。升级时复验 SSE 收尾、工具标识关联、取消和恢复。NAS 登录、代理 SSE 和容器重启属于现场验证。

<a id="shared-agent"></a>
## 公共助手里程碑二 · 阶段 0 至 5

[返回系统架构](system-architecture.md#system)

### 阶段 0 · 迁移前的差异与保留项

2026-12-12 本地基线为桌游 `e45329c`、小车 `0429156`、公共仓库 `5c7489e`。定向复测覆盖桌游 AG-UI 与回答服务 29 项、小车助手页面 2 项、公共会话 5 项。另补了外部运行 ID、未登记调用和重复调用三种拒绝场景，先在原实现验证通过。小车已有的设置页和组件测试工作区修改未纳入迁移。

| 能力 | 原有差异 | 本次归属与后续边界 |
| --- | --- | --- |
| 账号模型 | 桌游自行 POST、解析流和恢复中断，小车经公共客户端查询远程运行 | 阶段 1 共用传输与事件校验。保留两种后台请求格式和恢复策略 |
| 自定义模型 | 桌游走 Responses 规则工作流，小车把 Chat Completions 转为 AG-UI 事件 | 公共包负责请求大小估算与事件转换。应用保留端点、预算上限、模型策略、提示词和资料选择 |
| 工具 | 桌游提供规则证据、排行、收藏、投票与评论，小车未启用相同的客户端工具 | 公共包负责工具登记、关联、去重、超时和回执。授权、二次确认与具体操作仍在桌游 |
| 会话与交互 | 桌游 `AssistantSessionController` 和页面混入，小车公共 `AssistantConversation` 与 `AssistantWorkspace` | 阶段 2 已共用独立草稿、反向选区、阅读位置、生成中切换、重试、听写和搜索。保留账号清理顺序 |
| 聊天界面 | 桌游宽窄屏与空间影院共用 Markdown，小车使用公共 `AssistantPage` | [阶段 3](#shared-ui) 共用气泡、输入框、历史列表和聊天布局。保留四套皮肤、规则依据侧栏、弹层、PDF 跳页、字体缩放和减少动画 |
| 服务与数据 | 桌游本地会话库、个人库、模型设置和语音，小车使用公共服务及宿主适配 | [阶段 4](#shared-services) 通过适配器接入公共语音、账号请求、模型刷新和历史增量接口。保留游客与账号隔离、存储键、数据库、PowerSync 队列和账号排空屏障 |
| 最终清理 | 各应用仍有自身的界面和服务 | [阶段 5](#cleanup) 移除重复的滚动控制、菜单定位、朗读转换包装和默认 HTTP 客户端，增加本地依赖检查 |

### 阶段 1 · 从请求到恢复

1. 桌游 [AgUiConversation](../lib/features/assistant/services/ag_ui_conversation.dart) 将桌游会话映射为稳定的线程 ID，按回答模式声明允许的工具。[小车与桌游共用的入口](#protocol-entry)检查响应类型、接收超时、4 MiB 流量上限、运行与线程标识及终止事件。
2. 桌游客户端工具只在运行明确中断时执行。公共 `AgUiToolRunner` 要求本轮已登记的调用 ID、允许的工具名和未消费的中断 ID。公共 `AgentToolDispatcher` 负责参数校验、执行时授权和同一运行内的调用去重。[桌游工具绑定](../lib/app/app_agent_tools.dart)提供业务回调，规则检索、证据和写入确认留在应用。
3. 工具完成后先写入原有的 `board_agent_receipt.<线程哈希>`，再发布工具完成事件并发送 `resume`。恢复时按消息与中断匹配回执，缺少匹配回执则回复取消。已完成的回答直接恢复。外部写入与本地回执保存不在同一事务内，不能仅凭客户端保证跨崩溃的严格一次执行。
4. 小车账号使用原有的 `AgUiRunControl` 查询运行并恢复文本。自定义服务用公共 `chatCompletionsAsAgUi` 转换事件，只向模型发送提示词和聊天内容。小车凭据、账号与设备上下文由应用管理。

<a id="protocol-entry"></a>
公共入口为 `package:app_ai_assistant/logic.dart` 的 `AgUiClient`、`AgUiToolRunner`、`AgentToolDispatcher` 和 `chatCompletionsAsAgUi`。Responses 请求预算估算从 `model_access.dart` 导入。桌游的[生成模块](../lib/features/assistant/state/ai_run_provider.dart) 不参与报文解析或回执处理。接线位于 [main.dart](../lib/main.dart)。

### 本地复验

- 桌游运行 `flutter test --no-pub test/ag_ui_conversation_test.dart test/board_game_ai_service_test.dart test/responses_rules_workflow_test.dart`。
- 公共助手包运行 `flutter test --no-pub test/ag_ui_tool_runner_test.dart test/assistant_remote_runs_test.dart test/assistant_conversation_test.dart`。
- 小车运行 `flutter test --no-pub test/custom_ai_service_test.dart test/station_assistant_test.dart`。
- 在各工程分别执行静态分析和全量测试。模拟 HTTP 只能验证本地协议和状态，真实账号、服务重启与设备仍需现场验证。

<a id="session-state"></a>
## 阶段 2 · 共用会话交互状态

`app_ai_assistant` 的 `AssistantSessionState` 按会话 ID 保存文字、选区和阅读位置。页面仅保留控件、焦点、滚动控制器和输入法组合状态。每次切换都会使旧听写和搜索结果失效。删除会话会移除对应视图状态，切换账号时重置整个状态集合。

| 操作 | 共用处理 | 应用保留的职责 |
| --- | --- | --- |
| 发送与重试 | 每会话独立防重入。普通发送被拒绝且期间没有编辑时恢复原草稿。重试不清除下一条草稿 | 桌游校验模型和消息归属，小车由公共会话记录失败提问并支持恢复 |
| 取消与切换 | 合并重复停止请求，采用新的选中会话与账号版本，丢弃过期回调 | 桌游和小车均支持切换后原会话继续生成。桌游仅自动朗读当前选中会话的回答 |
| 阅读与搜索 | `AssistantReadingAnchor` 按视口上方三分之一处的消息和相对位置定位，找不到锚点时使用像素偏移。高亮带有序号，旧的定位完成通知不会清掉新的高亮 | 页面处理布局、滚动动画和跳转按钮 |
| 听写 | 按原选区替换，手动改字或切换会话后忽略旧结果 | 宿主负责麦克风、平台权限和语音服务生命周期 |
| 历史恢复 | 视图状态与聊天内容分开管理 | 桌游草稿仅在内存。小车沿用原有草稿与偏移字段，另存可选的选区，旧记录无选区时光标放在末尾 |

桌游的[会话模块](../lib/features/assistant/state/conversations_provider.dart)负责选择同步、列表过滤排序、历史通知与消息匹配。[交互适配器](../lib/features/assistant/state/assistant_session_provider.dart)保留业务校验和语音服务接入。数据库、账号排空顺序及 PowerSync 写入队列未变。

复验时在两个会话中分别输入草稿，反向选中一段文字，缩窄窗口后切回来。再检查发送后输入新草稿、重试、生成中停止、上滑阅读和切换账号。自动化覆盖见公共包 `test/assistant_session_state_test.dart`、`test/assistant_page_interaction_test.dart` 与桌游[跨布局测试](../test/assistant/assistant_session_flow_cases.dart)。

<a id="shared-ui"></a>
## 阶段 3 · 共用聊天界面

小车继续使用公共包的 `AssistantPage`。桌游的宽屏、手机和空间影院分别从自己的页面接入同一批组件。宿主继续决定进入哪一个会话、如何执行操作和如何展示业务资料。

| 界面 | 公共包 `app_ai_assistant` | 桌游保留的部分 |
| --- | --- | --- |
| 消息 | `AssistantMessageBubble` 渲染 Markdown、时间和操作区，支持停止后的部分回答同时显示复制、朗读和重试。消息入场、搜索高亮和减少动画共用一套逻辑 | [消息适配](../lib/ui/shared/assistant/message_bubble.dart)决定哪些操作可用，提供来源徽标、证据和 PDF 定位回调 |
| 引用 | `AssistantReferenceFrame` 提供页头和加载态，`AssistantCitationLink` 校验并复制 HTTP(S) 链接 | [桌游规则面板](../lib/ui/desktop/assistant/rule_sources_panel.dart)负责打开网页和定位规则资料 |
| 输入 | `AssistantComposerActionSpec` 统一判断发送、停止和听写动作。`AssistantInputState` 管理焦点、输入法组词、回车发送、换行、高度和长文编辑器。编辑器确认时核对会话和原文 | [输入栏](../lib/ui/shared/assistant/assistant_presentation.dart)提供模型选择、听写入口、四套皮肤和游戏快捷提问。草稿仍属于会话 |
| 模型弹层 | `AssistantModelMenu` 处理搜索、服务选中提示、刷新和设置交互 | [模型适配](../lib/ui/shared/assistant/model_selector.dart)提供皮肤按钮、服务预设保护、模型范围、推理强度和服务等级 |
| 历史 | `AssistantHistoryView` 复用 `AssistantHistoryList` 和 `AssistantHistoryRow`，`showAssistantHistorySheet` 处理弹出动效。搜索匹配标题或组名，清空后恢复折叠状态 | [桌游历史适配](../lib/ui/shared/assistant/conversation_drawer.dart)在桌面按游戏和通用会话分组，在抽屉按日期分组，负责切换、确认删除和保存 |
| 布局 | `AssistantChatBody` 将标题、滚动消息区和底部输入区分开。桌面布局达到 980 逻辑像素可停靠历史栏，达到 1280 可停靠资料栏。收起历史栏时保留搜索内容并移除键盘焦点 | 桌游决定何时进入宽屏模式，管理规则依据侧栏、浮层、空间影院背景和返回焦点。配色与语言由[宿主适配](../lib/ui/shared/assistant/assistant_theme.dart)提供 |

复验时先在宽屏搜索游戏名，收起再打开历史栏，然后清空搜索。切换到窄屏，检查快捷提问、输入法换行、停止生成后的操作和来源跳页。公共组件的边界用例见 `app_ai_assistant/test/assistant_shared_ui_test.dart`。桌游回归覆盖[会话菜单](../test/conversation_drawer_test.dart)、[滚动跟随](../test/assistant_scroll_follow_test.dart)与[皮肤切换](../test/skin_shop_test.dart)。

<a id="shared-services"></a>
## 阶段 4 · 共用可选服务

桌游和小车在本地都直接依赖 `app_ai_assistant_services`。该包提供平台调用和数据接口。各应用仍决定使用哪个账号、存储位置、模型策略和数据库表。

| 能力 | 公共服务 | 应用差异 |
| --- | --- | --- |
| 听写 | `AssistantSpeechInput` 绑定系统回调、选择匹配语言、限制识别和停止时间 | 桌游保留音量反馈与选区写入，小车继续接收部分识别结果，停止时等待最终文本 |
| 朗读 | `AssistantSpeechText` 解析 Markdown 语法树。`AssistantSpeechOutput` 处理语言、播放、停止及异常 | 桌游沿用语速与 Android 音频设置，小车保留再次点击停止。Windows 原生朗读继续禁用 |
| 账号网络 | `sendAssistantAccountRequest` 限制请求大小、过滤请求头、禁止跟随重定向并在读取响应时检查账号 | [桌游适配器](../lib/features/assistant/services/account_ai_http_client.dart)保留模型发现、续期、取消及 512 KiB 限制。小车使用 `AssistantAccountTransport` 的 128 KiB 限制与远程运行控制。自带密钥走独立客户端 |
| 模型列表 | `AssistantModelLoader` 合并同一来源的并发刷新。切换来源后旧结果失效 | [桌游模型目录](../lib/features/assistant/state/assistant_model_catalog.dart)保留允许的模型范围和连接错误提示。小车保留账号返回的生成选项 |
| 历史与同步 | `AssistantHistoryStorage` 约定读取和提交，`AssistantHistoryBatch` 捕获更新和显式删除。批次未包含的会话保持原样 | [桌游存储适配器](../lib/features/assistant/services/board_history_storage.dart)沿用游客 v4 文件或浏览器键及登录后的个人库。小车沿用逐会话缓存、待同步标记和独立 PowerSync 表 |

账号切换仍按[工作区协调流程](../lib/app/state/workspace_lifecycle.dart)排空写入和语音操作，再切换存储实例。桌游的本机快照仅在写入成功后更新编码缓存。小车读取同步数据时会先叠加尚未提交的本地编辑和删除。两个应用均由 PowerSync 管理网络上传，未增加上传队列或迁移历史数据。

本地复验覆盖[账号与模型切换、保存失败及草稿选择](../test/assistant_service_adapters_test.dart)、[账号排空](../test/identity_scope_storage_test.dart)和[朗读内容](../test/markdown_sanitizer_test.dart)。公共服务测试另覆盖播放中止、请求头过滤、账号变化后丢弃响应以及同步变更。真实麦克风、扬声器和跨设备同步仍需现场验证。

<a id="cleanup"></a>
## 阶段 5 · 删除重复实现并检查依赖

[系统架构图](system-architecture.md#assistant-current)展示桌游的三处入口。小车使用公共默认页面，桌游通过[工作区](../lib/ui/shared/assistant/assistant_workspace.dart)接入相同的交互能力。

| 功能 | 统一维护位置 | 宿主保留 |
| --- | --- | --- |
| 流式跟随、阅读锚点、未读标记和搜索跳转 | `app_ai_assistant` 的 `AssistantScrollFollowController` | 页面传入滚动控制器、消息键和当前会话。切换会话后，旧定位任务失效 |
| 回答设置与过渡动画 | `app_ai_assistant` 的 `showAssistantContextMenu` 负责保存锁、失败反馈与重试交互，公共动画组件负责过渡 | [桌游菜单](../lib/ui/shared/assistant/assistant_context_menu.dart)处理知识库可用性、当前桌游资料开关和保存回调 |
| 朗读文本 | `app_ai_assistant_services` 的 `AssistantSpeechText` | 应用决定朗读时机、语言和平台限制 |
| 默认 HTTP 客户端 | `package:app_core/http_client.dart` 的 `createAppHttpClient` | 桌游和公共模型客户端共用默认实现。小车保留设备网络的代理例外，账号认证仍由宿主注入 |

桌游的规则证据、PDF 跳页、皮肤和工具授权仍在应用中维护。没有新增存储格式、双写或兼容开关。账号排空和 PowerSync 写入顺序保持不变。

在 `app-foundation` 根目录运行 `python tool/check_ai_consumers.py --local`。两个应用已有 `.dart_tool/package_config.json` 时，脚本核对三个公共包的实际路径，并检查源码是否绕过公共入口。没有解析文件时会提示仅检查源码。此命令不读取 CI 归档。可用 `python -B -m unittest discover -s tool -p test_check_ai_consumers.py` 复验错误路径和违规引用。

在桌游、小车、公共助手、可选服务、`app_core` 和示例目录分别运行 `flutter analyze --no-pub` 和 `flutter test --no-pub`。重点检查上滑后继续生成、切换会话再返回、搜索过程中切换会话，以及回答设置保存失败后重试。

引用按同一资料版本、规则集、扩展和页码分组。展开后同页重复摘录合并，保留各原始序号，点击规则片段后自动定位高亮。官方来源在短标题前标注“官方”。
