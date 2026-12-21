# codexU v1.6.2

codexU v1.6.2 重构了 macOS 端语义化字体排版体系并新增四级字号/字重双滑杆设置，同时补齐了外部工具统一授权安装引导以及外接磁盘 TCC 权限诊断与本地数仓补齐优化。

## 主要更新

- **macOS 语义化字体规范重设计与四级字号/字重双滑杆**：全面对齐 macOS HIG 正文 13pt / 轻盈 Regular（PingFang SC 400）基线并建立 10pt 清晰度下限，统一收敛全视图（含标题栏、卡片、图表、任务看板、推理诊断、配色与设置面板）过粗过小字形；在设置页「外观」新增原生 4 档字号（紧凑 / 标准 / 舒适 / 较大）与 4 档字重（纤细 / 标准 / 清晰 / 醒目）滑杆、实时预览条与恢复默认按钮，自动适配 macOS“粗体文本”辅助功能并同步调整大字号下的窗口宽度与概览行高。
- **外部 CLI 工具统一授权安装与升级引导（macOS）**：针对 `agy` CLI 与 `@easyuseai/codex-md-reader` 新增 Liquid Glass 授权安装/升级弹窗，仅在用户明确授权后通过 `Terminal.app` 运行自删除 `0700` `.command` 脚本（保留用户 shell 代理与交互登录体验，绝不静默安装），切回 codexU 时自动复检并刷新状态。
- **外接磁盘 TCC 权限诊断与本地数仓补齐优化（macOS）**：在 `Info.plist` 声明外接磁盘访问用途（`NSRemovableVolumesUsageDescription`），明确区分外接盘权限拒绝、悬空软链与目录缺失状态避免静默展示空白；在首页加载条实时展示剩余补齐源数量，优化大历史后台补齐调度与每日合并时机。
- **发布范围说明**：本次仅发布 macOS Apple Silicon / Intel 双架构 DMG 安装包，Windows 端无改动（请继续从 [v1.6.1 Release](https://github.com/shanggqm/codexU/releases/tag/v1.6.1) 下载）。

## 验证

- 全局内存风险门禁（`make memory-risk-check`）及全局风险清单人工复核 PASS。
- 本地 macOS 打包门禁（`make release-package VERSION=1.6.2`）完成 `arm64` / `x86_64` 双架构编译、全量回归自测（含排版令牌与四级滑杆自测、AI Reader 回归、数仓 14 套件与 Antigravity 自测、Claude Skill 路径与大文件读取探测）、DMG 校验、挂载、Mach-O 架构与 ad-hoc 签名校验 PASS。

## 签名与边界

macOS 安装包为 **ad-hoc 签名，未 notarize**，首次启动需在“隐私与安全性”手动放行。

## 安装包与 SHA-256

```text
cfbd19827fd2768fb6c1a060887821564e189a5aafe5f0ea5ddd7884089ee3ee  codexU-1.6.2-mac-arm64.dmg
b37902253ef57237ea5837ce3f6861cf79d179348947470a03b740a318c8cf57  codexU-1.6.2-mac-x86_64.dmg
```
