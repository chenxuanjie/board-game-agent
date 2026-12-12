# 账号 Loomex 与 Flutter AG-UI

账号 Loomex 从正式客户端入口直接使用 AG-UI。原生端连接已登录的账号服务，Web 通过同源 `/api/` 转发。默认使用 GPT‑6.1 Sol Low。用户选择的模型与档位随新用户轮提交，由后端校验，续接工具时沿用同轮设置。

- Flutter 使用现有聊天界面，导航、目录、收藏、投票和评论沿用业务服务及同步队列。明确可验证的收藏、投票和评论指令直接执行。发布评论需要用户明确给出正文。删除评论会确认。
- 新运行按应用会话生成稳定的线程键。API 重启后，配置 PostgreSQL 的后台能恢复已提交的状态。客户端可用原消息 ID 查询等待中断或已完成结果。断线重试提交已保存的回执。用户显式停止会丢弃当前运行，显式清空会更换线程版本。
- 每条线程最多 32 个用户轮次，单个用户轮允许 8 次工具恢复。空闲回收或达到轮次上限后，Flutter 可用最近的有界聊天历史继续。工具调用和结果成对进入模型上下文。
- 账号 Loomex 模型发现使用 `GET /ai/agent/models`。旧 `/ai/loomex/v1/*` 路径统一退役。需要配套更新 FastAPI 与 Flutter。BYOK 仍用用户配置的服务。
- 炸弹猫索引资料沿用现有检索、印次、结构化引用校验。账号模式的模型调用也经过 AG-UI。其他游戏可通过规则证据工具读取文本。登记且允许 AI 使用的 PDF 在账号模式下按整体文件预算校验后交由同一 Agent 生成。BYOK 仍使用原有文档工作流。

SSE 解析通过公共助手的 `AgUiClient` 调用锁定的 `openai_dart`，中断和恢复使用当前 AG-UI Python 适配器的 `resume[]`、`RUN_FINISHED.outcome`。升级时复验 SSE 收尾、工具标识关联、取消和恢复。NAS 登录、代理 SSE 和容器重启属于现场验证。

<a id="shared-agent"></a>
## 公共助手里程碑二 · 阶段 0 与 1

[返回系统架构](system-architecture.md#system)

### 阶段 0 · 迁移前的差异与保留项

2026-12-12 本地基线为桌游 `e45329c`、小车 `0429156`、公共仓库 `5c7489e`。定向复测覆盖桌游 AG-UI 与回答服务 29 项、小车助手页面 2 项、公共会话 5 项。另补了外部运行 ID、未登记调用和重复调用三种拒绝场景，先在原实现验证通过。小车已有的设置页和组件测试工作区修改未纳入迁移。

| 能力 | 原有差异 | 本次归属与后续边界 |
| --- | --- | --- |
| 账号模型 | 桌游自行 POST、解析流和恢复中断，小车经公共客户端查询远程运行 | 阶段 1 共用传输与事件校验。保留两种后台请求格式和恢复策略 |
| 自定义模型 | 桌游走 Responses 规则工作流，小车把 Chat Completions 转为 AG-UI 事件 | 公共包负责请求大小估算与事件转换。应用保留端点、预算上限、模型策略、提示词和资料选择 |
| 工具 | 桌游提供规则证据、排行、收藏、投票与评论，小车未启用相同的客户端工具 | 公共包负责工具登记、关联、去重、超时和回执。授权、二次确认与具体操作仍在桌游 |
| 会话与交互 | 桌游 `AssistantSessionController` 和页面混入，小车公共 `AssistantConversation` 与 `AssistantWorkspace` | 阶段 2 对齐独立草稿、反向选区、阅读位置、生成中切换、重试、听写和搜索。保留账号清理顺序 |
| 聊天界面 | 桌游宽窄屏与空间影院共用 Markdown，小车使用公共 `AssistantPage` | 阶段 3 对齐气泡、输入栏、历史和布局。保留四套皮肤、规则依据侧栏、弹层、PDF 跳页、字体缩放和减少动画 |
| 服务与数据 | 桌游本地会话库、个人库、模型设置和语音，小车使用公共服务及宿主适配 | 阶段 4 先适配后复用。保留游客与账号隔离、存储键、数据库、PowerSync 队列和账号排空屏障 |
| 最终清理 | 各应用仍有自身的界面和服务 | 阶段 5 复查功能、依赖边界和两端回归，再删除被替代的实现 |

### 阶段 1 · 从请求到恢复

1. 桌游 [AgUiConversation](../lib/features/assistant/services/ag_ui_conversation.dart) 将桌游会话映射为稳定的线程 ID，按回答模式声明允许的工具。[小车与桌游共用的入口](#protocol-entry)检查响应类型、接收超时、4 MiB 流量上限、运行与线程标识及终止事件。
2. 桌游客户端工具只在运行明确中断时执行。公共 `AgUiToolRunner` 要求本轮已登记的调用 ID、允许的工具名和未消费的中断 ID。公共 `AgentToolDispatcher` 负责参数校验、执行时授权和同一运行内的调用去重。[桌游工具绑定](../lib/features/assistant/services/app_agent_tools.dart)提供业务回调，规则检索、证据和写入确认留在应用。
3. 工具完成后先写入原有的 `board_agent_receipt.<线程哈希>`，再发布工具完成事件并发送 `resume`。恢复时按消息与中断匹配回执，缺少匹配回执则回复取消。已完成的回答直接恢复。外部写入与本地回执保存不在同一事务内，不能仅凭客户端保证跨崩溃的严格一次执行。
4. 小车账号使用原有的 `AgUiRunControl` 查询运行并恢复文本。自定义服务用公共 `chatCompletionsAsAgUi` 转换事件，只向模型发送提示词和聊天内容。小车凭据、账号与设备上下文由应用管理。

<a id="protocol-entry"></a>
公共入口为 `package:app_ai_assistant/logic.dart` 的 `AgUiClient`、`AgUiToolRunner`、`AgentToolDispatcher` 和 `chatCompletionsAsAgUi`。Responses 请求预算估算从 `model_access.dart` 导入。桌游既有的 [AppController](../lib/app/state/app_controller.dart) 不参与报文解析或回执处理。接线位于 [main.dart](../lib/main.dart)。

### 本地复验

- 桌游运行 `flutter test --no-pub test/ag_ui_conversation_test.dart test/board_game_ai_service_test.dart test/responses_rules_workflow_test.dart`。
- 公共助手包运行 `flutter test --no-pub test/ag_ui_tool_runner_test.dart test/assistant_remote_runs_test.dart test/assistant_conversation_test.dart`。
- 小车运行 `flutter test --no-pub test/custom_ai_service_test.dart test/station_assistant_test.dart`。
- 在各工程分别执行静态分析和全量测试。模拟 HTTP 只能验证本地协议和状态，真实账号、服务重启与设备仍需现场验证。
