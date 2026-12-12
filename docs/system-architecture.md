# 桌游导师系统架构

[返回 README](../README.md) · [系统全景](#system) · [助手现状](#assistant-current) · [改造目标](#assistant-target)

更新于 2026-12-12。前两张图展示第一阶段完成后的客户端，第三张图展示后续目标。Web 构建与部署流程另见 [Web 交付说明](web-ghcr.md)。

<a id="system"></a>
## 1. 当前系统全景

[main.dart](../lib/main.dart) 创建应用控制器、配置服务并选择界面。桌面、手机和空间影院共用同一个 [AppController](../lib/app/state/app_controller.dart)。下图的箭头表示调用方向。

```mermaid
flowchart TD
    UI["Flutter 界面 · 桌面 / 手机 / 空间影院"] --> App["AppController · 应用状态与操作入口"]
    App --> Library["目录与资料读取"]
    App --> Personal["账号与个人数据"]
    App --> AI["BoardGameAiService · 规则问答"]
    Library --> Catalog["公开目录 API 与资源缓存"]
    Personal --> Store["登录用户的 PowerSync 本机库"]
    Store --> Sync["应用 API 上传与 PowerSync 同步"]
    AI -->|需要规则依据| Library
    AI -->|账号模型| Agent["Loomex · AG-UI"]
    AI -->|自带密钥| Provider["用户配置的模型服务"]
```

| 要了解的问题 | 从哪里看 |
| --- | --- |
| 桌游列表和规则书从哪里来？ | [目录恢复](../lib/app/state/app_controller/catalog.dart) 读取已发布目录，[RemoteAssetService](../lib/features/library/services/remote_asset_service.dart) 按需读取和校验资源。游客也能浏览[公开资料](catalog-client.md)。 |
| 会话保存在哪里？ | [ConversationStore](../lib/features/assistant/services/conversation_store.dart) 将游客会话保存在本机文件或浏览器存储中。登录后通过 [BoardPersonalStore](../lib/features/identity/services/board_personal_store.dart) 读写个人库。本机提交与远端同步分开进行。 |
| 模型请求走哪条路？ | [BoardGameAiService](../lib/features/assistant/services/board_game_ai_service.dart) 根据回答模式、资料和模型配置选择路径。账号模型走 [AG-UI](assistant-ag-ui.md)，自带密钥的请求在 Web 上经[同源代理](web-ai.md)转发，原生端使用应用 HTTP 客户端。 |

<a id="assistant-current"></a>
## 2. 宽窄屏怎样共享当前会话？

**第一阶段已实现。** [AppController](../lib/app/state/app_controller.dart) 持有 [AssistantSessionController](../lib/app/state/assistant_session_controller.dart)，与 [BrowseSession](../lib/app/state/browse_session.dart) 同级。页面重建时，原会话和生成任务继续存在。

```mermaid
flowchart TD
    Wide["DesktopAssistantPane · 宽屏"] --> Binding["AssistantWorkspace · 共用页面逻辑"]
    Narrow["AssistantChatScreen · 窄屏"] --> Binding
    Binding -->|读写| Session["AssistantSessionController<br/>每个会话的草稿、选区、阅读位置"]
    App["AppController<br/>当前会话、消息、生成任务"] -->|持有并同步选择| Session
    Wide -->|发送等操作| App
    Narrow -->|发送等操作| App
    App --> Save["ConversationStore · 会话保存"]
    App --> AI["BoardGameAiService · 流式回答"]
```

- **切换布局**。[普通 Web 外壳](../lib/main.dart) 根据[宽、高和宽高比](../lib/ui/desktop/desktop_responsive.dart)切换桌面与手机首页。[空间影院](../lib/ui/shared/spatial/spatial_business_pages.dart) 在 760 逻辑像素处切换助手组件。两处都由用户主动选择会话，页面初始化不会强制打开全局助手。
- **输入草稿**。[宽屏](../lib/ui/desktop/assistant/assistant_pane.dart)和[窄屏](../lib/ui/mobile/assistant_chat_screen.dart)通过 [AssistantWorkspace](../lib/ui/shared/assistant/assistant_workspace.dart) 共享页面逻辑。输入时即时记录文字、光标和选区，页面单独持有输入框、滚动控制器和焦点。输入法的组词状态只在当前输入框有效。
- **阅读历史**。上滑后记录可见消息 ID 和消息内的相对位置。恢复时先按原像素偏移跳转，再按消息重新定位。找不到原消息时保留偏移作为回退。原本在底部的会话继续跟随新内容。
- **数据边界**。草稿和阅读位置只保存在内存，刷新网页或重启应用后不会恢复。同账号同步保留尚未发送的会话，删除会话或切换账号时清理对应临时状态。账号排空屏障与 PowerSync 写入队列保持原有职责。

### 一条问题如何变成回答

1. [共用输入栏](../lib/ui/shared/assistant/assistant_presentation.dart) 触发页面发送回调。页面调用 [sendPrompt](../lib/app/state/app_controller/assistant.dart) 校验模型和消息，等待[本机提交](../lib/app/state/app_controller/conversations.dart)成功后才启动回答。
2. 模型返回的文字增量合批刷新。[MessageBubble](../lib/ui/shared/assistant/message_bubble.dart) 调用公共包的 `AssistantMarkdown`，复用已完成的段落，生成结束后统一渲染全文。
3. 手动朗读或开启自动语音回复时，[TtsService](../lib/features/assistant/services/tts_service.dart) 从 [Markdown 语法树](../lib/features/assistant/services/markdown_sanitizer.dart)提取可读文本，保留消息原文。

<a id="assistant-target"></a>
## 3. 助手后续改造计划

**第二阶段**将发送、重试、取消、听写、删除及搜索定位从两个页面移入共用入口，并逐一检查四套输入栏皮肤。下图是目标结构，业务操作仍交给 `AppController` 执行。

```mermaid
flowchart TD
    Entry["桌面工作区 / 移动端 / 空间影院 / Agent 导航"] --> Workspace["AssistantWorkspace · 统一工作区"]
    Workspace --> Wide["宽屏 · 会话侧栏、消息区、依据侧栏"]
    Workspace --> Narrow["窄屏 · 会话抽屉、消息区、依据浮层"]
    Wide --> Session["AssistantSessionController · 共享交互状态"]
    Narrow --> Session
    Session -->|调用现有业务操作| App["AppController · 会话、消息、生成与取消"]
    App --> Store["会话保存与同步"]
    App --> AI["规则检索与模型服务"]
```

| 场景 | 改造后的预期行为 |
| --- | --- |
| 编辑、缩放、换皮肤 | 按会话即时记录草稿和选区。页面持有焦点、滚动控件和布局，皮肤负责装饰。复用[滚动跟随逻辑](../lib/ui/shared/assistant/assistant_scroll_follow_controller.dart)，重新排版后按消息锚点恢复阅读位置，原本跟随底部的会话继续跟随。 |
| 切会话、听写、定位消息 | 统一处理主动切换、[听写](../lib/ui/shared/assistant/assistant_dictation_session.dart)和搜索高亮。用户主动切走时停止原生成并保留部分回答。旧页面或旧听写回调不能覆盖新草稿。 |
| 发送、取消、重试 | 共享入口阻止重复操作。当前 `retryMessage()` 会先删除原问题和失败提示，再尝试发送。业务层也需调整顺序，重试失败时保留原问题和重试入口。 |
| 切换账号 | 隔离旧回调，清空原账号的临时状态。保留[账号交接流程](../lib/app/state/app_controller/identity_scope.dart)中等待旧任务结束、写入完成和检查保存结果的顺序。 |

### 如何验证改造

第一阶段的[会话切换测试](../test/conversation_drawer_test.dart)覆盖普通布局和空间影院反复跨断点、生成中保留草稿与反向选区，以及主动切换后保留部分回答。[滚动测试](../test/assistant_scroll_follow_test.dart)覆盖宽窄屏互换后的阅读位置与跟随状态。[账号测试](../test/identity_scope_storage_test.dart)覆盖同账号刷新和跨账号隔离。

**第三阶段**将扩展流式生成和连续切换的组合测试，补齐重试失败、[听写和资料引用](../test/mobile_assistant_interaction_test.dart)以及 `meetsGuideline` 无障碍检查。

手动体验时，先在桌游专属会话发起提问，生成中输入第二个问题并选中几个字。反复缩放窗口，检查会话、选区和回答是否延续。再上滑阅读旧消息并切换布局，确认新回答不会把阅读位置拉到底部。
