# Tern Prompt Optimizer

[![离线检查](https://github.com/kovarit/tern-prompt-optimizer/actions/workflows/ci.yml/badge.svg)](https://github.com/kovarit/tern-prompt-optimizer/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-blue.svg)](LICENSE)
[![GitHub Release](https://img.shields.io/github/v/release/kovarit/tern-prompt-optimizer)](https://github.com/kovarit/tern-prompt-optimizer/releases/latest)

在 **Tern 底栏**优化尚未发送的提示词。它能结合当前对话补全「刚才那个方案」的指代，保留「只评审，不改代码」等边界，并把候选稿放回输入框。**由你检查并发送，插件不会替你按下发送键。**

[使用与排障](docs/usage.md) · [隐私与安全](SECURITY.md) · [参与开发](CONTRIBUTING.md) · [变更记录](CHANGELOG.md)

## 看一个例子

讨论串口接收时，用户否决了甲方案（轮询），确认乙方案（环形缓冲区），并要求只评审、不提交。助手随后建议增加 DMA 双缓冲，但用户没有采纳。

**草稿**

> 那就按确定的方案继续评审吧，先别改代码。

**智能优化的一次输出**

> 继续评审已确认的串口接收乙方案（环形缓冲区）。只评审，不改代码，不允许提交。

这里补全了「确定的方案」，没有把助手的新建议写成用户指令。示例来自虚构对话的模型对照，实际措辞和识别结果会变化。若方案仍有争议，建议在草稿中直接写明决定。

## 快速开始（Windows）

需要 Tern、Git、Bun 和已登录模型提供商的 OMP CLI。插件使用 Windows 可执行文件路径；其他系统未适配。已使用的环境为 Tern 1.0.4、Bun 1.3.8、OMP 19.8.14，并非最低版本声明。

1. 在 PowerShell 中确认 Bun 位于插件会调用的位置：

   ```powershell
   & "$env:USERPROFILE\.bun\bin\bun.exe" --version
   ```

2. **正式版**：从 [Latest Release](https://github.com/kovarit/tern-prompt-optimizer/releases/latest) 下载插件 ZIP 和 `SHA256SUMS.txt`，按[安装指南](docs/usage.md)校验并安装。若希望跟踪 `main` 分支的最新提交而非固定版本，可直接运行：

   ```powershell
   tern plugin install github.com/kovarit/tern-prompt-optimizer
   tern plugin list
   ```

3. 在 Tern 聊天输入框写一段**不含敏感信息**的草稿，例如「帮我找出这段代码偶尔超时的原因，只分析，不修改」。单击底栏 **优化提示词**，核对模型和历史条数，再检查回填结果。要完全排除历史，悬停后选 **仅草稿**。

插件开源免费，实际优化需要你自己的模型访问权限，并可能消耗额度。默认模型不可用、已有旧版插件、需要从本地源码安装，见[使用指南](docs/usage.md)。**无需安装 OMP 的提示词扩展**；OMP CLI 仍负责模型请求。

## 选择合适的入口

| 入口 | 推荐场景 | 默认历史上限（消息 / 字符） |
| --- | --- | ---: |
| 单击「优化提示词」 | 日常提问、接着刚才的方案讨论 | 8 / 6,000 |
| 润色 | 只改错字、标点和表达，不补背景 | 0 / 0 |
| 工程 | 排障、评审、实现需求，明确证据和验收条件 | 12 / 12,000 |
| 深度 | 多轮方案取舍、长对话中的决定和限制 | 20 / 24,000 |
| 仅草稿 | 希望补强需求，但不想带上旧对话 | 0 / 0 |
| 选区 / 输入 | 处理选中文字，或在不支持回填的终端使用 | 0 / 0 |

除默认单击外，其他入口均在底栏按钮的悬停卡片中。历史上限不是保证读取的数量，也不是模型 token 数。长消息可能截断；「深度」不保证优于其他模式。

## 发送前需要知道什么

- **优化不是离线操作。** 本地检查完成后，插件通过 OMP 将草稿和允许携带的历史交给配置的模型服务。同一提供商通常不会再次询问；「仅草稿」仍会把草稿发送给模型。
- **直接回填取决于编辑器能力。** 插件识别可编辑的纯文本聊天草稿，不向普通 Shell 模拟键入。无法识别时用「选区 / 输入」预览并复制。不要假设每种 Codex、AGY 或 OMP 启动方式都支持相同能力。
- **撤销有条件。** 确认回填后，可悬停选择「恢复原文」。若已修改草稿、切换模型或编辑器，插件不会强行覆盖。取消优化不能撤回已发出的网络请求。
- **检查不等于保证。** 原文与候选在授权、数值、单位等方面可能有差异。命中风险规则时默认保留原稿；即使没有弹窗，也应自行核对。

## 仓库与授权

插件入口是 [plugin.toml](plugin.toml)，策略位于 [prompt-optimizer.json](prompt-optimizer.json)，本地检查模块位于 [runtime/](runtime/)。[贡献指南](CONTRIBUTING.md)说明了数据流、测试与提交要求。

本项目的代码与配套文档采用 [MIT 许可证](LICENSE)，版权归相应权利人所有。允许使用、修改、商用和再分发，包括集成到闭源产品中。分发软件副本或实质性部分时，须保留版权声明和许可声明。软件按原样提供，不附带担保。

Tern、Bun、OMP 及所用模型服务各自的许可和服务条款不因本项目开源而改变。
