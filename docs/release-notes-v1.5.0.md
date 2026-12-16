# codexU v1.5.0

codexU v1.5.0 为 macOS 引入本地增量数仓与跨日快照基线，显著解决长期使用 Codex 后用量趋势、AI 领导力与今日用量加载缓慢的问题。

## 主要更新

- macOS 引入 8 表轻量本地增量数仓（`warehouse/v1/mart.sqlite`，15 分钟 UTC 聚合桶 + 35 天滚动明细），大幅降低长期大历史下的派生存储占用并实现静默期零写入。
- macOS 原生支持 `.jsonl.zst`（Zstandard）与 `.jsonl` 会话的隔离流式解析与格式切换校验，兼容 `state_5.sqlite` 秒/毫秒列及未换行尾行续读。
- macOS 升级跨日可用紧凑快照 `home-snapshot-v2.json`（≤ 256 KiB，不含原始路径与正文）：跨日首次打开立即展示昨日基线下的历史趋势、7 天/月度/累计用量与 7 天/28 天 AI 领导力，今日卡片显式占位同步并优先增量收敛当日热区。
- macOS 支持统计时区切换与定价费率调整零重解析即时重算；完善 Codex Fork 父子去重与 Claude 跨文件去重，缺失/损坏文件保留历史并清晰提示。
- macOS 设置页新增“本地数仓”手动重建入口，并在数仓收敛后提供可选的旧版 `usage-index/v1` 缓存手动清理入口。
- 同步提供 Windows x86_64 MSI / NSIS 安装包（本次数仓与 `.jsonl.zst` 升级属于 macOS 实现）。

## 验证

- 全局内存风险门禁（`make memory-risk-check`）及全局风险清单人工复核 PASS；新增数仓自测套件（11 组，覆盖真实子进程 IPC、`.jsonl.zst` 切换、Fork 去重、Claude 归属差量重建、跨日基线、跨日界线切时区零写）与全部既有回归自测 PASS。
- 本地 macOS 打包门禁（`make release-package`）完成 `arm64` / `x86_64` 双架构编译、DMG 校验、挂载、Mach-O 架构校验、ad-hoc 签名校验及 Claude 大输入峰值 RSS 探测 PASS。
- 隔离真实 10.9 GB / 2,796 线程本机数据端到端探针（`--probe-warehouse`）验证全量 100% 收敛（最终 `mart.sqlite` 13 MiB，WAL 0 B，`home-snapshot-v2.json` 60 KiB，稳态暖增量 P0 57.5 ms，静默期零写入）。
- Windows x86_64 MSI / NSIS 安装包由 [GitHub Actions 构建与隔离安装验收任务 49761097145](https://github.com/shanggqm/codexU/actions/runs/49761097145)（Windows 源码 `b83b1eae6f9509d9cf5c9bf6165bf02ff796a6b2`，程序 SHA-256 `a6fe719df44dfceab91ab0d2180be3ae0c5eb1bdcf7d3113b1b0d8e2090d3f81`）产出，两个独立一次性 runner 通过全新安装、升级、数据保留与卸载验证；跨平台 4 安装包 + 4 份 SHA-256 汇总核对 PASS。

## 签名与边界

macOS 安装包为 **ad-hoc 签名，未 notarize**，首次启动需在“隐私与安全性”手动放行。Windows MSI / NSIS 为 **NotSigned**，未做 Authenticode 签名。

## 安装包与 SHA-256

```text
1589402f0b20f799140d1401509dfba9c8b51ba94455e06da63172d5a46c9321  codexU-1.5.0-mac-arm64.dmg
0eaa9f987b6ae3d529079ab329a40ca8efaead54f6ef43972f56c217d8972c48  codexU-1.5.0-mac-x86_64.dmg
f751ea513583d0b57ea334bf85c7307f835354ecd38788bff1de61d535659791  codexU-1.5.0-windows-x86_64.msi
c00baea5dad261fb1d4e22a5835d56a0e79032772caeec9ea96245822ce7446e  codexU-1.5.0-windows-x86_64-setup.exe
```
