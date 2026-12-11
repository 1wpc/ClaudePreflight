# ClaudePreflight

ClaudePreflight 是一个 macOS 启动前检查工具。它可在打开 Claude Desktop 前检查 Clash Verge Rev 的分流、代理链、TUN、DNS 和断网守护服务。完整检查还包含出口 IP、遥测域名和其他网络实测。

## 构建

支持 macOS 14 及以上，构建需要带 macOS 26 SDK 的 Xcode。克隆后进入 `app`，用项目脚本构建并启动。

```sh
cd app
./script/build_and_run.sh
```

在首页选择「完整检查」或「仅本机」，再点击开始。检查范围、命令行用法和可选开屏素材的配置方式见 [应用说明](app/README.md)。

## 项目目录

| 目录 | 内容 |
| --- | --- |
| [`app/`](app/) | SwiftUI 源码、可分发的角色素材、构建与打包脚本 |
| [`materials/`](materials/) | Clash 配置示例、守护服务的准备和恢复参考、上游项目 |
| [`releases/`](releases/) | 安装包构建说明 |

要查看固定版本的 Claude Guardian 参考资料，可在仓库根目录运行 `git submodule update --init`。

## 许可

ClaudePreflight 的原创代码采用 [MIT](LICENSE)。首页克劳德娘素材由 metsh 创作，按 [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) 提供。角色来源及格式转换记录见 [素材署名](app/Assets/ClaudeMascot/Attribution.txt)。

Claude Guardian 是 GPL-3.0 上游参考项目。可选开屏来自 ai-boot-animations，原片的授权及权利范围由其作者说明。ClaudePreflight 是独立社区项目。Claude 是 Anthropic 的商标。[Claude Guardian](https://github.com/Claude-Guardian/Claude-Guardian) · [开屏素材授权](https://github.com/wynneceles/ai-boot-animations/blob/main/claude/assets/LICENSE.md)
