# codexU v1.6.0

codexU v1.6.0 正式接入 Google Antigravity、跨 Runtime「全部」汇总模式、去混杂 4 视角推理诊断、Codex 与 Antigravity 双端共享 AI 阅读样式画廊，并将内置配色图库扩展至 12 套。

## 主要更新

- **Google Antigravity 完整支持（macOS）**：通过隔离 `agy usage --json` 读取多配额分组（5h/7d），增量去重聚合 `~/.gemini/antigravity*` 本机 transcript 与只读 `conversation_summaries.db`，覆盖热力图、模型趋势、项目/工具/Skill 排行、4 列任务看板、羊毛进度与统一 AI 领导力评分。
- **「全部」跨 Runtime 汇总与一体化会员顶栏（macOS）**：启动自动检测本机已安装 Runtime，多端可见时默认展示「全部」汇总（指挥半径 + 并列多端配额环 + 合并 Token 摘要）并同步菜单栏；顶栏采用按真实订阅档位分级材质的一体化幽灵按钮，支持右键与设置手动标定。
- **推理性能 4 视角诊断与去混杂降智监测 v2（macOS）**：新增首页「今日推理脉搏」仪器带与 4 张堆叠诊断卡（耗时与流速散点、思考 Token 占比与等效费用、上下文分桶期望基线 + LOO 28 日基线去混杂 24h 降智监测、上下文负载与掉缓存耗时倍率）。
- **AI Reader 双端启动器与共享「阅读样式」画廊（macOS）**：标题栏升级为统一 `Reader` 双状态点快捷浮窗，菜单栏提供单行紧凑双端快捷条，3 列书笺画廊桥接本机 `@easyuseai/codex-md-reader`（`≥ v0.3.0` 同时支持 Codex 与 Antigravity 独立客户端，不含 Antigravity IDE），支持 2 秒内双端同步热切换、旧版升级引导与按客户端隔离的优雅重启确认。
- **羊毛进度与双平台最新共享定价**：各 Runtime 按专属订阅档位采用平滑对数刻度与月末预计（自动识别 API 按量计费账号），同步更新 GPT-6.3/6.2/6.1、Claude 5.5/Fable 5.2 与 Gemini 4 全系价目表。
- **12 套 Liquid Glass 配色图库、项目任务视角与可视化更新窗口**：macOS 与 Windows 同步扩展至 12 套内置配色及悬浮流光艺术底画；macOS 新增「按状态 / 按项目」双视角任务看板与原生 GitHub Release 更新说明弹窗。

## 验证

- 全局内存风险门禁（`make memory-risk-check`）及全局风险清单人工复核 PASS。
- 本地 macOS 打包门禁（`make release-package VERSION=1.6.0`）完成 `arm64` / `x86_64` 双架构编译、全量回归自测（含数仓 11 套件、Antigravity、跨端汇总 7 套件、双端 AI Reader、12 套配色、羊毛进度、推理性能与 Claude 大文件峰值 RSS 探测）、DMG 校验、挂载、Mach-O 架构与 ad-hoc 签名校验 PASS。
- Windows x86_64 MSI / NSIS 安装包由 [GitHub Actions 构建与隔离安装验收任务 50664006893](https://github.com/shanggqm/codexU/actions/runs/50664006893)（Windows 源码 `a906254403c7723310df650568b29e278c45bb15`，程序 SHA-256 `1ccea20b2ae048ca02014bb3bc40e916f8dcd100fd0e4fda7df15468b53d1f54`）产出，两个独立一次性 runner 通过全新安装、升级、数据保留与卸载验证；跨平台 4 安装包 + 4 份 SHA-256 汇总核对 PASS。

## 签名与边界

macOS 安装包为 **ad-hoc 签名，未 notarize**，首次启动需在“隐私与安全性”手动放行。Windows MSI / NSIS 为 **NotSigned**，未做 Authenticode 签名。

## 安装包与 SHA-256

```text
83d880c5cdd49fcbf3714742d68b537c5f4ee60ea1147010690500125fd533aa  codexU-1.6.0-mac-arm64.dmg
4824cfd954cb96ec4299030b1742e43208b44e335e788c74bca47ac3fa0e69b6  codexU-1.6.0-mac-x86_64.dmg
77d276490b77ba0efbba7798efdb2a84243b6f7895c267338a26235a368600c6  codexU-1.6.0-windows-x86_64.msi
3387fc99435877987ab0ad81b72766d3f45c41c1117716f1bee898bff68a0c29  codexU-1.6.0-windows-x86_64-setup.exe
```
