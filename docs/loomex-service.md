# Loomex 账号模型服务

- 登录桌游应用后，可以使用账号 Loomex。模型密钥由后台管理。已有自定义 API 和用户密钥由 BYOK 设置保留。
- 模型列表为 `GET /v1/apps/board_game_agent/ai/agent/models`。Flutter 只允许经模型能力表核对的模型，默认 GPT-6.1 Sol Low。
- 生成入口为 `POST /v1/apps/board_game_agent/ai/agent`。Web 同源增加 `/api`，原生使用当前账号服务地址。运行、取消、工具回执和会话恢复沿用 AG-UI。
- 旧 `/ai/loomex/v1/*` 路径不再提供。后台和客户端需配套更新。回退时恢复上一套配套镜像及前端。

详见 [Flutter AG-UI 接入说明](assistant-ag-ui.md)。
