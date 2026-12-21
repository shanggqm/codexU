# codexU v1.6.1

codexU v1.6.1 修复了旧版 `@easyuseai/codex-md-reader` 启动报 `找不到主题「pine-dew」`、当前阅读主题状态误判以及外接 SSD 软链接 session 文件无法读取的问题，并适配 `@easyuseai/codex-md-reader v0.3.1` 的 Antigravity 动态主题热刷新。

## 主要更新

- **修复 `reader.css` 读取上限与旧版 AI Reader 启动报错（macOS）**：改为有界前缀读取 `reader.css` 首行（及有界尾读 `antigravity.log`），不再因真实 20–51 KB `reader.css` 超过 512 字节而恒定回退 `pine-dew`；修复旧版 `@easyuseai/codex-md-reader`（`v0.1.0 / v0.2.0 / v0.2.1`）启动报 `找不到主题「pine-dew」` 以及 `v0.3.x` 下主题高亮与热切换状态错位的问题。
- **补齐 `@easyuseai/codex-md-reader` 全版本兼容与冷启动竞态防护（macOS）**：统一按已安装 `themes/` 目录解析与校验主题（通用兜底 `misty-jiangnan`），兼容 `v0.1.0` 的 `install` + 无参 `start`、`< v0.3.0` 网页主题编辑器明确禁用与升级提示，以及启动首次探测完成前点击启动的占位值竞态；配合 `@easyuseai/codex-md-reader ≥ v0.3.1` 可在 Antigravity 路由切换与子窗口下稳定热刷新共享主题。
- **全面支持外接 SSD 软链接 session 文件与无 `agy` CLI 降级（macOS）**：新增带 `(st_dev, st_ino)` 目录循环防护与常规文件 `stat/fstat` 校验的软链感知遍历，支持 Codex（`state_5.sqlite` / `sessions` / `rollout-*.jsonl` / `automations`）、Claude Code（`projects` / `tasks`）与 Antigravity（`~/.gemini/antigravity*` / `brain/` / `transcript.jsonl` / `conversation_summaries.db`）的目录与单文件软链接；未安装 `agy` CLI 时仍可正常发现并统计外接 SSD 上的 Antigravity 本机用量与任务看板。
- **跨平台安装包同步更新**：同步提供 macOS Apple Silicon / Intel DMG 与 Windows x86_64 MSI / NSIS 安装包；本次 AI Reader 兼容与外接 SSD 软链接修复属于 macOS 实现。

## 验证

- 全局内存风险门禁（`make memory-risk-check`）及全局风险清单人工复核 PASS。
- 本地 macOS 打包门禁（`make release-package VERSION=1.6.1`）完成 `arm64` / `x86_64` 双架构编译、全量回归自测（含 AI Reader 全版本与 52 KB `reader.css` 回归、数仓 12 套件含外接 SSD 软链与循环防护、Antigravity 无 `agy` + 软链端到端自测、跨端汇总 7 套件与 Claude 大文件峰值 RSS 探测）、DMG 校验、挂载、Mach-O 架构与 ad-hoc 签名校验 PASS。
- Windows x86_64 MSI / NSIS 安装包由 [GitHub Actions 构建与隔离安装验收任务 50726464109](https://github.com/shanggqm/codexU/actions/runs/50726464109)（Windows 源码 `4bddf9322513a3a79b3aa3f497d9723d16a3ff96`，程序 SHA-256 `72ece3151a1121c29a86202976343e23f4244933ef486961f4bbc021c64961cd`）产出，两个独立一次性 runner 通过全新安装、升级、数据保留与卸载验证；跨平台 4 安装包 + 4 份 SHA-256 汇总核对 PASS。

## 签名与边界

macOS 安装包为 **ad-hoc 签名，未 notarize**，首次启动需在“隐私与安全性”手动放行。Windows MSI / NSIS 为 **NotSigned**，未做 Authenticode 签名。

## 安装包与 SHA-256

```text
8d220e4b0282a0f9b2af29c7828e4f541dd5c979d12d7c2a2cdb068b1e8d6699  codexU-1.6.1-mac-arm64.dmg
920e8caa1076c8945b2a68b645756b52aab3b5fb01b7fc14b29dee38deeef103  codexU-1.6.1-mac-x86_64.dmg
f3e8cd610c31718382118de1e7563bc0a9185f344c965e76a207d3d1f98fef07  codexU-1.6.1-windows-x86_64.msi
8a5bb53361dbb4fa185a9f9d43594f4fb08557923339c787e06c67659bee355c  codexU-1.6.1-windows-x86_64-setup.exe
```
