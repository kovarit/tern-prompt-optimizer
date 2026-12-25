# 变更记录

版本号以 [plugin.toml](plugin.toml) 为准。正式安装包和 SHA-256 校验文件见 [GitHub Releases](https://github.com/kovarit/tern-prompt-optimizer/releases)。

## [2.2.0](https://github.com/kovarit/tern-prompt-optimizer/releases/tag/v2.2.0) · 2026-12-25

首个公开正式版，采用 [MIT 许可证](LICENSE)。

- 在 Tern 底栏提供智能、润色、工程和深度四种优化模式。支持仅草稿、选区和手动输入，不自动发送聊天消息。
- 按模式筛选和裁剪当前会话的历史，在本地检测疑似凭据。来源不明或提供商不同时，逐次确认外发范围。
- 对部分可能改变授权、数值或限制条件的结果提供对比确认。写入前核对草稿，确认回填后可恢复最近一次原文。
- 安装包内置策略、Bun 检查模块、离线测试和四模式对照脚本，附 Windows 使用与排障指南。

**迁移提示**：旧版用户请先备份自定义策略，再按[使用指南](docs/usage.md)迁移。安装包从插件目录读取配置，不会自动导入旧版 `.omp` 目录中的设置。无需 OMP 提示词扩展，仍需 Bun、OMP CLI 和可用的模型账户。
