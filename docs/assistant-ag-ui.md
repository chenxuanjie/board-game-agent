# Flutter AG-UI 联调

本地启动时传入 `--dart-define=BOARD_AGENT_AG_UI=true`，并连接已包含阶段 3 的桌游后台。原生端选择本地账号服务地址，Web 使用同源 `/api/`。登录后选择默认 Loomex 模型、低推理强度和标准速度，在独立助手中关闭当前桌游资料，使用「知识不足时智能补充」模式。

```powershell
flutter run -d windows --dart-define=BOARD_AGENT_AG_UI=true
```

使用现有聊天界面验证「打开排行榜」「查询收藏排行榜前三项」「打开排行榜，然后告诉我第一名」。导航确认后回传结果。停止生成、切换账号和清空会话会结束对应操作。线程映射仅在本次客户端进程内有效，服务端 Checkpoint 也使用内存。

SSE 解析复用已锁定的 [openai_dart 8.0.0](https://pub.dev/packages/openai_dart/versions/8.0.0)（MIT）。传输层按 [AG-UI Python 适配器](https://pypi.org/project/ag-ui-langgraph/0.0.47/) 的标准字段发送 `resume[]` 并读取 `RUN_FINISHED.outcome`。核对的 [Dart 社区 SDK 0.3.0](https://pub.dev/packages/ag_ui/versions/0.3.0) 缺少这两个类型字段。升级依赖时复验 SSE 收尾、工具调用标识关联、取消和恢复。

2026-11-13 在 Windows 上使用 Flutter 导航测试壳连接真实 FastAPI、Loomex 和隔离 PostgreSQL，三条请求均通过。Flutter 静态分析和全量 767 项测试通过。Chrome 测试停在加载阶段。完整应用的现场登录、Web 同源联调和 Android 实机验收仍待完成。NAS 上线安排在部署阶段。
