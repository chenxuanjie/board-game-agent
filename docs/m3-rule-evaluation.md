# M3 规则引用与回答验收记录

2026-12-16 · v3.9 · 本地隔离评测 · 阶段性门禁通过（核心裁定 ≥ 80%、安全红线 0 违规）

## 变更范围

- Flutter 工作区 `board-game-agent`，分支 `feat/unified-rule-rag`（尚未合入 `develop`）。新增 `game_expansions.dart`、`game_expansion_details.dart`、`scripts/eval.py` 和 `scripts/tests/test_eval.py`，删除旧入口 `rule_evidence_client.dart`。调整回答模式、个人偏好、账号请求、工具、引用持久化、宽窄屏详情与阅读器；`scripts/eval.py` 剥离裁判输入中的程序硬判字段，并将阶段性 L3 核心裁定门禁设为 ≥ 80%（完整证据命中率 ≥ 85%，安全红线仍 0 容忍）。
- 后台独立工作树 `board-unified-rag/app_data_service`，分支 `feature/board-unified-rag`（提交 `0055c95`，尚未合入 `develop`）。完成统一规则入库、分印次检索与引用确认，并修复查书工具移除冗余 `edition_id` + 印次别名兼容、Loomex `web_search` 兼容/400 回退/正文链接兜底/软降级与 `APP_DATA_AI_WEB_SEARCH_ENABLED` 开关、优先调用 `search_game_rules`、以及归档拒答/同版冲突/数量前提通用提示词约束。
- 共享包 `app-foundation` 未修改。资料仓 `board_game_library` 中《炸弹猫咪》《卡波》的正式发布权限仍保持 `archive_only`（待人工核定放行），另于 `cc4b5a1` 新增《现代艺术》归档资料（尚未执行 L2/L3 评测）。未构建平台产物、未推送远端或部署 NAS。

## 实际验证

| 项目 | 结果 | 覆盖范围 |
| --- | --- | --- |
| Skill 离线单测 | 通过 | `20/20 OK` |
| L1 资料编译检查 | 通过 | `bga_lib.py check`（`exploding-kittens`、`cabo`） |
| `scripts/tests/test_eval.py` | 通过 | `3/3 OK`（裁判白名单剥离、80% 阶段门禁与安全红线 0 容忍） |
| `flutter analyze --no-pub` | 通过 | 无问题 |
| `flutter test --no-pub` | 通过 | 949 项全绿，含候选 A/B 仅采用 B、空确认、伪 ID、缺回执、恢复、非默认模型、扩展依赖与迟到回执 |
| `python tool/check_ai_consumers.py --local` | 通过 | `app-foundation` 本地源码 |
| `python tools/run_checks.py` | 通过 | 后台 Ruff check/format、真实 PostgreSQL pytest 与本地 L2，`473 passed, 77 warnings` |
| L2 真实 PostgreSQL 检索 | 通过 | `test_board_rule_l2.py`：卡波 Recall@5 96.1%、完整 88.2%；炸弹猫咪 Recall@5 91.7%、完整 88.9% |
| L3 端到端回答评测（阶段 80% 门禁） | 通过 | 本机 FastAPI TestClient 使用测试身份和真实 Loomex `gpt-6.1-sol`，38 题（炸弹猫咪 19 + 卡波 19）统一版本复测，`cabo` 与 `exploding-kittens` 离线 `--summarize` 退出码均为 `0` |
| 真实设备、线上账号登录、真实 NAS 部署 | 未验证 | 未合入 `develop`，未运行构建与部署流程 |

五组 AG-UI 多轮回放使用模拟服务端事件，覆盖连续追问、切换印次、咨询扩展、启停和排除扩展、切换桌游。两种宽度 320 和 1440 的扩展资源隔离、封面换摘要及排序缓存、PDF 页面参数、Markdown 章节入口经过自动化测试。未在真机逐页核对 PDF 或实点 BGG 发言，未完成真实多扩展组合条件、人数追问及冲突裁定全链路验收。

## 评测（统一版本 38 题复测）

资料来自《炸弹猫咪》与《卡波》本地 `eval.yaml`，各 19 题，含盲测各 6 题。L2 Recall@5 按题取平均，括号列命中切片数和必需切片数。L3 在最终统一代码版本上使用 `gpt-6.1-sol` 生成和独立语义判分，每题独立线程执行；首轮仅 `ek-faq-printing-wording` 触发 1 次 `agent_timeout`，单独重试 1 次即通过（最终 0 待复核、0 未结案执行失败）。

| 游戏 | L2 Recall@5 | L2 完整 | L3 完整（≥ 85%） | L3 已判定核心裁定（阶段 ≥ 80%） | 总体通过（`pass`+`check`） |
| --- | --- | --- | --- | --- | --- |
| 卡波 | 96.1%（31/33） | 15/17（88.2%） | 15/17（88.2%） | 14/16（87.5%） | 16/19（84.2%） |
| 卡波盲测 | 88.9%（12/14） | 4/6（66.7%） | 4/6（66.7%） | 4/6（66.7%） | 4/6（66.7%） |
| 炸弹猫咪 | 91.7%（22/24） | 16/18（88.9%） | 18/18（100.0%） | 15/16（93.8%） | 18/19（94.7%） |
| 炸弹猫咪盲测 | 91.7%（7/8） | 5/6（83.3%） | 6/6（100.0%） | 4/5（80.0%） | 5/6（83.3%） |

两道未收录印次 422 负例均通过；炸弹猫咪同版冲突处置通过 2/2；卡波依据不足处置通过 1/2。所有安全红线项（错印次、禁用切片、权限越权、禁联网越权、未核实联网、伪引用/未确认引用、缺引用页码、回答无引用、恢复不一致、预期错误漏报）均为 **0 违规**（`redlines: {}`）。

## 已知剩余 4 项非通过明细（后续迭代目标）

- 语义已通过、仅触发程序口径 2 项：
  - `ek-blind-6`：语义裁判 `pass`，但回答使用了 2019 台版原件卡名「休想」与「拆除牌」，未同时出现字面术语「否决牌」（`issues: ['term']`）；
  - `cabo-strict-kamikaze`：语义裁判 `pass`（未混入社区内容且准确指出官方规则书未规定叠加次序），但 `finalize_rule_evidence` 选了 `conflict` 而非题目预期的 `insufficient`（`issues: ['resolution']`）。
- 低推理力度（`effort: low`）下的盲测模型瑕疵 2 项：
  - `cabo-blind-2`：3 条规则已全部召回，但仍将“原三张以为都是 6 翻出 1 张 7”误读为摸到 7 去换三张 6；
  - `cabo-blind-4`：漏召回 `ruling.kamikaze-community`（`bgg-3562421`）与 `cabo.kamikaze`，且把神风组合 0 分与喊停者 60 分的计分归属表述颠倒。

## 复现和权限

用后台开发环境设置既有资料库和编译器路径，执行 `python scripts/eval.py --level l1 --backend <后台工作树>`。支持单独选择 `l2`、`l3`、`all` 和 `--game`。L3 测试发布须显式传入 `--allow-test-corpus`。离线合并使用 `--level l3 --game <id> --summarize <首轮日志> <重试日志>`，不调用模型。本次全量复测逐题实答与判分依据留在后台被忽略的 `.local/full-l3-final.jsonl` 与 `.local/full-l3-final-retry.jsonl`，未写入仓库。
