# Claude 启动前检查

这是为当前 Mac 上的 Clash Verge Rev / mihomo 配置设计的 SwiftUI 工具。支持 macOS 14 及以上，DMG 提供 Apple Silicon 和 Intel 通用版。macOS 26 及以上使用原生 Liquid Glass，较早版本使用系统材料和按钮。

打开 DMG，将应用拖入「应用程序」。打开应用后点击「开始检查」。

- 「出口 IP」在首页显示可选中复制的实测 IPv4。展开可查看 Cloudflare（TUN 与本地 HTTP 代理）、Claude、Anthropic、ipify、ipinfo 等服务回报的 IPv4。任何已测 IP 或出站节点不一致都会显示异常。
- 「遥测域名」根据 [文章第五节](https://x.com/eryweertez9/status/2124850114204155971) 和[配套域名清单](https://github.com/rumpelpalmour757-lgtm/cross-platform-privacy-environment-kit/blob/main/claude-doh-domains.txt) 检查 48 个具体主机名。展开可以查看每个主机的 Mihomo 路由、住宅节点一致性、DNS 上游和 HTTPS 响应。只有提供 IP 回显的地址会报告远端看到的 IP，其余地址通过各自的连接日志核对使用的住宅节点。收到 HTTP 403/404 表示 HTTPS 已接通，应用未验证该服务的登录或上报功能。
- 「网络环境」核对当前 Mac 的海外出口、SOCKS5 跳板、国内直连规则、TUN、开机自启、Fake-IP、国内与海外 DNS，以及断网开关的系统巡检状态。线上检查另用百度和哔哩哔哩验证国内直连，比较 TUN 和本地代理出口，并直连测试 IP 核对 TUN 出站。
- 首页可在「完整检查」和「仅本机」之间切换。仅本机结果页也可直接运行完整检查。Clash 配置与断网守护服务在两种模式下均会检查。在「选项」里可调整磨砂窗口背景。

首页角色「克劳德娘」由 metsh 创作。待机和查找动画转成透明 WebP 随应用提供，素材沿用 [CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/)。macOS 开启「减少动态效果」时显示角色静态图。[角色来源与授权](https://github.com/sherconan/dsh-task-mascot/blob/9f9bbe12b93aa722937f7024889899ce19f3c7cd/ART_LICENSE.md)

## 全屏开屏动画

应用每次冷启动时可在当前显示器全屏播放「月下持剑少女」，按原版时间轴显示两段英文字幕。原片约第 12 秒开始淡出，第 14 秒回到检查窗口。[上游字幕时间轴](https://github.com/wynneceles/ai-boot-animations/blob/c523e2c5fdbccdf31e8edd2701380021494a8d01/claude/Sources/main.swift#L35-L44)

点右上角「跳过」或按 Esc 可直接进入检查窗口。打开「设置…」（⌘,），可选择是否播放和调整画面透明度，下次启动时生效。macOS 开启「减少动态效果」时直接进入检查窗口。点检查主窗口左上角的红色关闭按钮会退出应用。

把上游原版 `claude/assets/intro.mp4` 放在 `~/Library/Application Support/ClaudePreflight/LaunchAnimation/intro.mp4` 即可启用。应用从本地播放，发布包不包含视频，缺少文件时直接进入检查窗口。分镜、动作与剪辑由 wynneceles 创作，作者享有权利的部分采用 CC BY-NC-ND 4.0，角色形象的著作权归原设计者。[原项目](https://github.com/wynneceles/ai-boot-animations/tree/main/claude) · [素材授权](https://github.com/wynneceles/ai-boot-animations/blob/main/claude/assets/LICENSE.md) · [音效署名](https://github.com/wynneceles/ai-boot-animations/blob/main/claude/CREDITS.md)

有本地原片时，可用 FFmpeg 导出 WAV 供本机使用。

```sh
ffmpeg -i "$HOME/Library/Application Support/ClaudePreflight/LaunchAnimation/intro.mp4" \
  -map 0:a:0 -vn -c:a pcm_s16le ClaudeBoot-Original.wav
```

## 检查范围与隐私

应用只读，使用 macOS 自带 Ruby 读取 YAML，使用本地 Mihomo 控制器读取规则和日志。它不会启动 Claude、登录账号、切换代理节点、修改配置或执行断网演练。外部服务可以看到探测来源。界面及命令行报告会显示本次测到的完整 IPv4，代理节点名、密码和控制器令牌不会写入报告。断网开关一项检查的是巡检服务状态，不能代替有管理员权限的 PF 核验与断网演练。

基础检查也参考了 [Claude Guardian](https://github.com/Claude-Guardian/Claude-Guardian)。应用不执行第三方仓库里的脚本。

## 从源码构建

使用配备 macOS 26 SDK 的 Xcode 和 SwiftPM。项目没有第三方依赖。

```sh
./script/build_and_run.sh
swift run ClaudePreflight --check
swift run ClaudePreflight --check --local-only
./script/package_dmg.sh
```

第一个命令构建和打开应用。两个 `swift run` 命令分别执行网络探测和本地检查并输出 JSON。最后一个命令生成通用版 DMG。
