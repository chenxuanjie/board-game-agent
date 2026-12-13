# AI 助手公共包与桌游助手边界文档（AI 维护）

> **文档性质**：本文件为**由 AI 持续维护的专项架构边界文档**，从属于 [桌游助手开发规范与标准](development-standards.md)（冲突时以开发规范为准），并与 [系统架构](system-architecture.md#assistant-current)、[AG-UI 接入说明](assistant-ag-ui.md#shared-agent) 及 `../apps/app-foundation/packages/app_ai_assistant/MODULE.md` 配套使用。  
> **维护触发条件**：每次修改 AI 助手 UI、交互、会话状态或公共包接口时，执行 AI **必须先读本文件确认归属，改完后同步更新第 3 节现状矩阵**，避免文档与代码漂移。  
> **最后核对日期**：2026-12-13（桌游阶段 1 改造完成后基线）。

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
│  - 数据身份：AppController / BoardHistoryStorage / PowerSync / 模型白名单   │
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
- **输入与语音通用交互**：焦点/IME 组词/回车发送/高度测算/长文展开编辑（`AssistantInputState`）、桌面独立麦克风与移动单按钮状态解析（避免桌面双 Stop 与误触长按）、桌面/移动通用录音状态条（`AssistantRecordingBanner`）。
- **顶栏与弹窗套件**：
  - 顶栏标题与可点击范围徽标（`AssistantHeaderTitle`，`desktop` 样式与 `onTap` 可点击性解耦）、头部操作菜单（`AssistantConversationActions`）；
  - 模型与推理选择器（`AssistantModelMenu`，含搜索、刷新、服务切换选中态、手机防弹键盘、样式插槽）；
  - 回答设置浮层菜单（`showAssistantContextMenu` / `showAssistantContextPopover`，含异步保存锁、顶部进度条、禁用原因与错误提示）；
  - 会话内消息搜索弹窗（`showAssistantMessageSearchDialog`，含清除按钮、命中计数、关键词高亮、回车跳转）。
- **历史会话列表与侧栏/抽屉壳**：分组列表与单行运行态/删除态（`AssistantHistoryList` / `AssistantHistoryRow`）、数据驱动的停靠侧栏与玻璃抽屉容器（`AssistantHistoryView` / `showAssistantHistorySheet`，统一搜索与 `Esc` 关闭）。
- **引用依据栏通用壳**：页头、关闭焦点恢复、用户关闭偏好记忆、加载进度条、通用引用卡片（支持可选点击回调与 URL 复制/打开）。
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
  - `AppController`、`AssistantSessionController`、`BoardHistoryStorage`、`ConversationStore`、PowerSync 个人库表结构、账号排空屏障（`identity_scope.dart`）；
  - `AiModelPolicy`（桌游模型白名单与推理档位映射）、`AiApiConfig` / Loomex 与 BYOK 预设管理。
- **宿主多壳层导航集成**：
  - Warmwood 桌面（`desktop/workspace.dart`）、空间影院（`spatial_workspace.dart`）、移动端（`mobile/home_screen.dart`、`mobile/game_detail_screen.dart`）统一通过 `ensureAssistantSession()` 返回助手、“询问 AI”调用 `openGameAssistant(gameId)`，浏览桌游 `selectGame()` 保持完全解耦。

---

## 3. 当前实现现状矩阵（随每次改造同步更新）

> 状态图例：`✅ 已直连公共包` ｜ `🟡 平行副本（待迁回公共包并精简）` ｜ `🔒 桌游独有（长期保留）`

### 3.1 界面与交互层（`lib/ui/`）

| 桌游助手文件 | 当前行数 | 状态 | 对应公共包模块 | 边界说明与精简方向 |
| --- | ---: | :---: | --- | --- |
| `lib/ui/shared/assistant/message_bubble.dart` | 503 | ✅ | `AssistantMessageBubble` / `AssistantMarkdown` | 薄业务适配：仅做来源徽标、证据/引用卡片与 PDF 跳转 |
| `lib/ui/shared/assistant/assistant_theme.dart` | 33 | ✅ | `AssistantAppearance` / `AssistantLocalizations` | 主题与文案桥接，长期保留 |
| `lib/ui/shared/assistant/assistant_workspace.dart` | 380 | ✅ | `AssistantScrollFollowController` / `AssistantSessionState` | 宽窄屏共用页面混入；迁移公共搜索弹窗后继续简化 |
| `lib/ui/shared/assistant/conversation_save_notice.dart` | 77 | 🔒 | — | 桌游离线/保存失败重试提示，保留 |
| `lib/ui/shared/assistant/agent_write_confirmation.dart` | 74 | 🔒 | — | 桌游删除评论二次确认弹窗，保留 |
| `lib/ui/shared/assistant/ai_run_activity.dart` | 1444 | 🔒 | — | 桌游多阶段检索/工具时间轴映射，保留 |
| `lib/ui/shared/assistant/assistant_reference.dart`、`rule_source_location.dart` | 39 | 🔒 | — | 桌游规则书资源定位，保留 |
| `lib/ui/shared/assistant/desktop_assistant_colors.dart` | 123 | 🔒 | — | 暖木书房桌面主题色，保留 |
| 皮肤资产（`fireside_*` / `frost_snow_*` / `amalfi_*` / `sky_*` / `sunlit_pool.dart`） | ~4677 | 🔒 | — | 桌游专属皮肤插画/Shader/背景，保留 |
| `lib/ui/shared/assistant/conversation_search_dialog.dart` | 117 | 🟡 | `assistant_page.dart` 内联搜索弹窗 | 抽出并导出公共 `showAssistantMessageSearchDialog` 后删除本文件或缩为单行转发 |
| `lib/ui/shared/assistant/assistant_context_menu.dart` | 160 | 🟡 | `showAssistantContextMenu`（未导出） | 公共包补齐异步保存进度/禁用原因后，本文件缩为 ~45 行选项适配 |
| `lib/ui/mobile/assistant_chat_screen.dart` 内 `_RecordingBanner` | ~85 | 🟡 | `assistant_page.dart` 内私有 `_RecordingBanner` | 公共包导出桌面/移动通用 `AssistantRecordingBanner` 后删除私有副本并接入桌面 |
| `lib/ui/desktop/assistant/assistant_pane.dart` 内手写顶栏标题/徽标与样式 | ~60 | 🟡 | `AssistantHeaderTitle`（未导出） | 公共包解耦 `desktop` 与 `onTap` 并导出后，桌面/移动统一复用 |
| `lib/ui/shared/assistant/model_selector.dart` | 980 | 🟡 | `AssistantModelMenu`（未导出） | 公共包导出并支持样式插槽/修手机焦点/补服务勾选后，本文件缩为 ~150 行薄适配 |
| `lib/ui/shared/assistant/desktop_conversation_sidebar.dart` + `conversation_drawer.dart` | 954 | 🟡 | `AssistantHistoryPanel`（强绑 `AssistantWorkspace`） | 公共包抽出数据驱动的 `AssistantHistoryView` / `showAssistantHistorySheet` 后，两文件精简至 ~220 行（仅留游戏/日期分组与删前确认） |
| `lib/ui/shared/assistant/assistant_presentation.dart` | 889 | 🟡 | `AssistantComposer` / `AssistantInputState` | 保留皮肤外壳挂载与欢迎语；将动作按钮状态解析（防双 Stop/禁桌面长按）和桌面展开编辑下沉公共包共享 |
| `lib/ui/desktop/assistant/rule_sources_panel.dart` | 415 | 🟡/🔒 | `AssistantReferencePanel` | 通用面板壳、加载条、链接卡片可复用公共组件；游戏资料库与 PDF 跳页保留在桌游 |
| `lib/ui/desktop/assistant/assistant_pane.dart`、`lib/ui/mobile/assistant_chat_screen.dart` | ~1620 | 🔒 | 组合使用公共布局与组件 | 桌游多壳层装配页（阶段 1 已删除废弃 `_DesktopAssistantEmptyPane`） |

### 3.2 状态、协议与服务层（`lib/app/state/`、`lib/features/assistant/`）

| 模块 | 状态 | 说明 |
| --- | :---: | --- |
| `lib/app/state/assistant_session_controller.dart` | ✅ | 继承公共 `AssistantSessionState`，保留桌游模型校验与语音生命周期 |
| `lib/app/state/assistant_model_catalog.dart`、`lib/features/assistant/services/board_history_storage.dart`、`speech_service.dart`、`tts_service.dart`、`account_ai_http_client.dart` | ✅ | 已通过适配器对接 `app_ai_assistant_services` |
| `lib/features/assistant/services/ag_ui_conversation.dart`、`responses_request_budget.dart` | ✅ | 已复用 `app_ai_assistant/logic.dart` 与 `model_access.dart` |
| `lib/app/state/app_controller/assistant.dart`（阶段 1 基线） | 🔒 | 已落地 `ensureAssistantSession()`、解耦 `selectGame()` 与 `assistantGame`；停止生成闭环与是否对齐公共包“跨会话后台续跑”见改造方案 |

---

## 4. 跨仓变更验证标准

凡涉及 `app-foundation` 与 `board-game-agent` 联动的改动，交付前必须依次核验：

1. **公共包自身**：在 `../apps/app-foundation/packages/app_ai_assistant`（及改动的 `app_ai_assistant_services`）执行 `flutter analyze --no-pub` 与 `flutter test --no-pub`。
2. **违规依赖检查**：在 `../apps/app-foundation` 根目录运行 `python tool/check_ai_consumers.py --local`，确认桌游助手与小车均无 `src/` 越界导入或路径漂移。
3. **桌游助手回归**：在 `board-game-agent` 执行 `flutter analyze --no-pub` 与 `flutter test --no-pub`。
4. **其他消费者回归**：若改了公共包公开签名或 `AssistantPage` 默认行为，同步检查小车工程（不擅自改动其无关业务文件；仅做签名兼容或回归验证并如实记录结果）。
5. **Web 构建前置提示**：若后续正式交付 Web 镜像，须按 [assistant-workspace-design.md](assistant-workspace-design.md#L105) 提醒从已提交的公共包源码重新生成 `packaging/ci/shared-packages.*`（日常开发阶段默认不构建）。
