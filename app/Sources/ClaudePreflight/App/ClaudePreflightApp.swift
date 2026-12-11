import Foundation
import SwiftUI

@main
struct EntryPoint {
    @MainActor static func main() async {
        if CommandLine.arguments.contains("--check") {
            let report = await NetworkCheck.run(online: !CommandLine.arguments.contains("--local-only"))
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            if let encoded = try? encoder.encode(report), let json = String(data: encoded, encoding: .utf8) {
                print(json)
            }
            return
        }
        ClaudePreflightApp.main()
    }
}

struct ClaudePreflightApp: App {
    @State private var launchAnimation = LaunchAnimation()

    var body: some Scene {
        Window("Claude 启动前检查", id: "preflight") { ContentView(launchAnimation: launchAnimation) }
            .defaultSize(width: 680, height: 650)
            .windowToolbarStyle(.unifiedCompact)

        Settings { SettingsView() }
    }
}
