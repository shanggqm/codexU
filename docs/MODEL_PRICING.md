# 共享模型定价

macOS 与 Windows 只维护 `Resources/model-pricing.json` 一份价格数据（`schemaVersion: 1`）。macOS 打包为本地资源，Rust 编译时嵌入同一个文件；运行时不请求报价服务。金额是本机 Token 按 API 价格折算的估算，不是订阅账单。

单位为美元 / 百万 Token。新增模型或价格变动只更新该文件；模型名及显式别名匹配不区分大小写，允许日期快照后缀，未知变体不能继承一个看似相近的专属价格。Claude 具体版本条目按“精确世代优先于旧家族兜底”的顺序排列，避免新模型落入旧代费率。

## 2026-12-20 核对的三端主流价格

### OpenAI（Codex）

| 模型 | 输入 | 缓存读取 | 缓存写入（30m / 12h） | 输出 |
| --- | ---: | ---: | ---: | ---: |
| GPT-6.3 Astra / GPT-6.2 Astra | 8 | 0.40 | 10 / 20 | 40 |
| GPT-6.2 Sol / GPT-6.1 Sol | 2 | 0.10 | 2.50 / 5 | 10 |
| GPT-6.1 Terra | 1 | 0.05 | 1.25 / 2.50 | 5 |
| GPT-6 Sol | 2 | 0.20 | 2.50 | 10 |
| GPT-6 Astra | 10 | 1 | 12.50 | 50 |
| GPT-6 Luna | 0.10 | 0.01 | 0.125 | 0.50 |
| GPT-5.6 Sol | 5 | 0.50 | 6.25 | 30 |

GPT-6 系列请求输入超过 272,000 时，整次输入及缓存费用乘 2，输出乘 1.5。Fast / priority 为标准价格的 2 倍，Batch / Flex 为 0.5 倍；GPT-6.2 Sol、GPT-6.1 Sol 与 GPT-6 Astra 的 Ultrafast 为 6 倍，这些倍率与长上下文叠加。`gpt-5.6-sol` 已按 2026-11-21 优惠期后的现行标准价同步；`gpt-reserve` 与 `codex-auto-review` 保留显式参考价标记。

### Anthropic（Claude Code 与 Antigravity 3P）

| 模型 | 输入 | 缓存读取 | 缓存写入（5m · 1.25× / 1h · 2×） | 输出 |
| --- | ---: | ---: | ---: | ---: |
| Claude Fable 5.2 | 8 | 0.20 | 10 / 16 | 40 |
| Claude Opus 5.5 | 4 | 0.20 | 5 / 8 | 20 |
| Claude Sonnet 5.5 | 2 | 0.10 | 2.50 / 4 | 10 |
| Claude Haiku 5.5（≤100K / >100K） | 0.10 / 0.50 | 0.01 / 0.05 | 0.125 / 0.625（1h: 0.20 / 1） | 0.50 / 2.50 |
| Claude Opus 4.8 / 4.7 / 4.6 / 4.5 | 5 | 0.50 | 6.25 / 10 | 25 |
| Claude Sonnet 4.6 / 4.5 / 4 / 3.7 / 3.5 | 3 | 0.30 | 3.75 / 6 | 15 |
| Claude Haiku 4.5 | 1 | 0.10 | 1.25 / 2 | 5 |
| Claude Opus 4.1 / 4 / 3 Opus | 15 | 1.50 | 18.75 / 30 | 75 |

Claude Code 本地日志中的 `cache_creation_input_tokens` 独立计入缓存写入（不再混入缓存读取）；macOS 解析器同步读取 `cache_creation.ephemeral_5m_input_tokens` 与 `ephemeral_1h_input_tokens`，通过可选字段 `cacheWrite1hInputPerMillion` 区分 5 分钟（1.25×）与 1 小时（2.0×）写入成本，并识别 `speed: "fast"`（Opus 5.5 / Fable 5.2 为 2×）与 `service_tier`。Haiku 5.5 输入超过 100,000 时整次请求输入与输出乘 5。未收录的新世代 Claude 版本落入尾部家族兜底并标记为参考价。

### Google（Antigravity / Gemini API）

| 模型 | 输入 | 缓存读取（隐式 0.05×） | 输出（含 Thinking） |
| --- | ---: | ---: | ---: |
| Gemini 4 Carbon / Argon | 4 | 0.20 | 20 |
| Gemini 4 Neon | 3 | 0.15 | 15 |
| Gemini 4 Helium / Hydrogen | 1.50 | 0.075 | 7.50 |
| Gemini 3.8 Flash / 3.7 Flash | 0.75 | 0.0375 | 3.75 |

Gemini 4 标准价已于 2026-12 正式生效，支持 Batch / Flex（0.5×）与 Priority（1.8×）。`gemini-3.8-flash` 当前采用 2026 年底前官方推广价（2027-01-01 计划调整为 1.50 / 7.50，本地不会到期自动猜价）；Google 计划于 2027-01-12 启用的 Gemini 4 缓存写入 1.25× 收费需待届时生效并确认本地日志字段后再更新。Antigravity 无模型名的 `CHECKPOINT` 事件继续按参考价估算并标 `≈`。

## 口径与验证

没有专属条目的模型按表内 GPT-5.5 参考价折算，并明确标注参考估算。未识别的服务层级按已知标准基准参考折算，不能冒充该层级的专属价格。推理 Token 已包含在输出中，不重复收费。区域处理（如 1.1× 数据驻留）、工具费、搜索 Grounding 等本地日志没有足够事实的项目不自动补收，因此估算不代表完整实际 API 账单。

价格表字节摘要参与 macOS 费用投影与 Windows 启动摘要身份。macOS 本地数仓（`mart.sqlite` v3）在长上下文阈值签名或 Claude 解析版本变化时自动触发增量重建，纯改价则零重解析实时生效；Windows 端仅读取既有跨平台字段，保持 `schemaVersion: 1` 零破坏。真实日志不修改。

共同算例在 `Resources/model-pricing-vectors.json`：Windows `cargo test -p codexu-core --test model_pricing`，macOS `codexU --self-test-model-pricing`。两端读取同样的输入、预期美元金额和参考标记；1h 缓存写入与 Claude 日志解析验证由 macOS 自测覆盖。
