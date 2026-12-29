# AI 助手公共包与桌游助手边界文档（AI 维护）

> **文档性质**：本文件为**由 AI 持续维护的专项架构边界文档**，从属于 [桌游助手开发规范与标准](development-standards.md)（冲突时以开发规范为准），并与 [系统架构](system-architecture.md#assistant-current)、[AG-UI 接入说明](assistant-ag-ui.md#shared-agent) 及 `../apps/app-foundation/packages/app_ai_assistant/MODULE.md` 配套使用。  
> **维护触发条件**：每次修改 AI 助手 UI、交互、会话状态或公共包接口时，执行 AI **必须先读本文件确认归属，改完后同步更新第 3 节现状矩阵**，避免文档与代码漂移。  
> **最后核对日期**：2026-12-14（Riverpod 会话、生成和界面接线）。

---

## 1. AI 维护铁律（改代码前必读）

1. **先查归属，再写代码**：凡属于“跨应用通用聊天交互”（布局、消息气泡、滚动锚点、模型弹层、回答设置弹层、历史侧栏/抽屉、会话内搜索、录音条、输入框通用状态机、引用栏通用壳），**必须在 `../apps/app-foundation/packages/app_ai_assistant`（或 `app_ai_assistant_services`）中修改或补充公开能力**，再由桌游助手（`board-game-agent`）与小车等宿主共同消费。
2. **禁止继续膨胀平行副本**：桌游助手中标注为 `🟡 平行副本（待迁回公共包）` 的组件，**禁止只修桌游侧而跳过公共包**，也禁止继续往副本里堆新的通用交互功能；应优先下沉公共能力并精简桌游适配器。
3. **禁止把桌游领域污染进公共包**：公共包严禁出现桌游专有概念（`GameInfo`、规则 PDF/RAG 检索、壁炉/霜雪/阿马尔菲/晴空 4 套皮肤插画与着色器、桌游 PowerSync 表结构、桌游客户端工具权限及业务文案）。
4. **严格遵守公共导出边界**：应用只能从 `package:app_ai_assistant/app_ai_assistant.dart`、`logic.dart`、`model_access.dart` 及 `package:app_ai_assistant_services/app_ai_assistant_services.dart` 导入，**严禁导入 `src/` 内部路径**。跨仓修改后必须在 `app-foundation` 根目录运行 `python tool/check_ai_consumers.py --local` 校验。
5. **只留单一方案**：某个组件完成向公共包迁移后，立即删除桌游助手里被替代的重复代码，不保留兼容壳或双实现。

---

## 2. 职责边界总览

```text
┌─────────────────────────────────────────────────────────────────────────┐
│  board-game-agent（桌游助手上层应用：业务、皮肤、资料、宿主导航）             │
│  - 壳层导航：Warmwood 桌面 / Spatial / 移动端（统一走 ensureAssistantSession）│
│  - 视觉差异：4 套动态输入框皮肤（插画/Shader/粒子）+ 暖木桌面配色           │
│  - 领域问答：BoardGameAiService / ResponsesRulesWorkflow / 桌游 RAG & 工具 │
│  - 资料联动：规则书资料库 / PDF 页码跳转 / 桌游详情与规则库入口             │
│  - 数据身份：Conversations / BoardHistoryStorage / PowerSync / 账号偏好   │
└───────────────────────────────────┬─────────────────────────────────────┘
                                    │ 仅通过公开入口 + 回调/插槽适配
                                    ▼
┌─────────────────────────────────────────────────────────────────────────┐
│  app-foundation/packages/app_ai_assistant & app_ai_assistant_services   │
│  （跨应用公共底座：桌游助手、小车及未来所有 App 共享）                      │
│  - 协议与客户端：AgUiClient / AgUiToolRunner / AgentToolDispatcher /     │
│                 model_access.dart / chatCompletionsAsAgUi               │
│  - 交互状态引擎：AssistantSessionState / AssistantScrollFollowController /│
│                 AssistantReadingAnchor / 默认 AssistantWorkspace         │
│  - 标准 UI 套件：布局、消息气泡、Markdown、顶栏标题与菜单、模型选择器、     │
│                 回答设置菜单、历史侧栏/抽屉、会话内搜索、录音条、           │
│                 输入框动作状态机与长文编辑、引用栏通用壳、动效与骨架屏      │
│  - 可选平台服务：语音听写/朗读、Markdown 朗读纯文本、账号请求转发、         │
│                 模型刷新去重、历史存储接口                                 │
└─────────────────────────────────────────────────────────────────────────┘
```

### 2.1 必须归属公共包（`app_ai_assistant` / `app_ai_assistant_services`）的能力

- **聊天视口与消息呈现**：三栏响应式断点（`AssistantChatLayout` / `AssistantChatFrame` / `AssistantChatBody`）、消息气泡（`AssistantMessageBubble`）、增量 Markdown（`AssistantMarkdown`）、滚动跟随与跳底按钮（`AssistantScrollFollowController` / `AssistantScrollToBottomButton`）、欢迎区（`AssistantWelcome`）、加载骨架屏与动效组件。
- **输入与语音通用交互**：焦点/IME 组词/回车发送/高度测算/长文展开编辑（`AssistantInputState`）、桌面独立麦克风与移动单按钮状态解析（`AssistantComposerActionSpec`）、桌面/移动通用录音状态条（`AssistantRecordingBanner`）。
- **顶栏与弹窗套件**：
  - 顶栏标题与可点击范围徽标（`AssistantHeaderTitle`，`desktop` 样式与 `onTap` 可点击性解耦）、头部操作菜单（`AssistantConversationActions`）；
  - 模型与推理选择器（`AssistantModelMenu`，含搜索、刷新、服务切换选中态、手机防弹键盘、样式插槽）；
  - 回答设置浮层菜单（`showAssistantContextMenu` / `showAssistantContextPopover`，含异步保存锁、顶部进度条、禁用原因与错误提示）；
  - 会话内消息搜索弹窗（`showAssistantMessageSearchDialog`，含清除按钮、命中计数、关键词高亮、回车跳转）。
- **历史会话列表与侧栏/抽屉壳**：分组列表与单行运行态/删除态（`AssistantHistoryList` / `AssistantHistoryRow`）、数据驱动的停靠侧栏与玻璃抽屉容器（`AssistantHistoryView` / `showAssistantHistorySheet`，统一搜索与 `Esc` 关闭）。
- **引用依据栏通用壳**：`AssistantReferenceFrame` 提供页头与加载进度条，`AssistantCitationLink` 支持复制和打开网页。默认页的 `AssistantReferencePanel` 同样复用这两个组件。关闭偏好与焦点由宿主页面管理。
- **底层协议与平台服务**：AG-UI SSE、工具调度、模型客户端、语音输入输出、朗读文本提取、账号转发、模型去重加载。

### 2.2 必须保留在桌游助手（`board-game-agent`）的独有内容

- **皮肤与主题视觉**：
  - 4 套输入框动态皮肤与场景资产：`fireside_composer_*`、`frost_snow_composer_*`、`amalfi_*`、`sky_*`、`sunlit_pool.dart`（约 4,600+ 行）；
  - 暖木书房桌面助手配色（`desktop_assistant_colors.dart`）及皮肤商店装备状态映射；
  - `assistant_theme.dart`（将 `AppPalette` / `AppCopy` 映射为 `AssistantAppearance` / `AssistantLocalizations`）。
- **桌游 AI 领域问答与 Agent 工具**：
  - `lib/features/assistant/services/` 下的 `BoardGameAiService`、`ResponsesRulesWorkflow`、问题分类/路由/提示词构建、规则检索与证据解析、`AppAgentTools`（收藏/投票/评论/排行/规则证据）及 `AgentWriteConfirmation`（删除评论二次确认）；
  - `ai_run_activity.dart` 中面向桌游业务阶段的文案与步骤映射。
- **桌游资料与规则引用联动**：
  - `rule_sources_panel.dart` 中的游戏资料库加载（`DesktopLibraryResource`）、`assistant_reference.dart` / `rule_source_location.dart` 的资源匹配、`pdfrx` PDF 指定页跳转、“打开规则资料 / 查看桌游详情”跳转。
- **桌游数据、存储、账号与模型策略**：
  - `conversationListProvider`、`AssistantSessionController`、`BoardHistoryStorage`、`ConversationStore`、PowerSync 个人库表结构、账号排空屏障（`workspace_lifecycle.dart`）；
  - 公共包 `app_ai_assistant/ai_service.dart` 提供默认服务、模型策略、推理与速度、配置编解码和错误分类。Board 将模型校验结果映射到请求提示，保留自定义预设、历史配置迁移、WebDAV 联合导入和凭据存储。
  - `AccountAiPreferenceController` 通过 Board 的账号存储适配器读写偏好。工作区完成切换后再发布读入的值。桌面和移动设置共用预设和档位控件，保留桌面探测、移动重置和各自的布局。
- **宿主多壳层导航集成**：
  - Warmwood 桌面（`desktop/workspace.dart`）、空间影院（`spatial_workspace.dart`）、移动端（`mobile/home_screen.dart`、`mobile/game_detail_screen.dart`）统一通过 `ensureAssistantSession()` 返回助手、“询问 AI”调用 `openGameAssistant(gameId)`，浏览桌游 `selectGame()` 保持完全解耦。

---

## 3. 当前实现现状矩阵（随每次改造同步更新）

> 状态图例：`✅ 已直连公共包` ｜ `🟡 平行副本（待迁回公共包并精简）` ｜ `🔒 桌游独有（长期保留）`

### 3.1 界面与交互层（`lib/ui/`）

| 桌游助手文件 | 当前行数 | 状态 | 对应公共包模块 | 边界说明与精简方向 |
| --- | ---: | :---: | --- | --- |
| `lib/ui/shared/assistant/message_bubble.dart` | 478 | ✅ | `AssistantMessageBubble` / `AssistantMarkdown` | 公共气泡处理时间戳、触控操作栏与流式段落复用。桌游传入朗读状态、来源徽标和引用卡片 |
| `lib/ui/shared/assistant/assistant_theme.dart` | 33 | ✅ | `AssistantAppearance` / `AssistantLocalizations` | 主题与文案桥接，长期保留 |
| `lib/ui/shared/assistant/assistant_workspace.dart` | 538 | ✅ | `AssistantScrollFollowController` / `AssistantSessionState` | 公共控制器负责首帧与搜索定位，页面传入定位状态。手机与窄桌面共用资料解析、身份校验和 PDF 跳页 |
| `lib/ui/shared/assistant/conversation_save_notice.dart` | 77 | 🔒 | — | 桌游离线/保存失败重试提示，保留 |
| `lib/ui/shared/assistant/agent_write_confirmation.dart` | 74 | 🔒 | — | 桌游删除评论二次确认弹窗，保留 |
| `lib/ui/shared/assistant/ai_run_activity.dart` | 1473 | 🔒 | — | 桌游检索和工具时间轴。显示规则检索状态与召回数量 |
| `lib/ui/shared/assistant/assistant_reference.dart`、`rule_source_location.dart` | 39 | 🔒 | — | 桌游规则书资源定位，保留 |
| `lib/ui/shared/assistant/desktop_assistant_colors.dart` | 115 | 🔒 | — | 暖木书房桌面主题色，保留 |
| 皮肤资产（`fireside_*` / `frost_snow_*` / `amalfi_*` / `sky_*` / `sunlit_pool.dart`） | ~4677 | 🔒 | — | 桌游专属皮肤插画/Shader/背景，保留 |
| `assistant_workspace.dart` 内会话搜索 | — | ✅ | `showAssistantMessageSearchDialog` | 已删除本地弹窗，宿主保留消息映射、弹窗路由与会话校验 |
| `lib/ui/shared/assistant/assistant_context_menu.dart` | 70 | ✅ | `showAssistantContextMenu` | 桌游提供知识库可用性、设置选项与保存回调。通用会话选择仅官方规则或知识库综合时同步绑定当前桌游 |
| `assistant_workspace.dart` 内录音条 | — | ✅ | `AssistantRecordingBanner` | 桌面和移动共用，桌游提供转写预览、音量和停止回调 |
| `assistant_pane.dart` 与 `assistant_chat_screen.dart` 顶栏 | — | ✅ | `AssistantHeaderTitle` | 工作台与手机标题打开回答设置，桌面窄面板通过公共 `AssistantHistoryButton` 打开历史 |
| `lib/ui/shared/assistant/model_selector.dart` | 402 | ✅ | `AssistantModelMenu` / `AssistantModelSetting` | 桌游保留模型白名单、服务预设校验、推理与速度映射和皮肤按钮。公共包负责模型触发器与列表骨架屏、减少动效、搜索、切换与重试，桌游负责自动拉取和目录状态 |
| `lib/ui/shared/assistant/conversation_drawer.dart` | 347 | ✅ | `AssistantHistoryView` / `showAssistantHistorySheet` | 已删除独立桌面侧栏。桌游提供分组、皮肤、删除确认、保存错误和会话操作，公共包负责抽屉动效、筛选与折叠 |
| `lib/ui/shared/assistant/assistant_presentation.dart` | 961 | ✅ | `AssistantComposerActionSpec` / `AssistantInputState` | 共用动作判定、长文测量与编辑器。桌游保留皮肤、欢迎语和输入栏布局 |
| `lib/ui/desktop/assistant/rule_sources_panel.dart` | 421 | ✅ / 🔒 | `AssistantReferenceFrame` / `AssistantCitationLink` | 共用页头、加载条、链接校验和复制。桌游负责引用去重、资源匹配、外链、PDF 跳页和 Markdown 行号高亮 |
| `lib/ui/desktop/assistant/assistant_pane.dart`、`lib/ui/mobile/assistant_chat_screen.dart` | 1476 | 🔒 | 组合使用公共布局与组件 | 按会话隔离列表惯性，拖动收键盘，跨布局保留朗读。桌面宽屏在右栏打开 Markdown，窄屏和 PDF 使用全屏阅读器 |

### 3.2 状态、协议与服务层（`lib/app/state/`、`lib/features/assistant/`）

| 模块 | 状态 | 说明 |
| --- | :---: | --- |
| `lib/features/assistant/state/assistant_session_provider.dart` | ✅ | 继承公共 `AssistantSessionState`，保留桌游模型校验与语音生命周期 |
| `lib/features/assistant/state/assistant_model_catalog.dart`、`lib/features/assistant/services/board_history_storage.dart`、`speech_service.dart`、`tts_service.dart`、`account_ai_http_client.dart` | ✅ | 已通过适配器对接 `app_ai_assistant_services` |
| `lib/features/assistant/services/ag_ui_conversation.dart`、`responses_request_budget.dart` | ✅ | 已复用 `app_ai_assistant/logic.dart` 与 `model_access.dart` |
| `lib/features/assistant/state/ai_run_provider.dart`、`assistant_generation.dart`、`streaming_reply_provider.dart` | 🔒 | 桌游负责请求、流式批处理和停止收尾。会话切换保留原请求，历史行按会话 ID 显示运行状态，后台回答完成时不触发朗读。朗读跟随会话，切换、清空、删除该会话或切换账号时停止 |

---

## 4. 跨仓变更验证标准

凡涉及 `app-foundation` 与 `board-game-agent` 联动的改动，交付前必须依次核验：

1. **公共包自身**：在 `../apps/app-foundation/packages/app_ai_assistant`（及改动的 `app_ai_assistant_services`）执行 `flutter analyze --no-pub` 与 `flutter test --no-pub`。
2. **违规依赖检查**：在 `../apps/app-foundation` 根目录运行 `python tool/check_ai_consumers.py --local`，确认桌游助手与小车均无 `src/` 越界导入或路径漂移。
3. **桌游助手回归**：在 `board-game-agent` 执行 `flutter analyze --no-pub` 与 `flutter test --no-pub`。
4. **其他消费者回归**：若改了公共包公开签名或 `AssistantPage` 默认行为，同步检查小车工程（不擅自改动其无关业务文件；仅做签名兼容或回归验证并如实记录结果）。
5. **Web 构建前置提示**：若后续正式交付 Web 镜像，须按 [assistant-workspace-design.md](assistant-workspace-design.md) 提醒从已提交的公共包源码重新生成 `packaging/ci/shared-packages.*`（日常开发阶段默认不构建）。
