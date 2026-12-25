# 使用与排障

[返回首页](../README.md) · [数据如何流转](../SECURITY.md) · [开发与验证](../CONTRIBUTING.md)

## 1. 检查安装环境与模型权限

- **下载插件**：Tern 通过 Git 从公开仓库安装，无需 GitHub 账户或访问令牌。可用 `git ls-remote https://github.com/kovarit/tern-prompt-optimizer.git HEAD` 检查连通性。若本机无法访问 GitHub，可用已下载并解压的源码目录安装。
- **模型权限**：优化时使用 OMP 已配置的账户，而不是 GitHub 登录凭据。Tern 优先使用 `%LOCALAPPDATA%\Tern\omp\bin\omp.exe`，该文件不存在才从 `PATH` 找 `omp`。如果两者都安装了，请核对插件实际调用的那个版本及其账户。

```powershell
tern --version
& "$env:USERPROFILE\.bun\bin\bun.exe" --version
$omp = "$env:LOCALAPPDATA\Tern\omp\bin\omp.exe"
if (Test-Path $omp) { & $omp --version } else { omp --version }
```

`bun` 能从 `PATH` 启动，不代表它位于上面的固定路径。不要从不可信来源复制可执行文件。

## 2. 安装、更新与移除

### 安装正式版

在 [Releases](https://github.com/kovarit/tern-prompt-optimizer/releases) 选择版本，下载附件 `tern-prompt-optimizer-2.2.0.zip` 和同一版本的 `SHA256SUMS.txt`。不要选择 GitHub 自动生成的 `Source code` 包做此校验。将两个文件放到同一个空目录，在该目录打开 PowerShell：

```powershell
$zip = 'tern-prompt-optimizer-2.2.0.zip'
$actual = (Get-FileHash $zip -Algorithm SHA256).Hash
$expected = (Get-Content .\SHA256SUMS.txt -Raw).Trim()
if ($expected -ne "$actual  $zip") { throw '校验失败，请重新下载同一版本的两个附件' }
Expand-Archive -LiteralPath $zip -DestinationPath .\prompt-optimizer
tern plugin install .\prompt-optimizer
tern plugin list
```

校验用于检查下载内容是否与发布附件一致，并非数字签名。上例使用 2.2.0，其他版本按实际附件名替换 `$zip`。更新已有安装前先阅读下方的迁移与更新说明。

### 安装源码目录

从 GitHub 默认分支安装见[快速开始](../README.md)。若已有完整源码目录，可在含 `plugin.toml` 的根目录执行以下命令，不需要安装 npm 依赖：

```powershell
tern plugin install .
tern plugin list --json
tern plugin dir
```

安装会复制文件。检查列表中的 `prompt-optimizer`、版本和 `problems`；若守护进程未运行，下次启动 Tern 才会加载窗口插件。实际可用性还需用一条普通草稿确认。

### 从旧版迁移

早期本地版本可能从 `%USERPROFILE%\.omp\agent\prompt-optimizer.json` 读取策略。本仓库发行布局从**插件包内**读取，不会自动迁移旧设置。先把自定义策略备份到插件目录以外；对照新版配置逐项迁移模型和预算，不要用旧文件整份覆盖。无需删除 `.omp`、卸载 OMP CLI 或重装提示词扩展。

### 更新

`reload` 只重新加载本机文件，不拉取 GitHub 更新。先将自定义设置备份到插件目录以外。升级到指定正式版时，在新的空目录中按上述方法校验、解压，再执行 `tern plugin install .\prompt-optimizer --force`。安装后按需恢复自定义字段并重载。若要跟踪默认分支而非使用指定正式版，执行：

```powershell
tern plugin install github.com/kovarit/tern-prompt-optimizer --force
tern plugin list
```

若通过 `tern plugin link` 开发，`--force` 不会替换链接。继续在源码目录维护，或先执行 `tern plugin unlink prompt-optimizer` 再安装副本。需要回退时，在已准备好的可信旧版本源码目录执行 `tern plugin install . --force`。

### 移除

先保存需要保留的策略，普通安装执行 `tern plugin remove prompt-optimizer`；链接安装用 `unlink`。这不会替你删除 OMP 账户配置。

## 3. 配置模型与上下文

执行 `tern plugin dir`，打开该目录下的 `prompt-optimizer/prompt-optimizer.json`。链接安装则编辑链接目标中的文件。修改前先保留副本，保存为 UTF-8 标准 JSON，不加注释和尾逗号。

| `modes` 键 | 默认 `model` | `effort` | 对应入口 |
| --- | --- | --- | --- |
| `auto` | `openai-codex/gpt-6.3-astra` | `low` | 默认、仅草稿、选区 / 输入 |
| `light` | `openai-codex/gpt-6.2-sol` | `low` | 润色 |
| `engineering` | `openai-codex/gpt-6.3-astra` | `medium` | 工程 |
| `deep` | `openai-codex/gpt-6.3-astra` | `medium` | 深度 |

- **换模型**：将对应 `model` 改为当前 OMP 可访问的 `提供商/模型` 标识，核对该模型支持配置的推理强度。不要填 API Key、登录信息或含凭据的地址。
- **控制历史**：`messages` 是最近消息数量上限，`chars` 是历史文本的总字符预算，不含草稿。只想单次关闭历史就选「仅草稿」。若长期禁用某模式的历史，把该模式的两个值一起设为 `0`。保留其他字段与模式键。
- **保留检查规则**：`rules` 和各段指令会影响筛选、风险提示及输出。除非能执行完整回归，不要为了让某条内容通过而删除规则。

保存后执行 `tern plugin reload prompt-optimizer`。先用虚构草稿确认目标提供商和历史条数，再使用实际内容。若启动失败，恢复备份后重新加载。不要在请求处理中更换策略。

## 4. 一次优化会发生什么

1. **选取输入。** 默认先处理当前窗格的非空聊天草稿；无合适草稿时可能改用当前选区，若无选区则弹出输入框。希望手动输入时先清空选区。检测到附件或不可编辑状态时，默认入口会阻止直接改写，请另选「选区 / 输入」。
2. **检查输入。** 使用普通纯文本，最多 24,000 个字符。以 `!`、`$`、`?`、`/` 开头的内容会被当作命令拦截；要解释命令，可用一句自然语言引出命令。真实凭据请先自行移除。
3. **处理历史。** 「历史 N 条」表示此次准备发送的消息数。「有脱敏或省略」表示部分信息可能缺失，可取消后把关键决定写进草稿。以「换个话题」等配置词开头可切断历史；需要确定不带历史时，直接选「仅草稿」。
4. **确认外发。** 来源未知或与目标提供商不同会弹出选择框。按需选择取消、仅发送草稿，或发送草稿与本次列出的历史。手动输入和选区不会附加会话历史。再次单击运行中的底栏按钮可取消等待。
5. **检查输出。** 普通结果可直接回填；风险提示中 `↵` 表示换行。核对原文和候选，按 Enter 后还需要明确选「使用候选稿」。修改对比框内容不会将修改写回；按 Esc 可放弃。选区和手动模式只预览，Enter 复制，Esc 放弃。
6. **自行发送或撤销。** 「已回填，未发送」后，原文可从当前窗口最近一次成功回填记录恢复。恢复不是多级历史，重载、关闭窗口或下一次回填都可能使旧记录不可用。

## 5. 常见问题

| 现象 | 处理办法 |
| --- | --- |
| 底栏没有按钮 | 检查 `tern plugin list --json` 的 `problems`、插件是否启用以及底栏是否显示。确认安装的是含根目录 `plugin.toml` 的完整包。 |
| 本地检查失败，或提示无法启动 | 按第 1 节检查真实可执行文件路径；确认安装包内有 `runtime/bridge.ts`、`runtime/core.ts` 和合法的 `prompt-optimizer.json`。 |
| 未返回完整结果或超时 | 检查 OMP 登录、模型名称、额度和网络。智能与润色的单个子进程限时约 45 秒，工程与深度约 90 秒；这不是整次操作的总时限。 |
| 总是显示「仅草稿」 | 检查模式、换题前缀和当前客户端是否向 Tern 提供对话记录。没有可用历史时直接写明背景。 |
| 提示核对否决项，但候选看起来正确 | 检查采用保守的关键词规则，可能多提醒一次；以最新用户决定为准，不要只凭文字相似度接受。 |
| 草稿已清晰，未修改 | 模型返回了相同文本，不是回填失败。若确实缺信息，补充目标或换用工程模式。 |
| 未确认编辑结果或恢复失败 | 等待编辑器稳定，核对焦点、模型和草稿。插件最多观察约 1.6 秒，不重复写入；先看当前内容再决定是否从预览复制，避免重复粘贴。 |

仍无法解决时，按[贡献指南](../CONTRIBUTING.md)提供最小复现。隐私和安全问题请走[安全报告流程](../SECURITY.md)，不要附原始工作对话。
