import Foundation

enum GuardCheck {
    static func run() -> CheckRow {
        let name = "local.clash-guard"
        let folder = "/Library/Application Support/clash-guard"
        let files = FileManager.default
        let plist = files.fileExists(atPath: "/Library/LaunchDaemons/\(name).plist")
        let armed = files.fileExists(atPath: folder + "/armed")
        let off = files.isExecutableFile(atPath: folder + "/off.sh")
        let job = LocalCommand.text("/bin/launchctl", ["print", "system/" + name])
        guard job != nil || plist || armed else {
            return CheckRow("guard", "断网开关", .fail, "未找到 local.clash-guard 系统服务或启用标记。")
        }
        guard plist, armed, off, let job else {
            return CheckRow("guard", "断网开关", .fail, "系统服务、启用标记或解除脚本不齐全。")
        }
        guard job.contains("last exit code = 0"), job.contains("run interval = 5 seconds") else {
            return CheckRow("guard", "断网开关", .warning, "服务已加载，但上次巡检未确认成功，或巡检间隔有变化。")
        }
        return CheckRow("guard", "断网开关", .pass,
                        "已启用，系统服务每 5 秒巡检且上次退出码为 0。普通用户无法直接读取 PF 锚点，本次未做断网演练。")
    }
}
