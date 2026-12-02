# 项目开发入口

开发、审查、测试与交付前，阅读并执行 [桌游助手开发规范与标准](docs/development-standards.md)。这是本工程长期标准的唯一维护位置；后续标准直接修改该文件，不在本入口或其他文档重复维护。

- 用户明确要求优先；按本次任务范围实施，保护已有未提交改动。
- 规范正文与“当前实现基线”分别表示要求和现状，不把文档更新当作代码、测试或部署已完成。
- 涉及其他仓库时同时遵守其自身规则，不因共用后台擅自修改其他应用。
- 默认执行必要检查与测试；只有用户明确要求时才构建平台产物，提交、上传与部署按各自授权执行。

## 群晖 Web Compose

- DSM Container Manager 项目名为 `board-game-agent`，群晖项目目录为 `/volume1/docker/board-game-agent`。
- 本机固定维护文件为 [packaging/docker/docker-compose.ghcr.yml](packaging/docker/docker-compose.ghcr.yml)。后续调整 Web 的部署配置时，统一修改这个文件。
- `release/ghcr/<run-id>/docker-compose.yml` 由每次 GHCR 交付生成，供按固定镜像摘要部署、核验和回退。运行编号随交付变化，按原样保留生成文件。日常使用 `:nas` 渠道的交付流程见 [Web GHCR 交付](docs/web-ghcr.md)。
