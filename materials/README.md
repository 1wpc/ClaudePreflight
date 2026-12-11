# 参考资料

- [clash-guard](clash-guard/) 提供按备份准备候选配置的脚本、安装流程的模拟测试及备份路径示例。
- [clash-guard-reapply](clash-guard-reapply/) 保留恢复流程的 Ruby 脚本和脱敏的 Shell 参考。恢复流程需要使用者准备对应版本的本机配置与守护服务文件。
- [clash-verge-claude-change](clash-verge-claude-change/) 包含 Clash 规则、DNS、节点和检查基线的模板。节点地址使用保留的文档示例地址，凭据和标识符使用占位值。
- [claude-guardian](claude-guardian) 是固定到上游提交的 Git 子模块，遵循其 GPL-3.0 许可。
- [icon-reference](icon-reference/) 说明历史构建使用的图标参考和公开构建的图标来源。

这些脚本与示例供独立参考。ClaudePreflight 的构建和启动入口在 `app/`，应用内检查会读取配置和运行状态。
