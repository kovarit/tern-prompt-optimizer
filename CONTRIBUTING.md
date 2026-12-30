# 贡献指南

欢迎通过 [Issues](https://github.com/kovarit/tern-prompt-optimizer/issues) 反馈问题或提出建议。提交前请先阅读[使用指南](docs/usage.md)和[隐私边界](SECURITY.md)。讨论问题时请使用虚构材料，切勿公开真实工作对话。

本项目采用 [MIT 许可证](LICENSE)。请确认你有权按同一许可证提交贡献。保留已有版权和许可声明；引入第三方材料时请注明来源、许可及所需声明。

## 从哪里改

| 要处理的问题 | 入口 |
| --- | --- |
| 插件标识、版本、窗口入口 | [plugin.toml](plugin.toml) |
| 底栏、请求状态、超时、直接回填和撤回 | [window.luau](window.luau) |
| 卡片分组与局部样式 | [card.luau](card.luau)、[card.css](card.css) |
| 设置交互、配置与精确模型匹配 | [settings.luau](settings.luau)、[preferences.luau](preferences.luau) |
| 编辑器识别、写入前比对、UTF-16 编辑范围 | [draft.luau](draft.luau) |
| 当前窗格历史读取、角色过滤、本地传输大小限制 | [history.luau](history.luau) |
| 进程参数、标准输入、OMP 完整结束事件 | [engine.luau](engine.luau) |
| 模式和默认模型、历史预算、提示词与关键词规则 | [prompt-optimizer.json](prompt-optimizer.json) |
| 优化请求的本地 JSON 接口 | [runtime/bridge.ts](runtime/bridge.ts) |
| 换题识别、历史预算与指令组合 | [runtime/core.ts](runtime/core.ts) |

本地桥接只产生待发送的数据，不调用模型。窗口核对模型后由 `engine.luau` 启动 OMP。返回正文后在窗口内清理外层格式，编辑前再次核对目标，不能把回填失败降级为向终端模拟输入。

## 本地开发

1. 外部贡献者先 Fork 仓库，在自己的副本中创建短分支，例如 `git switch -c docs/first-run`。保持仓库根目录为插件包根目录。完成验证后向本仓库的 `main` 分支发起 Pull Request。
2. 安装 Bun。核心测试不需要 npm 依赖、模型账户、Tern 或网络。在仓库根目录运行：

   ```powershell
   bun test ./runtime/core.test.ts ./runtime/bridge.test.ts
   ```

   改动编辑器读取、回填或撤回时，在插件根目录用 [Lune](https://github.com/lune-org/lune) 0.11.2 运行 `lune run runtime/editor.test.luau`。这组离线用例使用虚构编辑器和可控回执，不调用模型。Lune 仅用于开发测试，使用插件无需安装。

3. 如需测试窗口，使用隔离的 Windows 测试环境和虚构会话。`tern plugin install .` 安装的是副本；`tern plugin link .` 从源码加载，编辑文件可能触发重载。两者不要同时指向同一个插件 ID。已有安装请先备份，不要直接覆盖工作环境。
4. 窗口测试结束后，链接安装执行 `tern plugin unlink prompt-optimizer`。安装副本的更新、备份和卸载见[使用指南](docs/usage.md)。

### 哪些检查需要做

| 改动 | 最小验证 |
| --- | --- |
| 文档和协作配置 | 检查相对链接、命令与实际入口；检查 GitHub 表单和工作流 YAML。 |
| 核心规则或本地桥接 | 运行固定反例，针对变更补充可观察的输入、允许和拒绝路径。不要使用真实凭据。 |
| 模式、模型和提示词 | 核对指令、历史预算和实际外发范围的一致性。若有模型使用授权，可额外运行下方对照。 |
| 窗口或编辑器 | 在真实 Tern 中检查直接回填无候选框、底栏单步撤回、取消、切窗或改稿时不覆盖、空结果保留原稿。选区模式不得修改编辑器。 |
| 安装布局 | 从源码目录安装到全新环境，确认 `plugin list` 无问题，且不需要旧版 `.omp` 策略或扩展。 |

[离线 CI](https://github.com/kovarit/tern-prompt-optimizer/actions/workflows/ci.yml) 在 Linux 上运行核心测试、插件清单与本地桥接检查，不会登录模型、调用 `compare.ts` 或验证 Windows 界面。通过 CI 不能代替窗口实测。

### 可选：真实模型对照

仅在确认可消耗模型额度时执行 `bun runtime/compare.ts`。脚本从 `PATH` 启动 `omp`，分别对四种模式发出请求。它用内置的虚构对话，不读取当前工作历史。若 Tern 优先使用托管版 OMP，先确认两套 CLI 的账户和模型一致。

比较时重点记录：是否保留最新决定和否定条件、是否引入助手未获采纳的建议、是否过度扩写，以及结果是否需要手动纠正。模型措辞会波动，不要把单次输出当作所有场景的质量证明。

## 提交与评审

- 使用 UTF-8、LF。遵循现有文件风格；不要将格式化整个项目与行为改动混在一起。
- 一个提交解决一个问题。标题示例：`docs(usage): 补充模型不可用时的排查步骤`。提交前执行 `git diff --check`，逐项确认文件范围。
- PR 写明用户能看到的变化、复现输入、实际验证和未验证项。若涉及数据收集、外发、授权、自动写入或新增子进程，请单独列出风险与回退方法。
- 不提交真实会话、截图中的私密信息、访问令牌、账户配置或含个人路径的诊断日志。安全问题按 [SECURITY.md](SECURITY.md) 私下报告。
- 面向用户的变化更新 README、使用指南与 [CHANGELOG.md](CHANGELOG.md) 的「未发布」。只有准备实际发布时才同步 `plugin.toml` 版本、变更记录和发布说明。发布前验证全新安装及保留自定义配置的升级流程。
