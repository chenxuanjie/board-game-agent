# Web GHCR 交付

当前 Web 默认通过 `.github/workflows/web-ghcr.yml` 构建、验证并组织两张 linux/amd64 镜像的发布：
`ghcr.io/chenxuanjie/board-game-agent` 和 `ghcr.io/chenxuanjie/board-game-agent-web-ai`。
前者提供 Flutter、PowerSync Worker/WASM 与新 API 同源转发；后者只提供自带 Key 的受控模型转发，不包含旧登录、FileStation、评论文件或资料扫描接口。

旧账号网关的 TAR 构建、源码 ZIP、验证和导入命令，以及根 `docker-compose.yml` / `docker-compose.build.yml` 已退役：调用时直接报错退出，不更新版本、不调用 Docker、不替换旧产物。构建上下文准备已独立到 `scripts/docker_build_context.py`，当前 GHCR 流程不再导入旧构建器。历史交付步骤及验收记录保留用于追溯，不代表仍支持生成当前版本。

## BYOK 代理容量

`web-ai` 保持单进程、256 MiB 容器限制。单次正文仍允许 16 MiB，最多 8 个活跃请求，但所有活跃请求合计只能预留 16 MiB 正文预算；大请求会减少可同时接纳的请求数，小请求仍可使用 8 个槽位。预算从接收正文之前保留到响应关闭，避免上游响应头延迟或慢流累计占用内存。没有 Content-Length 的分块请求按完整 16 MiB 预留，不排队等待内存。预算不足返回 `429 aiBusy` 和 `Retry-After: 1`；超出单次大小或结构预算返回 413，不转发上游。失败、超时、取消及下游断开均归还预算。

正文写入匿名临时文件，生产环境使用既有 `/tmp` 内存盘，不保留完整 Python 上传缓冲副本；校验使用 [ijson 3.6.0 的 basic_parse](https://pypi.org/project/ijson/3.6.0/) 事件流，不构造完整 JSON 对象树，也不重新序列化正文。HTTPX 按 64 KiB 分块读取，转发准确 Content-Length，上传完成即关闭文件，其他路径由统一清理关闭；匿名文件不会成为持久资料或 NAS 数据。现有 32 MiB tmpfs 可容纳全局最多 16 MiB 的正文。网络正文要求有效 UTF-8 JSON 对象，不接受 NaN、多个顶层值或截断内容。额外限制为 64 层嵌套、65,536 个解析事件，PDF/Base64 等单个大字符串仍受原 16 MiB 大小限制。依赖为 BSD-3-Clause / ISC 许可、无新增传递依赖，Linux amd64 CPython 3.13 的 YAJL C 扩展 wheel 在 `ai-requirements.lock` 固定版本及 SHA-256；更换 Python、架构或解析器版本时须更新锁并重新测量，不把纯 Python 后端的测试代替生产后端容量验收。

容量回归使用已有生产运行镜像的 Python 3.13 和锁定依赖，挂载待验证源码，经真实 Uvicorn HTTP 发送 8 个接近 16 MiB 的正文、混合 Unicode 正文，以及 8 个接近 2 MiB 的正文，上游响应头由隔离夹具延迟。客户端在容器外，容器启用 256 MiB 内存上限且无额外 swap，检查进程 RSS、cgroup 峰值、OOM 事件及完成后的计数归零。入口为 `scripts/tests/test_ai_capacity_container.py`，通过 `BGA_AI_TEST_IMAGE` 显式选择已有镜像；验证新依赖时可用 `BGA_AI_TEST_DEPS` 只读挂载已校验 wheel 的解包目录。此检查不构建或发布镜像，不访问 NAS；报告写入 `.local/a03-capacity.json`。正式构建后的原镜像仍须在发布验收中复验。

本次容量修复只需后续更新 `web-ai` 镜像；Compose 的 256 MiB 配置保持不变，不涉及 APK、EXE、共用 FastAPI、数据库迁移或 PowerSync 规则。

## 端口与服务地址

认证限流的代理地址契约见 [共用后台说明](../../apps/app_data_service/docs/trusted-proxies.md)。Web Nginx 的 `BGA_TRUSTED_PROXIES` 默认为空，仅在核对实际 NAS 上级代理及端口可达边界后填写；它覆盖发给 API 的客户端地址头。API 的 `APP_DATA_TRUSTED_PROXIES` 独立配置，不因允许某个浏览器 Origin 就信任该来源提供的地址。需配套更新 API/Web 镜像和配置，不涉及数据库迁移。

- 本地及 NAS HTTP 端口为 **8083**，HTTPS 端口为 **8084**。
- NAS Compose 映射 `8083:8080`；群晖反代设置为 HTTPS `cznas.pp.ua:8084` → HTTP `127.0.0.1:8083`。
- 浏览器正式入口为 `https://cznas.pp.ua:8084`。HTTP NAS 地址可验证静态页面，安全 Cookie 登录和完整 Web 数据库使用 HTTPS。
- `APP_SERVICE_UPSTREAM` 默认是 NAS 已有应用服务 `http://192.168.1.55:18280`，可在 Compose 调整为实际内部入口。不把数据库账号、模型 Key 或 DSM 凭据配置进 Web。
- 正式入口必须与 API 配置 `APP_DATA_APPLICATIONS.board_game_agent.browser_origin` 一致；本地预览入口单独配置在 `browser_allowed_origins`，最多 16 个明确来源，不使用通配符。来源不能与其他应用重叠。本轮增加这些配置及可选文件交付支持，需要新 API 镜像；之后仅调整已支持的来源值无需重建。保留其他应用配置、签名、密码和数据卷，不需要数据库迁移或更新 PostgreSQL/PowerSync 镜像及规则。
- 公共同步和个人同步均通过 `/api/powersync/`；账号、资料及社区通过 `/api/v1/apps/board_game_agent/`。Nginx 去除 `/api` 前缀后转发；Cookie、CSRF、Range、SSE 和 WebSocket 头按原契约传递。

每应用在本地登记一对相邻端口，HTTP 使用奇数端口，HTTPS 使用下一个偶数端口。新增分配和冲突迁移按两位递增，先检查其他应用的 HTTP/HTTPS 登记及实际监听；不抢占未知进程。HTTPS 端口预留不等于已安装受信任的开发证书。

## 本地同源预览

`scripts/web_preview_server.py` 提供现有 `build/web` 静态页面、固定应用服务的 `/api/v1/` 与 `/api/powersync/` 转发，以及现有 BYOK 代理的 `/api/ai/request`。本地与 NAS 使用同一套业务 API；预览不读取旧 JSON 或 NAS 目录，不模拟登录，不修改 Origin，不将刷新凭据交给 JavaScript。

已有 Web 构建可直接运行，无需重新编译：

```powershell
pwsh -NoProfile -File scripts/start-web-preview.ps1
# 可选 HTTPS 使用已有受信任证书；本命令不生成证书或修改系统信任
pwsh -NoProfile -File scripts/start-web-preview.ps1 -Https -Certificate C:/certs/localhost.pem -PrivateKey C:/certs/localhost-key.pem
```

HTTP 默认 `http://127.0.0.1:8083`，HTTPS 默认 `https://127.0.0.1:8084`，也可使用同端口的 localhost。脚本默认使用相对于工程根目录的 `../apps/app_data_service/.venv/Scripts/python.exe`，可通过 `-Python` 指定其他已准备的环境。`-ApiUpstream` 仅接受固定 HTTPS origin 或回环 HTTP。缺依赖或端口被占用时直接报错。publisher profile 的 `web.previewScript`、`apiUpstream`、`previewPython` 使用同一套预览接线。

本地预览白名单包含 `http://127.0.0.1:8083`、`http://localhost:8083` 及对应的 HTTPS 8084 两个地址。配置生成工具不传 `--preview-origin` 时保留现有附加来源并补入这四项；显式传入时按所列来源配置。2026-11-01 在当前内置浏览器实测，两个 HTTP 回环地址均属于安全上下文，能正常收发 Secure/HttpOnly 的 `__Host-` Cookie，不需要修改 Cookie 属性。这个本地例外不扩展到 NAS 域名或局域网 IP 的 HTTP；正式 NAS 入口继续使用 HTTPS，其他浏览器应实际验证，必要时使用本机 HTTPS。

来源配置写入 API Compose 后，须重新应用并重建 API 容器才生效；只是浏览器地址变化或刷新网页不会改变服务端白名单。已有本轮来源支持的 API 镜像无需为增加这两条值再次构建。浏览器仍只访问本地同源 `/api/`，无需直接跨域请求远端 API；允许浏览器来源与开放 CORS 是两个配置边界。

API 响应流直接转交，不整份缓存 PDF/模型流；保留多条 Set-Cookie、CSRF、Range/If-Range、ETag 和同步 NDJSON，断开时关闭上游。预览仅监听回环地址；不提供任意网址转发或机器发布接口凭据传递。本机 PowerSync 使用 HTTP 流，NAS Nginx 同时保留 WebSocket 转发。

## 可选 NAS 文件直送

默认 `LIBRARY_ACCELERATION: '0'`，图片/PDF 由 API 读取，Compose 不要求资料挂载。需要减少大文件经过 Python 的传输时，可让 Web Nginx 只读挂载 API **新资料存储卷**。不是原来的 `board-game-lib`；目录、详情和公开权限始终由 SQL API 决定。

开启时每次仍请求 `/api/v1/apps/board_game_agent/catalog/resources/{id}/content`。API 校验已发布/公开状态及文件摘要后，才向 Nginx 返回内部交付路径；Nginx 发送对应内容对象。直接输入 `/_catalog_files/...` 返回 404，不能绕过 SQL 读取草稿、下架或禁用资源。APK/EXE 直接请求 API 仍收到正常文件，无需跟随这个内部路径。

使用后台的 `tools/configure_board_web.py` 从现有私有 API Compose 和 Web Compose 生成两份**新文件**，同时填写浏览器来源、文件交付开关及只读共享卷。实际 Docker 卷名须从 API 容器 `/data/board-library` 的 Mounts.Name 核对，不能仅凭 Compose 的逻辑卷名猜测；卷必须已存在，工具不创建或迁移数据。命令和配置边界见后台 [资料库文档](../../apps/app_data_service/docs/library-catalog.md#web-file-delivery)。未确认卷名时不传 `--library-volume`，保持 API 文件传输。

开启时 Web 读取身份匹配 API Compose 的数字 UID:GID，并复用明确配置的附加组；API 未覆盖身份时采用其镜像默认 `10001:10001`。工具不执行 chown/chmod、不修改 NAS ACL、不开放 root，镜像启动时检查挂载目录存在。重新应用前还应确认该身份对已发布对象有读取/目录遍历权限。

2026-11-01 本轮完成源码与隔离测试：后台完整 PostgreSQL 回归、本地代理流式传输、真实 Nginx 的 PDF Range/HEAD/If-Range/ETag 和内部路径边界。没有构建、发布镜像或部署 NAS；真实浏览器登录、个人同步及 NAS 文件挂载验收仍待新 API/Web 交付后执行。BYOK 代理镜像没有源码变化，PostgreSQL/PowerSync 镜像及规则无需为本轮更新。

## 来源与发布

Web GHCR 发布与原生 APK/EXE 的 NAS 后台发布解耦，不再要求配置 GitHub Secret `RELEASE_PUBLISH_KEY` 或让 Actions 回调 NAS 后台。云端发布只使用 GitHub Actions 自带的 `GITHUB_TOKEN`（`packages: write`），本机直推使用本机/WSL Docker 的 GHCR 登录凭据。

### 路径一：GitHub Actions 云端发布（已提交源码）

公共库目前没有远端，公共包有变化时在本地运行：

```powershell
python scripts/ghcr_web_release.py snapshot
```

该工具从 `../apps/app-foundation/packages/` 与 `../apps/app-foundation/legacy_packages/` 的实际依赖闭包读取已提交的 `lib`、`assets`、pubspec 和许可，记录完整提交、版本和每个文件摘要。快照（`packaging/ci/shared-packages.tar.gz`）与锁定文件（`packaging/ci/shared-packages.lock.json`）一起提交。

- **触发方式**：任意分支推送（忽略纯文档和纯测试路径）、推送 `web-nas-v*` 标签，或手动触发 `workflow_dispatch`。
- **模式**：统一为 `publish-nas`（默认）和 `build`（仅构建验证不推送）。除手动选 `build` 外，其余触发统一共享 `web-images-nas` 并发组，避免并发覆盖。
- **执行流程**：先检出并执行 `python3 scripts/ghcr_web_release.py restore` 在隔离目录恢复公共库快照 → 登录 GHCR（兼容公开与私有包）→ 检查已发布的 `board-game-agent-web-ai:nas` 的 `io.board-game-agent.build-inputs` 摘要决定是否复用 AI 代理 → 宿主机 `flutter-action` 校验并编译 `build/web` → 使用轻量 `Dockerfile` 分层打包并执行 `scripts/verify-ghcr-web.py` 容器冒烟验收 → `publish-nas` 模式下直接推送 `board-game-agent:nas`（及变更时的 `board-game-agent-web-ai:nas`）并核对远端 manifest 摘要。
- **GHCR 标签**：统一只保留 `:nas` 渠道标签，不推送 `branch-*` 等临时标签；不可变 `@sha256:...` 摘要记录在 Actions `web-ghcr-deployment` 附件的 `release.json` 和固定摘要 `docker-compose.yml` 中供追溯与回退。
- Actions 在推送前记录两个渠道的原摘要，推送后逐个核对注册表，交付文件生成后再次核对。中途失败时仅回退仍指向本轮已确认摘要的渠道。首次发布没有原摘要、推送回执丢失、外部并发写入或自动回退失败时，查看附件中的 `channel-state.json`，按其中的原摘要与注册表现状核对并恢复。工作流被强制停止时也要核对两个渠道。跨镜像标签无法保证同时生效，需要版本一致的部署继续使用成功批次的固定摘要 Compose。

### 路径二：本机直接打包推送（支持未提交改动）

在本地已完成 `flutter build web --release --no-wasm-dry-run --no-web-resources-cdn --base-href=/` 时，可通过共享 `flutter-app-delivery` Skill 的 `push-local` 模式直接基于现有 `build/web` 打包并推送到 GHCR，无需先提交 Git 或重新生成公共库快照：

```powershell
$entry = 'C:/Users/win10/.codex/skills/flutter-app-delivery/scripts/flutter-release.ps1'
# 直接打包当前 build/web 并推送到 ghcr.io/chenxuanjie/board-game-agent:nas
pwsh -NoProfile -File $entry docker -Project C:/Study/MyCode/MyProject/board-game-agent -DockerMode push-local
# 可选：推送到临时标签、跳过本地冒烟检查，或一并推送 web-ai:nas
pwsh -NoProfile -File $entry docker -Project C:/Study/MyCode/MyProject/board-game-agent -DockerMode push-local -DockerChannel dev -SkipVerify -IncludeAuxiliary
```

首次使用前需在本机/WSL Docker 中使用带 `write:packages` 权限的 GitHub PAT 执行一次 `docker login ghcr.io`。`push-local` 与云端共用同一份轻量 `Dockerfile`，打包前仍会拦截 `build/web` 中的游戏文档与 `.pdf`，并在 `release/ghcr/local-push.json` 写下本次推送记录（含 `dirtySource` 标记）。

### 群晖 NAS 部署

日常 NAS 部署使用长期不变的 [docker-compose.ghcr.yml](../packaging/docker/docker-compose.ghcr.yml)：两张镜像都引用 `:nas`，设置 `pull_policy: always`。后续发布无需修改 YAML；在群晖重新应用项目，拉取镜像并重新创建容器。只停止/启动既有容器不会检查新镜像。需要回退时，使用 Actions 附件中的固定摘要 `docker-compose.yml`。

## 构建缓存与更新流量

云端构建在 Actions 宿主机利用 `subosito/flutter-action` 的缓存完成依赖解析与 Flutter Web 编译；`Dockerfile` 只负责把已编好的 `build/web` 经 `scripts/prepare-web-layers.py` 分成引擎、PowerSync、PDF、字体、图片和业务代码六组并装入 `nginx:1.28-alpine`。生成清单及 Flutter 编译期自动裁剪的图标字体（`MaterialIcons-Regular.otf`、`CupertinoIcons.ttf` 等）进入业务代码组，避免图标变更连带失效大型中文字体层；每组统一时间戳与权限后通过 `COPY --link` 形成独立镜像层，且直接拒绝 `.pdf` 或游戏 `docs/` 文件进入 Web 镜像。运行镜像不包含 SDK、分组清单或编译缓存。当前 Nginx/Python 基础镜像固定 digest。

Nginx 使用构建时生成的 SHA-256 ETag 映射，支持强/弱 ETag、列表及通配符重验证；映射独立存放在站点目录之外。静态资源不使用统一时间戳推导的旧 ETag 或 If-Modified-Since 判断，避免同大小内容更新仍命中旧缓存。API 的 ETag、Range、SSE 和 WebSocket 转发保持原契约。构建步骤只复制 Flutter 编译所需输入，运行配置或资源分层脚本变化不应单独触发 Flutter 重编译。

静态入口和文件使用 gzip，压缩不小于 1 KiB 的 HTML、JavaScript、CSS、JSON、Wasm、XML 和 SVG 等资源，并返回 `Vary: Accept-Encoding`。API 代理及内部资料文件路径继续按原协议传输。镜像冒烟检查同时请求 identity 和 gzip 资源，比较解压后的字节内容、传输大小和 ETag。

镜像分层减少后续更新所需的压缩层下载量，不代表首次下载大小同比缩小。首次从旧的单一网页层切换，需要获取新的资源层；此后通常只需下载变化的组。删除本地缓存、更新图片/字体/引擎或更换架构时，下载量相应增加，不能承诺每个版本固定下载量。

使用相同架构和压缩设置导出两次真实构建的 OCI 归档，再运行：

```powershell
python scripts/compare-image-layers.py previous.oci.tar updated.oci.tar --output comparison.json
```

工具比较实际层 digest，按新清单中缺失层的压缩字节数计算下载量，支持将已保存的单平台 Registry manifest JSON 作为基线。不用解压后目录大小或未压缩的 Docker save 大小代替网络层大小；结果不包含清单、TLS 及网络重试开销。镜像校验覆盖引擎、字体、PDF、同步资源、真实版本及原有同源接口。

GHCR 包需要目标 NAS 有读取权限。首次发布后核对包可见性；若保持私有，先在 NAS 配置有读取权限的 GHCR 登录。更新原 Web 项目并保留自己的项目名，不删除旧资料或数据库卷。旧 Python 账号容器不属于新 Compose，确认新链路后才按用户授权清理遗留容器。

本机默认预览使用 `http://127.0.0.1:8083`；`8084` 留给本机 HTTPS。NAS 反代和证书由部署者配置，源码或 CI 成功不代表 NAS 已部署。

## 停止与更新

Web 用 SIGQUIT 让 Nginx worker 最多等待 45 秒，AI 用 SIGTERM 并让 Uvicorn 等待请求最多 45 秒。Compose 为每个服务保留 60 秒。首次替换旧容器时显式指定 60 秒停止超时，避免旧的 10 秒默认值。仅保存配置不会更新现有容器。替换后核对容器停止参数、健康接口和 Docker 事件。
