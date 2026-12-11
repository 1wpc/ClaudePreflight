import SwiftUI

struct CheckResultsView: View {
    let report: CheckReport
    let selectedOnline: Bool
    let running: Bool
    let start: (Bool) -> Void

    private static let localIDs: Set<String> = ["route", "runtime", "chain", "rules", "policy", "udpRules"]
    private static let separateIDs: Set<String> = ["exit", "telemetry", "guard"]

    private var attention: [CheckRow] { report.rows.filter { $0.status != .pass } }
    private var passed: [CheckRow] { report.rows.filter { $0.status == .pass } }
    private var orderedRows: [CheckRow] { attention + passed }
    private var hasFailure: Bool { report.rows.contains { $0.status == .fail } }
    private var localRows: [CheckRow] { orderedRows.filter { Self.localIDs.contains($0.id) } }
    private var networkRows: [CheckRow] {
        orderedRows.filter { !Self.localIDs.contains($0.id) && !Self.separateIDs.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                summary

                if let exit = report.rows.first(where: { $0.id == "exit" }) {
                    ResultSection(title: "出口 IP", rows: [exit])
                }
                if let telemetry = report.rows.first(where: { $0.id == "telemetry" }) {
                    let title = telemetry.children.map { "遥测域名（\($0.count) 个）" } ?? "遥测域名"
                    ResultSection(title: title, rows: [telemetry])
                }
                if !localRows.isEmpty {
                    ResultSection(title: "Clash 与本机配置", rows: localRows)
                }
                if let guardRow = report.rows.first(where: { $0.id == "guard" }) {
                    ResultSection(title: "断网守护服务", rows: [guardRow])
                }
                if !networkRows.isEmpty {
                    ResultSection(title: "其他网络实测", rows: networkRows)
                }

                Text("只读检查。开启外部探测时会查询 DNS 并测试公开地址的连接。")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 3)
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 25)
            .frame(maxWidth: 820)
            .frame(maxWidth: .infinity)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 17) {
            HStack(spacing: 14) {
                statusSymbol
                VStack(alignment: .leading, spacing: 5) {
                    Text(statusTitle)
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(PreflightTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text((running ? "上次 " : "") + "\(passed.count) / \(report.rows.count) 项通过 · " +
                         (report.online ? "完整检查" : "仅本机检查"))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }

            if let address = report.publicIPv4 {
                Divider()
                HStack(spacing: 8) {
                    Text("实测出口 IPv4").foregroundStyle(.secondary)
                    Spacer()
                    Text(address)
                        .font(.body.monospacedDigit().weight(.semibold))
                        .textSelection(.enabled)
                    if let country = report.publicCountry {
                        Text(country).foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            }

            if !report.online {
                Text("完整检查还包括出口 IP、遥测域名和其他网络实测。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Label(report.date.formatted(date: .omitted, time: .shortened), systemImage: "clock")
                    .font(.footnote.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("上次检查 " + report.date.formatted(date: .omitted, time: .shortened))
                Spacer()
                if !report.online {
                    Button("重查本机") { start(false) }
                        .controlSize(.large)
                        .disabled(running)
                }
                let nextOnline = !report.online || selectedOnline
                CheckActionButton(title: nextOnline ? "运行完整检查" : "运行本机检查", running: running) {
                    start(nextOnline)
                }
                    .controlSize(.large)
            }
        }
        .padding(20)
        .background(PreflightTheme.surface.opacity(0.86), in: .rect(cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22)
                .strokeBorder(PreflightTheme.accent.opacity(0.15))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    private var statusTitle: String {
        if running { return selectedOnline ? "正在进行完整检查" : "正在检查本机" }
        if hasFailure { return "发现异常" }
        if !attention.isEmpty { return "\(attention.count) 项需要留意" }
        return report.online ? "完整检查已通过" : "本机检查已通过"
    }

    private var statusColor: Color {
        if hasFailure { return .red }
        return attention.isEmpty ? .green : .orange
    }

    private var symbol: some View {
        Image(systemName: hasFailure ? "xmark.shield" : attention.isEmpty ? "checkmark.shield" : "exclamationmark.shield")
            .font(.system(size: 23, weight: .medium))
            .foregroundStyle(statusColor)
            .frame(width: 52, height: 52)
            .accessibilityHidden(true)
    }

    @ViewBuilder private var statusSymbol: some View {
        if #available(macOS 26.0, *) {
            symbol.glassEffect(.regular.tint(statusColor.opacity(0.14)), in: .rect(cornerRadius: 15))
        } else {
            symbol.background(statusColor.opacity(0.1), in: .rect(cornerRadius: 15))
        }
    }
}
