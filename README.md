# codexU

codexU 是一个使用 Swift 构建的 macOS 菜单栏与桌面应用，用来统一查看 **OpenAI Codex / ChatGPT Codex**、**Claude Code** 和 **Google Antigravity** 的额度窗口、token 用量、月度等效价值（羊毛进度）、推理性能、今日任务与本机 AI 领导力。它把高频关注的信息收进菜单栏和 Liquid Glass 主窗口里，帮助你快速判断剩余额度、重置时间、模型体感状态、当天工作进展，以及一个人正在调动多少 AI 劳动力。

项目另提供基于 Tauri + Rust 的 [Windows 适配版](docs/WINDOWS.md)，覆盖 macOS 版中 Codex 相关功能的子集。下文功能与操作说明以 macOS 版为主。

![codexU 多端汇总模式、顶栏一体化会员等级按钮与用量趋势](docs/screenshot-all-runtimes-overview.png)

## 全网首推：AI 领导力评估模型

- **一眼看懂 AI 组织规模**：主视觉同时展示领导力得分、28 天领导 Agent 数、AI 工时和峰值并发；轨道节点随今日 Agent 动态运行。
- **不是靠 token 刷分**：只使用本机可验证或可推导的 Agent 生命周期、父子关系、并发与自主运行证据；不可靠的成本、交付和估算区间不进入得分。
- **Codex + Claude Code + Antigravity 三端合并评估**：AI 领导力衡量的是你调动的完整 AI 劳动力，不按 Runtime 拆分，也不把跨项目峰值简单相加。
- **从“碳基牛马”到“人类最强者”**：七级徽章、固定 0–100 等级进度与指挥半径动效，让得分既可解释，也有鲜明的个人成长标识。
- **本地优先、隐私优先**：评分全程在 Mac 本机完成，不上传 usage、线程、路径、日志或账户数据。

![codexU AI 领导力评估模型详情视图](docs/screenshot-v1.2.0-ai-leadership.png)

[产品官网](https://shanggqm.github.io/codexU-site/) · [下载最新版本](https://github.com/shanggqm/codexU/releases/latest) · [English](README.en.md)

## 界面截图

### Google Antigravity 多组配额、羊毛进度与任务看板

![codexU Google Antigravity 视图：多配额分组、羊毛进度与任务看板](docs/screenshot-antigravity-wool.png)

### Codex 四档羊毛进度与推理性能（耗时与流速）

![codexU Codex 四档羊毛进度与推理耗时流速散点图](docs/screenshot-codex-inference-overview.png)

### 推理性能：思考 Token 占比与单次调用明细

![codexU 推理性能：思考 Token 占比与悬停明细](docs/screenshot-inference-reasoning-share.png)

### 推理性能：24h 时段表现、降智监测与上下文缓存负载

![codexU 推理性能：24h 时段与降智监测、上下文负载与缓存命中影响](docs/screenshot-inference-drift-context.png)

### UI 主题集成：12 套 Liquid Glass 配色图库与「Codex 阅读样式」书笺画廊

![codexU 12 套内置 Liquid Glass 配色图库与 Metal 悬浮流光画卷](docs/screenshot-palette-gallery-12.png)

![codexU Codex 阅读样式 3 列书笺画廊](docs/screenshot-codex-reader-gallery.png)

## 适合谁

- 经常使用 OpenAI Codex、Codex CLI、Claude Code 或 Google Antigravity（App / CLI / IDE）的开发者。
- 同时订阅多个 AI 编码工具，希望在一个入口横向对比剩余额度、会员档位、月度回本进度与总消耗的人。
- 关注模型实测耗时、思考占比、时段波动（降智风险）与上下文缓存命中的重度用户。
- 想在桌面快速查看多端 AI 工作状态、切换 Codex 主题与阅读样式，减少反复切浏览器或终端的人。

## 核心功能

### 多端聚合、「全部」模式与一体化会员顶栏

- **自动检测 +「全部」跨 Runtime 汇总模式**：默认通过 O(1) 本地路径探测自动识别本机已安装/使用的 Agent（Codex / Claude Code / Antigravity），也可在设置页自定义可见范围或一键恢复自动检测。可见 Runtime ≥ 2 个时，顶栏最左侧自动展示「全部」并默认进入，菜单栏图标、瓶颈额度与 Popover 顶部汇总条同步跟随。
- **一体化会员等级幽灵按钮**：顶栏去除外托盘与内部套娃胶囊，每个 Runtime 以独立幽灵按钮承载「图标 + 名称 + 会员短标」，并按真实档位量级（而非字面词）映射 6 套固定材质色阶与轻量静态光学底纹——旗舰顶配（香槟金 + 菱星 + 仅激活态低频斜向流金扫光，如 Codex `PRO` / Claude `20X` / Antigravity `ULTRA`）、高阶倍增（紫晶，如 `PRO 100` / `5X` / `TEAM+`）、个人标准（钴蓝，如 `PLUS` / Claude `PRO` / Antigravity `PRO`）、团队/企业席位（方圆冷铂/铂青 + 建筑微标）、按量计费（青绿虚线 + 等宽 `API` / `PAYG`）与免费/未识别（素面雾灰）。支持 Codex 官方自动识别、Antigravity 配额结构推断，并可在顶栏**右键菜单**或**设置页**随时手动标定，同时联动「全部」模式下方三环卡片左上角标签；流金扫光仅在当前激活的旗舰按钮且主窗口聚焦、能耗正常时低频触发，未激活按钮零动效层以节省开销。
- **并列多环、缓存命中率与跨端归并**：「全部」模式顶部保留左侧 AI 领导力，右侧上方并列展示 2–3 张等高独立配额环卡片（跨平台额度绝不相加或平均，点击整卡直达对应单端），下方汇总今日/近 7 天/累计 Token（内嵌缓存命中率百分比，悬停显示各 Runtime 贡献拆分），Tab 行右侧常驻本月估算总额；今日任务、项目排行（按规范路径跨端合并）、Skill TOP20、工具 TOP20 全部支持跨端归并；用量趋势面积图支持 `按模型 | 按 Runtime` 切换。

### Google Antigravity 深度支持（macOS）

- **官方多组配额读取**：通过隔离、带超时保护的本机 `agy usage --json` 读取多配额分组，默认主显 `Gemini Models` 的 5h / 7d 窗口，环下摘要卡展示第三方模型组（`Claude and GPT models`）最低剩余比例，支持悬停全量明细与点击切换主环检视；Workspace 无独立桶、仅周桶或未安装 `agy` 时优雅降级为本机统计，绝不伪造 `0%`。
- **三目录去重本地数仓**：统一读取 `~/.gemini/antigravity`、`~/.gemini/antigravity-cli` 与 `~/.gemini/antigravity-ide` 的 `transcript.jsonl`（互斥输入/缓存口径并计入 `CHECKPOINT` 压缩调用）及只读 `conversation_summaries.db`，覆盖 180 天热力图、按模型分色面积图、精准工作区项目排行、工具与 Skill 统计、4 列只读任务看板，并完整汇入跨端 AI 领导力评估。

### 首页推理脉搏条与「推理性能」多视角观测面板（4 卡诊断）

- **首页常驻「今日推理脉搏条」（Inference Pulse）**：紧贴顶部概览下方，无需切 Tab 即可实时扫视当前模型的运行体感——包含状态徽章（推理正常 / 关注 / 高风险 / 拥堵 / 低思考档）、可切换的模型 × 强度下拉菜单、相对 28 日基线的**近期律动 EQ 频谱条**、流速 / P50 / 思考占比及掉缓存慢倍提醒；点击整条直接进入「推理性能」详情并锁定对应组合。
- **独立「推理性能」Tab（4 卡竖向诊断）**：位于「用量趋势」之后，顶部统一提供 `今日`（默认）、`7 日均`、`28 日均` 切换与窗口调用摘要（「全部」模式诚实标注 `覆盖：仅含 Codex`；Claude Code 与 Antigravity 暂未记录完整调用耗时，显示诚实不支持说明），下方平铺 4 张诊断卡片：

1. **推理耗时与流速**：按「模型 × 推理强度」展示本机实测散点图，横轴为完整调用耗时 P50 并以须线延伸至 P90（上限为最大 P90 的 1.4 倍），纵轴为输出 tokens ÷ 完整耗时，支持单一超高吞吐离群点的顶部断轴槽位；今日气泡面积表达调用数，7/28 日表达记录覆盖期内日均调用数（非 Session/工具调用数）。
2. **思考 Token 占比**：按模型分组、推理强度升序展示横向双段堆叠条（深色为思考 token、浅色为可见输出），支持 `占比 %` 与 `次均 tok` 切换；悬停披露单次思考 P50/P90、思考触发率、可见交付吞吐与按模型标准输出单价估算的思考等效费用。
3. **时段表现与降智监测**：锁定单一「模型 × 推理强度」组合，顶部提供一行状态结论条（正常 / 关注 / 高风险 / 低思考档 / 样本不足），上区展示本地时区 24h 时段分布（支持 `降智风险 / 流速 / P50` 切换并标注美区工作参考时段与低样本 `<15` 虚线），下区展示共享横轴的「流速 + 思考占比」双轨行为趋势（支持 `跨日 / 今日分小时` 切换，区分拥堵变慢与思考退化）。
4. **上下文负载与缓存**：左侧按单次 `input_tokens` 分为 5 档（`<32K`、`32–64K`、`64–128K`、`128–200K`、`200K+`）观测 P50/P90 耗时或流速衰减及迷你分布环；右侧基于 `≥32K` 输入对比高命中（≥80%）、部分命中（20–80%）与掉缓存（<20%）的耗时放大倍率。

> 所有推理样本仅保留去重聚合字段于本机 `~/Library/Application Support/codexU/inference-performance-v1.json` 及数仓，不保存 prompt、回复或路径，也不冒充 TTFT 或可见文本解码 TPS。

### 分端羊毛进度与三端共享定价

- **分 Runtime 专属订阅档位与平滑对数刻度**：单端概览在 Token 三卡下方展示本月 API 等效价值与回本进度，针对不同工具采用专属刻度——Codex（`Plus $20` / `Pro 100` / `Pro 200` / `Pro 500`）、Claude Code（`Pro $20` / `Max $100` / `Ultra $200`）、Antigravity（`AI Pro $20` / `Ultra 5× $100` / `Ultra 20× $200`）；使用统一平滑对数标尺（`log1p`）与动态参考上限（`$10K` 起按档自动上扩），避免低档挤成一团或高消耗顶满。
- **月末节奏预计与 API 按量模式**：悬停主金额可查看自然月累计、月末预计（月初前两日自动用近 30 天节奏平滑）、近 30 天累计及四项 Token 构成；识别到明确的按量计费账号（如 Codex `apiKey` / Bedrock / GCP / `usage_based`）时自动切换为「本月 API 估算」，不再误导为订阅回本。
- **最新三端共享价目表**：macOS 与 Windows 共享 `Resources/model-pricing.json`（详情见 [docs/MODEL_PRICING.md](docs/MODEL_PRICING.md)），覆盖 GPT-6.3/6.2/6.1/6/5.6（含 >272K 长上下文与 Fast/Ultrafast/Batch 倍率）、Claude Fable 5.2 / Opus 5.5 / Sonnet 5.5 / Haiku 5.5（含 5m/1h 缓存写入独立计费与 Fast 倍率）与 Gemini 4 Carbon/Argon/Neon/Helium/Hydrogen；无专属条目时以 `≈` 显式标注参考估算。

### UI 主题集成：12 套 Liquid Glass 配色图库与「Codex 阅读样式」书笺画廊

- **12 套内置受控配色与 Metal 悬浮艺术画卷**：内置 **默认、青花瓷、故宫红墙、千里江山、敦煌飞天、蒙特雷曙霞、徽墨宣纸、银杏鎏金、绯樱晴岚、极光冰川、星穹靛金、暮海珊瑚** 12 套配色方案；主窗口标题栏右侧新增 **🎨 配色图库快捷入口**一键打开画廊，每张主题卡携带专属 Metal GPU 实时艺术底画（12 种 `artworkMotif`），悬停时丝滑流动，严格遵守窗口聚焦、未遮挡、低电量与减少动态效果门禁；社区配色经仓库审核、许可证校验与 CI 渲染验证后随包内置。
- **AI Reader 双端启动器与共享「阅读样式」画廊（macOS）**：在主窗口标题栏提供统一的 `Reader` 快捷浮窗（双状态点一眼呈现 Codex 与 Antigravity 独立客户端状态，不含 Antigravity IDE）、菜单栏浮窗提供单行紧凑双端快捷条，并提供独立 3 列「画意书笺卡」画廊窗口——桥接本机已安装的 `@easyuseai/codex-md-reader`（`~/Applications/Codex Reader/reader` 或全局 `cmr`，`≥ v0.3.0` 解锁 Antigravity，建议 `≥ v0.3.1` 以在 Antigravity 路由与子窗口中持续热刷新），支持浅/深色样张预览、单卡详览、阅读模式下 2 秒内双端同步热切换主题，以及旧版 `v0.1.x / v0.2.x` 兼容与升级引导；原生模式 ↔ 阅读模式按目标客户端独立确认并优雅退出，绝不静默强杀或静默安装外部组件。

### 额度、菜单栏、趋势、任务与原生体验

- **精准额度与重置次数**：按协议实际窗口时长识别 Codex 5 小时、7 天与月额度（如 Team 43800 分钟），自适应单环/双环布局；返回可用额度重置次数时在环下展示总数并悬停披露全部到期明细；Claude Code 支持本机 transcript 统计与可选 active `statusLine` 快照。
- **最近公开重置**：macOS 的 Codex 视图从 [GPT Resets](https://gpt-resets.com/zh-CN?ref=gh-codexu) 获取公开重置公告，按本地时间显示。点击查看原文，可在「设置 → 窗口」关闭。
- **状态栏三档透明显示**：提供简约、经典、丰富三档密度，支持已用量/剩余量方向切换（顺时针/左到右为已用，逆时针/右到左为剩余）、5h/7d/月与今日总 token 组合、精确单色模板图标自动适配菜单栏深浅；环形粒子动效按前后台焦点、省电悬停、低电量、温控与“减少动态效果”自动启停。
- **用量趋势、项目排行与 Skill/工具 TOP**：支持 180 天每日热力图、Top 8 + 其他模型分色面积图（30/60/90/180 天、Token / 费用双口径、总用量虚线）、近 7 天与全部项目排行，以及工具调用与 Skill 加载 TOP20。
- **今日任务双视角看板（状态 / 项目）**：支持在 **「按状态分列」**（Codex：最近活跃/待继续/定时/今日归档；Claude Code：进行中/待处理/计划中/已完成；Antigravity：运行中/待继续/定时/今日归档）与 **「按项目分组」**（3 列项目卡片视图，定时任务固定于最右列首行）之间一键切换，仅存在有效 Session Deep Link 的卡片呈现可点击交互。
- **原生窗口、排版微调、快捷键与可视化更新提醒**：遵循 macOS HIG 语义化字体规范（默认 13pt / Regular 并提供设置页四级字号与四级字重双滑杆，自动适配系统“粗体文本”），支持 820pt 起自由拉宽及 macOS 原生全屏、关闭主窗口后后台保留菜单栏图标、默认 `Command + U` 全局唤起（支持自定义与独占冲突检测）；GitHub Release 检测到新版本时弹出原生 Liquid Glass 更新说明窗口（结构化展示更新日志，支持一键下载匹配架构 DMG、24 小时稍后提醒或跳过该版本），绝不静默下载安装。

## 快捷键和操作

- `Command + U`：默认显示或隐藏主窗口，可在设置中自定义（需至少两个修饰键且包含 Command 或 Control，自动拦截高风险系统快捷键与独占冲突；录制时按退格清空、按 Esc 取消）。
- 顶栏 Runtime 一体化幽灵按钮：**左键**在「全部 / Codex / Claude Code / Antigravity」间切换；**悬停**查看完整会员档位与数据来源；**右键**直接切换「自动检测」或手动指定该端会员等级。
- 顶栏 `Reader` 按钮与 `🎨` 配色按钮：前者打开双端迷你画卷浮窗，一键启动/唤起 Codex 或 Antigravity 独立客户端、同步热切换共享阅读主题并直达「阅读样式」画廊；后者一键打开 12 套内置 Liquid Glass 配色图库。
- 菜单栏仪表图标：打开 Runtime 浮窗，查看顶部「全部汇总」条及各端额度/今日 Token 卡片，点击卡片直接打开主窗口并定位至对应视图，或快速打开设置与退出。
- 主窗口顶部刷新 / 设置按钮：手动刷新全量通道，或在设置中配置语言、外观、字体大小与字重（四级双滑杆）、配色图库、桌面端与共享阅读样式（Codex / Antigravity 默认启动方式）、可见 Runtime、各端会员等级标定、统计时区、状态栏预览、本地数仓维护及更新检查。
- 系统红黄绿窗口按钮：关闭、最小化或进入原生全屏（`⌃⌘F`）；关闭主窗口后可通过菜单栏图标或快捷键唤回，退出请使用菜单栏浮窗或 App 菜单。

## 首次安装：隐私与安全

codexU 目前通过 GitHub Release 的 DMG 安装包分发，不经过 Mac App Store。第一次打开时，macOS 可能会拦截，需要手动允许：

1. 打开 `codexU.app` 一次。如果系统提示无法打开，先取消弹窗。
2. 打开 **系统设置 > 隐私与安全性**。
3. 在 **安全性** 区域找到 `codexU.app`，点击 **仍要打开**。
4. 使用 Touch ID 或密码确认，然后点击 **打开**。

也可以在 Finder 中右键点击 `codexU.app`，选择 **打开**，再确认系统安全提示。

codexU 需要读取本机 `~/.codex/` 下的 Codex 数据；如果启用 Claude Code 或 Antigravity 统计，还会读取 `~/.claude/` 或 `~/.gemini/antigravity*` 下的本机 transcript、会话状态与缓存。如果 macOS 弹出文件或文件夹访问授权，请允许访问，否则小组件无法读取本机 usage、线程和自动化任务信息。

## 安装

### macOS

从 GitHub Release 下载与你的 Mac 芯片匹配的安装包：

- Apple Silicon：`codexU-<version>-mac-arm64.dmg`
- Intel：`codexU-<version>-mac-x86_64.dmg`

1. 打开 DMG。
2. 将 `codexU.app` 拖到 `Applications` 文件夹。
3. 从 `Applications` 打开 codexU。
4. 按上面的 **首次安装：隐私与安全** 步骤完成手动放行。

安装后，codexU 默认每天最多自动检查一次 GitHub Release 是否有新版本，并接收 beta 版本。该检查只读取公开 Release 元数据；发现新版时会打开浏览器下载 DMG 或查看 Release 页面，安装仍由你手动完成。可以在设置窗口的系统区关闭自动检查，或手动点击“检查更新”。

### Windows

从 [v1.6.1 Release](https://github.com/shanggqm/codexU/releases/tag/v1.6.1) 下载 Windows x86_64 安装包：

- MSI：`codexU-<version>-windows-x86_64.msi`
- NSIS：`codexU-<version>-windows-x86_64-setup.exe`

两种安装包任选其一，双击后按向导完成安装。安装前请先在本机安装并使用 Codex，以便生成用量数据。

当前 Windows 安装包未进行代码签名，首次运行时可能出现系统安全提示。每个安装包都提供对应的 `.sha256` 校验文件；校验方式见 [DISTRIBUTION.md](DISTRIBUTION.md)。

适配范围与贡献入口见 [Windows 说明](docs/WINDOWS.md)。

## 运行要求

### macOS

- macOS 13 或更新版本。
- 本机至少安装或使用过 Codex、Claude Code、Google Antigravity 之一（默认自动检测；使用 Codex 额度需登录 Codex 账户并至少运行一次以生成 `~/.codex/state_5.sqlite`）。
- Claude Code 统计为可选能力：历史 token 来自 `~/.claude/projects/**/*.jsonl`，额度需要本地 `statusLine` snapshot cache。
- Google Antigravity 统计为可选能力（macOS）：历史 token 与任务来自 `~/.gemini/antigravity*` 本机 transcript 与只读 `conversation_summaries.db`，官方 5h/7d 额度通过本机 `agy` CLI（`agy usage --json`）读取，未安装 `agy` 时仍可显示本机统计。
- 「AI 阅读样式」为可选能力（macOS）：需本机预先安装 `@easyuseai/codex-md-reader`（`~/Applications/Codex Reader/reader` 或全局 `cmr`；支持 Antigravity 独立客户端需 `≥ 0.3.0`，推荐 `≥ 0.3.1` 以支持 Antigravity 路由与子窗口主题热刷新，不含 Antigravity IDE）。
- 从源码构建时需要 Xcode Command Line Tools。

### Windows

- Windows 10/11（x86_64）；已在 Windows 11 验证，Windows 10 尚未实机验证。
- 本机已安装 Codex，并且已经生成 `%USERPROFILE%\.codex\` 下的本机数据。
- Windows 版本当前只支持 Codex；Windows ARM64 当前不在发布范围内。

## 从源码构建

```sh
make build
```

运行：

```sh
make run
```

安装到 `/Applications`：

```sh
make install
```

检查本机数据源输出：

```sh
make probe
```

## 打包 DMG

```sh
make release
```

`make release` 会按当前构建机器的架构输出安装包。也可以显式打包指定架构：

```sh
make release-arm64
make release-intel
make release-all
```

产物会写入 `dist/`，例如：

```text
dist/codexU-1.6.2-mac-arm64.dmg
dist/codexU-1.6.2-mac-arm64.dmg.sha256
dist/codexU-1.6.2-mac-x86_64.dmg
dist/codexU-1.6.2-mac-x86_64.dmg.sha256
```

Developer ID 签名和 Apple notarization 流程见 [DISTRIBUTION.md](DISTRIBUTION.md)。

## 数据来源

- **Codex 账户与额度**：按应用标识定位 ChatGPT/Codex（兼容新版内嵌 `codex-cli/CodexCLI.app`、`codex-cli/bin/codex`、旧版内嵌路径、标准 CLI 路径及 `~/.local/bin/codex` 回退），通过 `codex app-server` 的 `account/read`、`account/rateLimits/read`、`account/usage/read` 读取账户档位、滚动窗口与重置次数。
- **Codex 本机用量、任务与定时**：`~/.codex/state_5.sqlite`、`~/.codex/sessions/**/rollout-*.jsonl{,.zst}` 与 `~/.codex/archived_sessions/*.jsonl{,.zst}` 中的 `token_count` / 工具 / Skill 事件，以及 `~/.codex/automations/**/automation.toml`。
- **Claude Code 本机统计与可选额度**：`~/.claude/projects/**/*.jsonl` 中的 `message.usage`（区分 5m / 1h 缓存写入、`speed` 与 `service_tier`）与 `tool_use.name` / 显式 Skill attribution、`~/.claude/tasks/**/*.json`，以及可选 `~/Library/Caches/codexU/claude-code/statusline-snapshot.json`。不读取 Keychain 或 OAuth 凭据。
- **Google Antigravity 官方额度与本机统计**：隔离调用公开 CLI `agy usage --json` 读取多组 5h/7d 配额；增量扫描 `~/.gemini/antigravity`、`~/.gemini/antigravity-cli`、`~/.gemini/antigravity-ide` 的 `transcript.jsonl`（按 `conversation_id` 去重，互斥输入/缓存口径）与只读 `conversation_summaries.db`（工作区 URI、会话状态与主/子 Agent 关系，不读取 `preview` 或正文）。
- **推理性能 4 视角诊断**：从最近 28 天本机 Codex rollout 中识别完整模型调用，有界去重持久化至 `~/Library/Application Support/codexU/inference-performance-v1.json` 与本地数仓，支撑耗时与流速、思考占比、24h 时段与降智监测及上下文负载与缓存分析；不保存 prompt、回复或路径。
- **AI 领导力**：Codex 读取本机线程关系与 `task_started` / `task_complete` 结构事件，Claude Code 读取 `turn_duration` 与 Subagent 生命周期，Antigravity 读取主会话与 Subagent 推导区间；ScoreModel v1.3 只让事实或可推导区间计分，证据可信度独立展示。
- **羊毛进度与共享定价**：基于 `Resources/model-pricing.json`（详情见 [docs/MODEL_PRICING.md](docs/MODEL_PRICING.md)）对本机记录做 API 等效价值估算，不代表官方账单。
- **AI 阅读样式（可选）**：只读读取本机 `~/Applications/Codex Reader/` 或全局 `cmr` 的主题元数据与自带 WebP 画卷，切换阅读模式时按目标客户端桥接本机 `reader` / `cmr` 命令（Codex 与 Antigravity 独立客户端共享主题变量）。
- **更新检测**：默认访问 GitHub Releases API 读取 `shanggqm/codexU` 公开 release 元数据，并缓存于 `~/Library/Caches/codexU/update-check.json`。

更完整的数据口径、隐私边界和回退策略见 [RESEARCH.md](RESEARCH.md) 与 [SECURITY.md](SECURITY.md)。

## 常见问题

### codexU 是官方 OpenAI / Anthropic / Google 产品吗？

不是。codexU 是一个非官方的本地开源工具，仅在本机读取各 CLI / 桌面端公开协议与本地结构化日志。

### codexU 会上传我的线程、代码、凭据或 usage 数据吗？

不会。codexU 全程本地优先，不读取 OAuth 凭据或 Keychain 密钥，不保存 prompt / 回复正文 / 工具参数，也不向任何第三方服务上传 usage、线程、路径、日志或账户数据。自动更新检测仅请求 GitHub Release 公开元数据。

### 为什么显示的是剩余百分比，而不是绝对额度？

当前 Codex 与 Antigravity 官方本地接口暴露的是滚动窗口比例和重置时间，不暴露绝对配额数量，因此 codexU 展示各窗口的剩余/已用百分比。

### 为什么 Claude Code 和 Antigravity 顶栏没有自动显示精确会员等级？

Codex 的 `account/read` 会直接返回官方 `planType`，因此可以自动识别；Claude Code 的 `claude auth status` 不会暴露具体订阅档名（codexU 严守隐私红线，不读取 OAuth 凭据或 Keychain），Antigravity 的 `agy usage --json` 目前仅返回配额桶结构而不含套餐名称。你可以在顶栏**右键点击**对应按钮，或在 **设置 → Runtime → 会员等级标定** 中一键指定自己的真实档位。

### 为什么打开后部分统计仍在补全？

首页启动时会优先恢复紧凑快照 `home-snapshot-v2.json`（单文件 ≤ 256 KiB，不含正文与原始路径），额度和任务独立并行刷新。跨日首次打开时，会先立即可见昨日基线下的历史趋势、7 天/月度/累计用量与 7 天/28 天 AI 领导力，并诚实标注“截至上次同步 · 正在同步今日”，今日卡片与今日推理/领导力不展示虚假 0 或昨日值；随后立即只扫描当日活跃会话完成热点增量收敛。长期历史统一沉淀到本地增量数仓 `~/Library/Application Support/codexU/warehouse/v1/<root>/mart.sqlite`（单写者、15 分钟 UTC 聚合桶 + 35 天滚动明细、128 MiB 硬上限，支持 `.jsonl` 与 `.jsonl.zst` 压缩会话），静默期零写入，切时区与费率变更零重解析；设置页提供手动重建数仓与清理旧版 `usage-index/v1` 缓存入口。

### 支持 Intel Mac 吗？

支持。Intel Mac 下载 `codexU-<version>-mac-x86_64.dmg`。从源码打包时使用 `make release-intel`，或在支持对应 target 的机器上使用 `TARGET_TRIPLE="x86_64-apple-macos13.0"`。

## License

MIT. See [LICENSE](LICENSE).

## 关注公众号

如果你关注 AI 工具、Codex 使用经验和独立产品构建，欢迎扫码关注我的公众号。

<img src="docs/wechat-official-account-qr.png" alt="公众号二维码" width="220" />

## 用户交流群

扫码加入 codexU 用户交流群，交流使用经验、反馈问题，也欢迎一起参与开源共建。

<img src="docs/codexu-community-qr.jpg" alt="codexU 用户交流群二维码" width="320" />
