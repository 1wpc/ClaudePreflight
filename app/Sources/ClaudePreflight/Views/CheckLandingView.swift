import SwiftUI

struct CheckLandingView: View {
    @Binding var online: Bool
    let running: Bool
    let start: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            CheckMascot(running: running)

            VStack(spacing: 9) {
                Text(running ? "正在检查环境" : "启动前检查")
                    .font(.system(size: 38, weight: .semibold))
                    .tracking(-0.8)
                    .foregroundStyle(PreflightTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(description)
                    .font(.body)
                    .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.center)
            .contentTransition(.opacity)
            .padding(.top, 20)

            Picker("检查范围", selection: $online) {
                Text("完整检查").tag(true)
                Text("仅本机").tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 224)
            .disabled(running)
            .padding(.top, 21)

            CheckActionButton(title: online ? "开始完整检查" : "开始本机检查", running: running, action: start)
                .controlSize(.extraLarge)
                .padding(.top, 12)

            HStack(alignment: .top, spacing: 24) {
                coverage("本机配置", icon: "slider.horizontal.3", detail: "分流、链式代理、TUN 与断网开关")
                coverage(
                    "外部网络探测", icon: "globe",
                    detail: online ? "出口 IP、遥测域名、直连与 DNS" : "选择完整检查可运行外部探测"
                )
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .frame(maxWidth: 480)
            .background(PreflightTheme.surface.opacity(0.74), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(PreflightTheme.accent.opacity(0.15))
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .padding(.top, 30)

            Text(online ? "只读检查 · 外部探测会查询 DNS 并连接公开服务" : "只读取本机配置与运行状态")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 20)
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 26)
    }

    private var description: String {
        if running {
            return online ? "正在读取代理配置并采集网络样本。" : "正在读取本机代理配置与运行状态。"
        }
        return "在打开 Claude Desktop 前，核对代理与网络环境。"
    }

    private func coverage(_ title: String, icon: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(PreflightTheme.accent)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(PreflightTheme.ink)
                Text(detail).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct CheckActionButton: View {
    let title: String
    let running: Bool
    let action: () -> Void

    var body: some View {
        if #available(macOS 26.0, *) {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderedProminent)
        }
    }

    private var button: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                if running {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .accessibilityHidden(true)
                }
                Text(running ? "检查中…" : title)
                    .fontWeight(.semibold)
            }
            .frame(minWidth: 92)
            .padding(.horizontal, 6)
            .contentTransition(.opacity)
        }
        .keyboardShortcut(.defaultAction)
        .buttonBorderShape(.capsule)
        .tint(PreflightTheme.action)
        .disabled(running)
    }
}
