import SwiftUI

struct SettingsView: View {
    @AppStorage(LaunchAnimation.preferenceKey) private var showLaunchAnimation = true
    @AppStorage(LaunchAnimation.transparencyKey) private var launchTransparency = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Form {
            Section {
                Toggle("启动时播放全屏开屏动画", isOn: $showLaunchAnimation)
                LabeledContent("画面透明度") {
                    HStack {
                        Slider(value: $launchTransparency, in: 0...100, step: 1) {
                            Text("画面透明度")
                        }
                        .labelsHidden()
                        .accessibilityValue(launchTransparency.formatted(.number.precision(.fractionLength(0))) + "%")
                        .frame(width: 135)
                        Text(launchTransparency / 100, format: .percent.precision(.fractionLength(0)))
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                            .frame(width: 42, alignment: .trailing)
                            .accessibilityHidden(true)
                    }
                }
                .disabled(!showLaunchAnimation || reduceMotion)
            } header: {
                Text("启动")
            } footer: {
                if reduceMotion {
                    Text("macOS 已开启「减少动态效果」，启动时会直接进入检查窗口。")
                } else if LaunchAnimation.localVideoURL == nil {
                    Text("添加本地动画文件后，重新启动应用即可播放。")
                } else {
                    Text("下次启动时生效。0% 为完全不透明。播放时可点「跳过」或按 Esc。")
                }
            }
            Section("素材") {
                Link(
                    "克劳德娘 · metsh（CC BY-SA 4.0）",
                    destination: URL(string: "https://github.com/sherconan/dsh-task-mascot/blob/9f9bbe12b93aa722937f7024889899ce19f3c7cd/ART_LICENSE.md")!
                )
            }
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
        .background(PreflightTheme.canvas)
        .tint(PreflightTheme.action)
        .frame(width: 460)
        .fixedSize(horizontal: false, vertical: true)
    }
}
