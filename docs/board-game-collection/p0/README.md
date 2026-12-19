# P0 验收记录 · 炸弹猫咪

2026-12-19。按本次指令只验证《炸弹猫咪》基础版。以同款真实社区发言替代原定跨游戏样本。**四项 P0 门槛通过，停在 P0。** 这里的脚本只验证最小契约和组件，不供正式编译、导入或发布使用。

## 交付与结果

| [计划](../plan.md#p0)门槛 | 实测结果 | 边界 |
|---|---|---|
| 维护源与版本 | 已合并安装副本增量到 Git 目录，15 个运行文件逐字节一致。Skill 既有 31 项单测通过，单游戏 L1 通过 | 既有单测使用内置合成数据。未编译其他真实桌游 |
| 含图链路和社区身份 | [样稿](sample.md) → [最小编译](probe.py) → [阅读样本](fixture.json) → [Flutter 测试](preview_test.dart)，5/5 通过 | 真实原图只有一张。第二处重复展示同图为测试注入，未改写官方原答 |
| 机器契约 | [Schema](faq.schema.json)、[18 个变更样本](cases.json)、[8 个权限样本](access.json)及正常基线均通过。重复生成的 JSON 摘要相同 | 权限输入为合成向量，验证预期语义。未接生产权限系统 |
| 数据库和缓存边界 | 对照 DDL、两条导入路径、客户端和历史引用读取完成静态核对。最小契约未发现必须改表的字段 | 未运行 PostgreSQL、平台离线或完整助手联调，不计入后续阶段通过 |

### 原始依据和编辑核对

- [EK Support 原答](https://exploding-kittens.gorgias.help/en-US/draw-after-defuse-9456371) 与资料仓原始 HTML 摘要一致，SHA-256 为 `8f309e44ac1cdb513df4c16227290312feee322a9053c546c2175b6dc2a3f2e5`。原页只支持拆除后当前回合结束、无需抽牌。原阅读稿额外谈及受攻击后的剩余回合，样稿已排除，正式旧稿未改。
- 从归档文章的正文指向取回一张 [PNG 原图](https://attachments.gorgias.help/RdOkb7oPrmxVXGNr/hc/MdAV17qJENxZWgaX/2026120120-3b9648c2-b3e7-40f1-ba1b-81901f71bec7-453f701a-9267-470c-a350-d61ed592a98c.png)，349 × 409，84,495 字节。SHA-256 为 `7f99a70d628f11fe707c9c7c11af5e906a3c59c0a1f9ba5807f0c0071bc4ff91`。仅存本机忽略目录。未派生媒体、未变更授权。
- [社区原问题 57633](https://boardgames.stackexchange.com/questions/57633) 和 [zovits 的答复 57639](https://boardgames.stackexchange.com/a/57639) 分别定位。网页与 [Stack Exchange API](https://api.stackexchange.com/2.3/questions/57633/answers?site=boardgames) 交叉核对作者、日期 2022-07-13 和答复 ID。按普通玩家处理。样本中为中文摘要、标记 AI 总结，仅供测试阅读，保留原署名和[原文许可说明](https://creativecommons.org/licenses/by-sa/4.0/)。
- 官方 HTML 的 archive_only、publish_file=false、ai_enabled=false 原样保留。样稿为独立验证文本，真实调用只发送公开问答内容或本地测试夹具，未将归档 HTML、未公开资料或图片传给模型。测试不构成公开发行或正式 AI 权限认定。

### 真实模型结果

游戏内“默认AI服务”走账号通道。依本次指定，验证程序直接请求 New API 的 Responses，模型列表和两次响应均为 `k3.1-pro`。可确认网关返回标识，无法独立验证网关内部路由。旧 Loomex 对另一标识返回 503，未用其他模型替代。

| 输入 | 状态与耗时 | 人工核对 |
|---|---|---|
| 官方原答、候选稿、独立社区观点 | HTTP 200，26.8 秒，1,311 tokens | 识别旧稿多出的攻击回合，未当官方原文。判定社区身份及未知印次正确 |
| [直接输入编译样本，社区在前](kimi_check.py) | HTTP 200，12.3 秒，1,277 tokens | 仅选 faq.defuse-draw，排除 faq.community-57639，图片 defuse-draw-01，作者 zovits，印次 unknown。回答没有追加攻击回合 |

两次均为文本证据审核，第二次程序断言六个字段并人工检查回答。未做图片 OCR、游戏登录、LangGraph 检索、L3 或多轮评测。原始结果在本机 `.local/faq-p0/kimi.json` 和 `kimi-fixture.json`。无明文密钥入库，验证配置与游戏/NAS 运行配置分离。

## 维护源和契约冻结

工程 b12a8b3，Skill 基线 d30ef92，资料 63987a9，后端 9c3984c。记录的是基线提交号，工作区修改未提交。唯一维护源为相邻 `aiConfig/skills/board-game-agent`。已将安装版 scripts/compiler.py 的 anchor、rects、跨页范围和坐标检查，以及 references/authoring-spec.md、references/publish-guide.md、SKILL.md、agents/openai.yaml 的对应指引与发布授权说明合入。其余运行文件相同。Git 独有 .gitignore 和两个测试模块不需安装。未运行发布指南里的部署步骤。

安装入口 SKILL.md 与维护源的 SHA-256 同为 `a12e6856d16120c5a4aea9ab7fa867c9911cbf93860a59b7c165cd4fb29c3537`。按相对 POSIX 路径排序，拼接每个路径 UTF-8、零字节及原始 SHA-256 二进制摘要，再计算总摘要为 `770c372b22f146fcb617f328ad1779d9467e821352e20d0759e96bf55dc63007`。无需覆盖安装目录。

- 采用 sample.md 的单行标题注释和 evidence 围栏。现有编译器还不接受 reader、processing、disputed。示例中的发言元数据为最小测试投影。正式输入仍要保留原始 quote 等私有字段，公开投影剔除 quote，补齐 author_role 和问题定位。禁止直接把本目录放入 games。
- 结构以 Schema 为准。ID 在同一 edition 唯一且不依赖顺序。正文和元数据分别处理。版本精确等于 2，禁止额外字段。原有 1 MiB 整体上限、逐切片 2400 字符约束保留到正式编译。语义、权限、URL 和资源闭合需额外校验，不能单靠 Schema。cases 的每项为字段路径、替换值、期望结果。ok 仅表示结构可解析，不代表可用作裁定。
- 样本资源 ID 为 exploding-kittens:media:defuse-draw-01。当前 probe 仅覆盖该游戏、未标印次、固定定位及单图复用，冻结的为接口形状。不得将样本身份、英文站点、图片 ID 或资格逻辑硬编码进正式产品。
- Flutter 3.41.9、Dart 3.11.5。现有 FaqMarkdownBody 将图片降级成文字、允许有效 HTTPS 链接。隔离样本复用 flutter_markdown_plus 1.1.0（BSD 类许可）、markdown 7.3.1、crypto 3.0.7、InteractiveViewer。320/900 逻辑像素各测深浅主题，检查解码、摘要、插图顺序、占位比例、外图阻断、无链接处理器、打开和关闭全屏预览。未实测不同图片混排、手势缩放精度、网络故障和真实设备。

## 后续约束，当前未实施

1. migrations/versions/0014_board_library.py 的 image_role、source_class 为 TEXT，derivations 的 resolved_source_id 允许空。0026_board_rule_rag.py 有逐块 ai_enabled 和 JSONB evidence_refs。加工标志留在阅读 JSON，检索资格在编译和导入时计算。无需将临时样本元数据加到表中。若未来要求 SQL 直接查询加工方式，再评估迁移。
2. library_v2_import.py 的普通编译和预编译输入汇合到 _records。generated_faq.py、catalog_import.py 仍依赖官方公开文档及来源形式，现有注册会同时绑定 Markdown。后续需基于已核实编译来源注册，保留派生关系且不暴露私有路径。混合文件不能整体声明官方。rule_search.py 的入口、附加锚点及恢复都要逐项核对。
3. Skill compiler.py 和后端 _reference 对未开放网页来源的例外目前只认 local_summary。直接把旧稿改为 local_translation 可能使证据被拒。应分开核定归档、可读译文和对应证据的使用权限。未明确许可时关闭 AI，禁止通过伪装摘要或开放 HTML 绕过。
4. 原生端使用文件缓存，Web 使用浏览器 Cache Storage。publishedBytes 在缓存命中后仍请求远端，304 才复用，断网不能直接认定可读。历史引用须锁定资源、修订和摘要。未支持版本明确提示，不回落最新。P2/P3 再按平台验证撤回、损坏、失效和取消。

## 本地复现

从 Flutter 仓根目录用 PowerShell 7 执行。Python 3.14.2，本机复用已安装模块。独立环境可安装下列固定版本。Pydantic、markdown-it-py、PyYAML 为 MIT，Pillow 为 MIT-CMU，HTTPX 为 BSD。未改应用依赖或后端虚拟环境。

```powershell
$d = 'docs/board-game-collection/p0'
# 在独立虚拟环境内需要时执行
# python -m pip install pydantic==2.14.1 markdown-it-py==4.2.0 Pillow==12.1.1 PyYAML==6.0.3 httpx==0.28.1
# 本机已有同版本解释器和后端依赖时用以下一行
$env:PYTHONPATH = (Resolve-Path '../apps/app_data_service/.venv/Lib/site-packages')
python -X utf8 -B "$d/probe.py"
dart analyze "$d/preview_test.dart"
flutter test --no-pub --reporter expanded "$d/preview_test.dart"
```

前提为项目已按 pubspec.lock 恢复依赖，以及本地 .local/faq-p0/defuse.png 存在。缺图时从上述原文定位获取并校验，不将原图提交。模型复测独立计费，只在明确授权后使用进程环境 P0_TOKEN 运行 kimi_check.py。当前机器验证配置用 Windows 当前用户加密保存，仅限本机。
