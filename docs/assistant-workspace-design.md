# AI 助手界面

助手架构见 [当前实现与源码入口](system-architecture.md#assistant-current) 和 [助手交互与验收](system-architecture.md#assistant-target)。下文保留各阶段的界面设计与验收记录。

2026-10-19：通用助手不以桌游目录为进入条件。没有可用目录或目录加载失败时，
共用模式菜单禁用知识库选项，仅悬停/长按显示原因；紧凑上下文面板同样禁用知识库
及当前桌游资料开关。已保存的仅知识库偏好不被覆盖，通用请求临时采用智能模式且
不传入当前桌游知识开关，资料恢复后恢复原偏好。复用现有控制器、请求和流式协议，
没有新增 AI 框架或改动供应商 API。catalog_availability_test.dart 验证无资料时
实际输入、发送、模拟回复、禁用项悬停提示与偏好恢复，不代表真实供应商调用验收。

本次实现对应用户确认的 AI 助手视觉预览，代码基线为 `647c587`，分支为 `codex/ai-workspace-polish`。工作在独立 Git worktree 中完成；原工作区的分支、未提交文件、运行实例和 `8081` Web 服务不参与本次修改。

## 界面与操作

- 桌面消息区与输入区共用居中的阅读宽度，空会话使用简短欢迎标题及三个快捷问题。只有启用当前桌游资料时显示游戏名称。
- 快捷问题填入草稿并聚焦，用户确认后发送。缺少模型时保留草稿并提示选择模型。
- 输入框下方左侧为回答模式，右侧只显示模型名与发送操作；模型使用主题字体 14 / 500，不在概要中重复强度。窄窗口和放大字体时重排，避免压缩文本。Enter 发送，Shift+Enter 换行，输入法组合输入时不截获 Enter。
- 模型弹层复用现有 `/models` 获取、白名单及模型能力目录；模型、该模型适用的推理强度、标准/快速服务等级集中显示。界面隐藏“自动”和“无”，沿用现有配置归一化及请求映射，不宣称中转站实际执行了指定强度。
- 在桌面窄面板点击会话标题打开历史抽屉，标题箭头随开合变化；页头新增新会话按钮。创建失败保留当前会话并提示重试，成功后切换到新的独立草稿。抽屉原有分类、切换、删除及保存错误状态继续使用。
- 语音转文字保留麦克风入口；紧凑界面的会话菜单保留语音模式、上下文及清空操作。实时语音尚未配置时仍显示真实不可用原因。
- 桌面空会话自动聚焦，手机新建会话不主动唤起键盘。桌面使用独立麦克风，听写时发送键禁用。手机保留长按听写。草稿超过可见行数后，两端都能展开编辑。
- 手动停止已发出的请求时，若尚无正文，保存可重试的“已停止生成”提示，并隐藏复制和朗读。已有正文时保留内容，只显示确实收到的来源。提交问题前取消不会请求模型，主动切换或新建会话会保留原请求，返回时显示已收到的内容。
- 规则依据栏默认展示前三份游戏资料，可展开全部。引用按资料路径或标识匹配本地资源，PDF 沿用引用页码。网页链接可复制或通过系统打开，打开本地资料时显示加载进度。

## 代码边界

`lib/ui/shared/assistant/assistant_presentation.dart` 提供欢迎区和输入框；`model_selector.dart` 给公共 `AssistantModelMenu` 提供服务、模型和皮肤按钮。服务列表勾选当前项，视口宽度小于 600 逻辑像素时，模型搜索框不会主动请求焦点。展示过渡使用 `app_ai_assistant` 的动画组件。草稿和阅读位置保存在会话状态中，桌面和紧凑页面各自负责布局。

桌游和公共默认页共用 `AssistantHistoryView` 与 `showAssistantHistorySheet`。桌游通过 `presentAppModal` 管理抽屉路由，保留皮肤背景和删除确认。桌面按 Esc 优先关闭右侧浮层，再次按下可关闭历史筛选，即使焦点已回到输入框。公共默认页记住用户主动关闭资料栏的选择，切换账号时重置。

所有组件继承已有主题与打包字体，没有引入图片替代控件、新字体或动画依赖。首次进入历史消息及会话切换不重播消息入场；真实新增消息只做一次淡入/轻移，流式增量立即更新。减少动画设置将展示动画时长归零。

## 参考与复用

- [Open WebUI v0.11.0 MessageInput.svelte](https://github.com/open-webui/open-webui/blob/v0.11.0/src/lib/components/chat/MessageInput.svelte)：参考统一输入工具区及请求中控件反馈。其实现使用 Svelte/TypeScript，不能作为 Flutter/Dart 控件直接引入。本次没有复制源代码或引入其依赖；发送、取消、语音和持久化复用本工程现有代码。
- [Fluent 2 motion](https://fluent2.microsoft.design/motion)：参考短距离、用途明确、快速收敛和减少动画原则。
- [Flutter 性能实践](https://docs.flutter.dev/perf/best-practices)：使用隐式动画和现有组件，避免对聊天列表整体做重复过渡或模拟打字速度。

本次属于 UI 交互调整，没有变更 AI 协议、Agent 编排、重试策略或知识库处理，没有新增外部依赖、复制代码或改变许可证要求。

## 验收

自动化验证入口：

```text
flutter analyze --no-pub
flutter test --no-pub
```

重点用例：桌面/紧凑界面窄窗口及 125% 字体；快捷问题仅填入草稿；无模型时草稿保留；Enter/Shift+Enter；新会话与草稿恢复；模型能力选项和服务等级保存；弹层随窗口、键盘重排；历史切换与迟到 Run 隔离；创建失败可重试；减少动画。

真实生产 Widget 的截图由测试中的可选捕获入口生成，使用打包字体。截图验证不代表 Windows 原生渲染、浏览器运行性能或 Android 真机结果。原生三端实测及帧耗时分析须在对应运行环境进行，不能以 Widget 测试替代。

2026-10-01 验证记录：`flutter analyze --no-pub` 无问题；全工程 `flutter test --no-pub` 的 254 项测试通过。新增布局用例覆盖 `320×600`、`736×700`、`1280×800`、`1920×1080` 和 `125%` 字体；紧凑界面同时覆盖中文、英文、300 dp 键盘及窗口缩小，流式用例使用可取消的受控服务验证部分答案保留。减少动画及流式增量不重播入场有独立测试。本分支 Windows x64 Release（2.1.0+22）本地构建已通过，并核对 EXE 版本、x64 PE 标记、Flutter 运行库、插件及 data 目录。产物位于本工作区 build/windows/x64/runner/Release，完整目录约 228.5 MiB。独立工作区已登记为 build-only，配置为 C:/Users/win10/.codex/skills/flutter-release-publisher/profiles/board_game_agent_ai_workspace_polish.json；未生成安装包或上传。未验证原生三端运行性能和真实服务商请求。

## 回答模式与输入工具区简化

桌面工作台的标题徽标显示当前范围和回答模式。点击工作台或手机顶栏标题可以打开回答设置。桌面窄面板的标题保留历史抽屉入口。[回答设置菜单](../lib/ui/shared/assistant/assistant_context_menu.dart)提供“知识库”和“智能补充”两种模式，通用模式还可切换是否参考当前桌游资料。模式保存时显示进度并禁止重复选择；保存异常恢复原模式、提示重试，通用和桌游模式仍独立保存。

输入区右侧只显示模型名，统一继承打包字体并使用 14 / 500；推理强度及标准/快速仍能在模型面板中设置，隐藏概要文字不改变请求配置。中文和 English 切换沿用本工程文案体系。

桌面和手机通过 `AssistantRecordingBanner` 展示录音状态和实时转写，可直接停止录音。会话内搜索复用 `showAssistantMessageSearchDialog`，支持清空、匹配计数、关键词高亮和回车定位第一条。桌游负责弹窗路由，在跳转前校验当前会话。

顶栏与输入栏共用 `showAssistantContextMenu`。底层 `showAssistantContextPopover` 根据入口位置、键盘和安全区决定菜单朝向，保留输入框焦点，支持 Esc 和点击外部收起，并遵循系统减少动画设置。升级 Flutter 时回归菜单定位、键盘、125% 字体和保存异常。

新增验收：桌面页头无更多菜单；概要模型字体与强度隐藏；320 / 736 / 1280 宽、125% 字体的菜单边界；Esc 和点击外部收起；实际偏好保存、重复选择禁止、失败回滚和重试；通用模式不会改写桌游模式。

本次最终静态检查无问题，全工程 270 项测试通过。Windows x64 和 Web JavaScript Release 已重新构建（2.1.0+22）；浏览器实际检查了 1100 × 800 / 1280 × 800 的桌面菜单，以及紧凑布局，独立预览使用 8084。截图与验收不代表真实 AI 服务调用或原生 Windows/Android 帧率测试。知识库模式仍使用当前会话绑定的资料边界；通用会话未绑定资料时，原工作流继续报告知识库不可用，不会把模型生成内容标为知识库证据。

## 2026-10-02 功能补全与审查

模型弹层改为自然内容高度，空状态的 Center 也按内容收缩；修复列表与设置区域对齐。历史列表增加明确的删除图标、确认、进行中及失败重试，删除后清理已移除会话的 Run、草稿与滚动缓存。桌面增加复制回答，不可用朗读不再显示；模型主配置写入成功后才发布，失败保持旧选择。

完整审查、未完成缺口、参考源码和回滚边界见 [AI 助手功能审查](assistant-audit-2026-10-02.md)。历史删除行为同步记录在 [会话抽屉](assistant-conversation-drawer.md)，尺寸约束同步更新。

最新源码静态检查无问题，全工程 **279 项测试通过**，覆盖 320/1280 宽的空模型提示高度、单模型空白、删除取消与失败重试、重启恢复、迟到生成隔离、复制和配置保存失败。浏览器验证了历史删除入口、确认和取消，未删除已有聊天。

本轮较早一版 Windows x64 与 Web JavaScript Release 构建成功（2.1.0+22）；Windows 核对了 0x8664、运行库及 data/app.so，完整目录约 229.1 MiB。之后浏览器发现未配置模型的空状态仍撑满，已经修复并加入两项回归。**用户要求不用再构建，已停止最后一轮 Windows 构建，也不再启动 Web 构建，因此现有产物尚未包含这最后一处空状态高度修复。** 原始工作区和 8081 预览不受影响。现有运行中的独立工作区 EXE 保留到本工作区 build/windows/board_game_agent.running-20261002012329.exe，没有关闭程序；重新构建得到的新 EXE 使用原产物路径。

本次没有验证真实 AI 服务商请求、Android 真机或 Windows 原生 GPU 性能。Web 标准 JavaScript 构建通过，现有第三方依赖的 Wasm 预检查和 Cupertino 字体警告仍在，不宣称 Wasm 支持。

## 合并到 develop（2026-10-02）

独立分支提交 `32fb0c5` 后合并到 develop 的移动端卡片重构基线 `917810c`。保留 develop 的 ContentCardStrip、GameContentCard、主题配色和卡片尺寸，将内容入场、封面 Hero 与收藏确认反馈整合到新结构；收藏按钮允许沿用资料库的 tonal 样式。两边测试入口均保留。

合并结果验证：`flutter analyze --no-pub` 无问题，`flutter test --no-pub` **280 项全部通过**，差异空白检查通过。用户要求不再构建，合并后未重新构建 Windows/Web，也未推送远端。原工作区的附件目录保留，不纳入提交。

## 发送期间的选项与设置定位

- 共享输入区在生成过程中保留回答模式、模型、推理强度和服务等级的修改入口；菜单内提示“下次发送生效”，不以通知覆盖输入控件。重复保存仍由各选择器的保存状态阻止，失败保留旧模型并允许重试。
- `sendPrompt` 在发送入口捕获不可变配置和回答模式。当前流式请求、合成阶段、终态和持久化 Run 的模型信息均来自该配置。模型选择路径使用 `forNextRun` 保存，不取消活动请求或清空它的真实轨迹；下一条请求使用已保存的新配置。设置页完整服务配置仍沿用原有失效边界，不新增请求协议或第二套聊天状态。
- 模型空状态提供“前往 AI 设置”。桌面外壳切换设置页，紧凑端使用 `/settings/ai` 路由；共用 `SettingsSectionFocus` 自动滚动到 AI 区域并高亮三秒，紧凑端同时展开该区域。高亮绘制在前景，不改变卡片对齐与尺寸，并遵循减少动画设置。
- 继续复用现有 Flutter PopupMenu、Navigator 和配置保存队列；定位直接采用 [Flutter Scrollable.ensureVisible](https://api.flutter.dev/flutter/widgets/Scrollable/ensureVisible.html)。输入工具区参考现有的 [Open WebUI v0.11.0 MessageInput.svelte](https://github.com/open-webui/open-webui/blob/v0.11.0/src/lib/components/chat/MessageInput.svelte)，其 Svelte/TypeScript 运行时不能直接用于 Flutter，本轮未复制代码或引入外部依赖。
- 回归包含：活动流中切换模型与模式、原流继续完成且保留原模型轨迹、下一条请求配置、停止生成、模型保存失败，以及 320/1280 的桌面入口和 320/390 的紧凑路由展开与高亮。桌面工作区、移动首页和会话抽屉的 120 项回归全部通过，静态检查无问题。WebDAV 和 AI 请求验证均使用测试替身；Windows/Android 原生与真实服务未实测，现有构建产物未改变。按用户要求，后续不生成或交付测试渲染图。

资料源界面的重构见 [资料源与连接界面](resource-source-settings.md)。

## 紧凑输入区

Android 和紧凑 Web 使用一行工具栏：回答模式仅保留图标，名称在 Tooltip、无障碍标签与菜单中提供；模型单行显示，完整名称仍在选择器中可见。模式和主按钮保留 48 dp 触控区域。桌面输入区可用宽度小于 370 dp 或文字放大时也使用该布局。

主按钮在空草稿时录音、有草稿时发送、录音时停止录音、生成时停止回复。录音状态优先于已识别文字，避免点击停止时误发送；有草稿时长按可启动语音。主按钮的紧凑 Tooltip 不捕获长按，保留悬停和语义说明。继续复用原有语音错误提示、草稿、发送、取消和下一次发送配置边界。

交互参考 [Open WebUI v0.11.0 MessageInput.svelte](https://raw.githubusercontent.com/open-webui/open-webui/v0.11.0/src/lib/components/chat/MessageInput.svelte) 的输入、录音和活动请求状态分离。其 Svelte/TypeScript 和浏览器录音接口无法直接用于本 Flutter 工程，保留项目已有 SpeechService 与控制器，不复制源码、不新增网络服务或依赖。

布局与交互测试覆盖 280/320/390/430 dp、中英文、1/1.5/2 倍字号，以及录音识别期间停止、长按录音、发送和生成时模式菜单。测试使用语音替身，未在真实 Android 麦克风上验证。主题区分度调整见 [紧凑界面对比度](compact-interface-contrast.md)。

## Markdown 展示与朗读（2026-12-12）

应用和公共包 `app_ai_assistant` 同步锁定 [flutter_markdown_plus 1.1.0](https://pub.dev/packages/flutter_markdown_plus/versions/1.1.0)（BSD-3-Clause）。`message_bubble.dart`、公共包的 `lib/src/assistant_markdown.dart` 及 `markdown_document_screen.dart` 复用其 `MarkdownBody` 和 `MarkdownStyleSheet`。该版本要求 Flutter ≥3.35、Dart ^3.9，依赖 Flutter、markdown、meta 和 path。升级时两仓一起验证分块复用、最终正文选择和表格布局。Web 远端构建前需从公共包已提交的源码重新生成 `packaging/ci/shared-packages.*`。

公共服务 `app_ai_assistant_services` 的 `AssistantSpeechText` 使用 [markdown 7.3.1](https://pub.dev/packages/markdown/versions/7.3.1)（BSD-3-Clause，依赖 args 和 meta）的 `Document` 解析语法树，仅转换朗读文本。裸网址按中英文标点处理，避免吞掉后续规则。升级时复查表格、脚注和自动链接解析。步骤提示跟随应用语言，Windows 仍沿用现有朗读禁用策略。

## 回滚

本次改动保留在独立分支和 worktree 中。尚未合并时原分支不受影响；合并后可回退该界面变更。配置和会话存储格式均未升级，不需要数据迁移。
