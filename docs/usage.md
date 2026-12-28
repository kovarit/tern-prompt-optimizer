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

在 [Releases](https://github.com/kovarit/tern-prompt-optimizer/releases) 选择版本，下载附件 `tern-prompt-optimizer-2.5.0.zip` 和同一版本的 `SHA256SUMS.txt`。不要选择 GitHub 自动生成的 `Source code` 包做此校验。将两个文件放到同一个空目录，在该目录打开 PowerShell：

```powershell
$zip = 'tern-prompt-optimizer-2.5.0.zip'
$actual = (Get-FileHash $zip -Algorithm SHA256).Hash
$expected = (Get-Content .\SHA256SUMS.txt -Raw).Trim()
if ($expected -ne "$actual  $zip") { throw '校验失败，请重新下载同一版本的两个附件' }
Expand-Archive -LiteralPath $zip -DestinationPath .\prompt-optimizer
tern plugin install .\prompt-optimizer
tern plugin list
```

校验用于检查下载内容是否与发布附件一致，并非数字签名。上例使用 2.5.0，其他版本按实际附件名替换 `$zip`。更新已有安装前先阅读下方的迁移与更新说明。

### 安装源码目录

从 GitHub 默认分支安装见[快速开始](../README.md)。若已有完整源码目录，可在含 `plugin.toml` 的根目录执行以下命令，不需要安装 npm 依赖：

```powershell
tern plugin install .
tern plugin list --json
tern plugin dir
```

安装会复制文件。检查列表中的 `prompt-optimizer`、版本和 `problems`；若守护进程未运行，下次启动 Tern 才会加载窗口插件。实际可用性还需用一条普通草稿确认。

### 从旧版迁移

**从 2.2.0 升级**：默认结合当前对话，不再自动脱敏、跨提供商询问或展示候选确认框。请先确认优化模型适合接收工作内容；需要时在「插件设置」关闭「结合历史上下文」并保存。旧版自行修改过的包内文件会被覆盖，建议在新版设置中重新选择模型和历史预算。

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

## 3. 配置模型与上下文（2.5.0）

悬停底栏，先看「默认」和「上下文」，再选「插件设置」。也可在命令面板搜索「提示词优化 · 插件设置」。**四个模式按钮会立即执行一次**，不要用它们来修改默认值。

1. 点「默认优化模式」选择单击底栏时的行为。升级自 2.3 时，原模型与历史设置继续生效；旧的「始终预览」不再生效，下次保存时清除。
2. 打开「模型与高级设置」→「模型策略」，选择推荐配置、所有模式共用的统一模型，或每个模式单独指定的独立配置。直接点推荐配置中的某一项会切到独立配置。切换策略保留先前的自定义项。
3. 输入提供商或模型名搜索，选择模型后选择推理强度。列表来自 `omp models --no-extensions --json`，可通过「刷新模型列表」重新读取。只列出 CLI 声明支持的档位和「自动」。手填必须与完整 `提供商/模型` 精确匹配，不要粘贴密钥。「跟随当前聊天模型」固定为自动强度；仅支持能精确识别、且 OMP 目录存在的模型。无法匹配时不会切换到其他模型。
4. 「测试连接」按当前设置草案选模式，确认后发出单独的固定 `OK` 测试请求，可能计费，不附工作草稿或历史，不保存授权。目录中有模型并不保证实际能用。
5. 「结合历史上下文」为总开关。按模式编辑预算时，输入两个整数（例如 `8 6000`），可选 1–40 条和 1,000–48,000 字符；`0 0` 仅关闭该模式。润色、仅草稿及选区 / 输入不附历史。
6. **点「保存设置」才会写入。** 子选择器按 Esc 返回；主设置页 Esc 放弃全部未保存更改。「恢复默认设置」也需确认并保存。设置存于 Tern 的插件数据目录 `plugin-data/prompt-optimizer/kv.json`，独立于安装包；请勿同时在多个窗口保存。其他窗口下次执行时读取新值，可重载以刷新全部卡片。

「使用说明」打开随包安装的本页。2.2.0 没有上述设置界面。下表是随包 `prompt-optimizer.json` 中的推荐配置，不是个人设置。

| `modes` 键 | 默认 `model` | `effort` | 对应入口 |
| --- | --- | --- | --- |
| `auto` | `openai-codex/gpt-6.3-astra` | `low` | 默认、仅草稿、选区 / 输入 |
| `light` | `openai-codex/gpt-6.2-sol` | `low` | 润色 |
| `engineering` | `openai-codex/gpt-6.3-astra` | `medium` | 工程 |
| `deep` | `openai-codex/gpt-6.3-astra` | `medium` | 深度 |

个人偏好请使用插件设置。若维护者调整包内指令和规则，需保留策略结构，重载插件并运行回归测试。更新会替换包内文件，不要在策略中保存个人配置或密钥。

## 4. 一次优化会发生什么

1. **选取输入。** 默认先处理当前窗格的非空聊天草稿；无合适草稿时可能改用当前选区，若无选区则弹出输入框。希望手动输入时先清空选区。检测到附件或不可编辑状态时，默认入口会阻止直接改写，请另选「选区 / 输入」。
2. **检查输入。** 使用普通纯文本，最多 24,000 个字符。以 `!`、`$`、`?`、`/` 开头的内容会被当作命令拦截；要解释命令，可用一句自然语言引出命令。真实凭据请先自行移除。
3. **处理历史。** 「历史 N 条」表示此次附带的消息数。「部分省略」表示预算或可用记录有限。插件不检测或替换凭据；`token=0` 和日志字段可原样传给模型。如果之前聊过不宜外发的内容，选「仅草稿」。以「换个话题」等配置词开头也可切断历史。
4. **默认带上下文。** 点击优化后直接将草稿及筛选后的当前对话交给所选优化模型，不再确认来源或询问是否附带历史。优化模型可能属于另一家提供商。临时跳过历史点「仅草稿」，长期关闭请在设置中关闭「结合历史上下文」并保存。非 OMP 客户端不保证有结构化历史。再次单击运行中的按钮可取消等待。
5. **直接回填。** 模型返回正文后直接替换原输入框的草稿，不再按关键词、数字或篇幅筛掉结果。请在输入框自行核对，插件不会自动发送。选区和手动输入仍通过预览复制，Enter 复制，Esc 放弃。
6. **撤回优化。** 在 Tern「编辑组件 / Edit widgets」中把 `prompt-optimizer/undo` 放在 `prompt-optimizer/rewrite` 旁。成功回填后点「撤回优化」即可恢复原文；也可使用悬浮卡片或命令面板。每个窗口只记最近一次成功回填，连续优化只能退一步。草稿已改、已发送、切换模型或目标不匹配均不会强制覆盖；重载或关闭窗口会清除记录。

## 5. 常见问题

| 现象 | 处理办法 |
| --- | --- |
| 底栏没有按钮 | 检查 `tern plugin list --json` 的 `problems`、插件是否启用以及底栏是否显示。确认安装的是含根目录 `plugin.toml` 的完整包。 |
| 准备请求失败，或提示无法启动 | 按第 1 节检查真实可执行文件路径；确认安装包内有 `runtime/bridge.ts`、`runtime/core.ts` 和合法的 `prompt-optimizer.json`。 |
| 未返回完整结果或超时 | 检查 OMP 登录、模型名称、额度和网络。智能与润色的单个子进程限时约 45 秒，工程与深度约 90 秒；这不是整次操作的总时限。 |
| 总是显示「仅草稿」 | 检查模式、换题前缀和当前客户端是否向 Tern 提供对话记录。没有可用历史时直接写明背景。 |
| 改写不符合本意 | 点「撤回优化」恢复原文。只需改错字时可用润色，切换话题时可选仅草稿。 |
| 草稿已清晰，未修改 | 模型返回了相同文本，不是回填失败。若确实缺信息，补充目标或换用工程模式。 |
| 未确认编辑结果或撤回失败 | 等待编辑器稳定，核对焦点、模型和草稿。插件最多观察约 1.6 秒，不重复写入；先看当前内容，避免重复操作。 |

仍无法解决时，按[贡献指南](../CONTRIBUTING.md)提供最小复现。隐私和安全问题请走[安全报告流程](../SECURITY.md)，不要附原始工作对话。
