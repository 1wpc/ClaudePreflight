import SwiftUI

struct ResultSection: View {
    let title: String
    let rows: [CheckRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
                .foregroundStyle(PreflightTheme.ink)
                .accessibilityAddTraits(.isHeader)
                .padding(.leading, 3)
            VStack(spacing: 0) {
                ForEach(rows) { row in
                    if let children = row.children, !children.isEmpty {
                        DisclosureGroup {
                            VStack(spacing: 0) {
                                ForEach(children) { child in
                                    ResultRow(row: child)
                                }
                            }
                            .textSelection(.enabled)
                        } label: {
                            ResultRow(row: row)
                        }
                        .padding(.leading, 12)
                    } else {
                        ResultRow(row: row)
                    }
                    if row.id != rows.last?.id {
                        Divider().padding(.leading, 43)
                    }
                }
            }
            .background {
                RoundedRectangle(cornerRadius: 15)
                    .fill(PreflightTheme.surface.opacity(0.72))
                    .overlay {
                        RoundedRectangle(cornerRadius: 15)
                            .strokeBorder(PreflightTheme.accent.opacity(0.14))
                    }
            }
        }
    }
}

private struct ResultRow: View {
    let row: CheckRow

    private var indicator: (symbol: String, color: Color) {
        switch row.status {
        case .pass: ("checkmark.circle.fill", .green)
        case .warning: ("exclamationmark.circle.fill", .orange)
        case .fail: ("xmark.circle.fill", .red)
        case .unknown: ("questionmark.circle", .secondary)
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: indicator.symbol)
                .foregroundStyle(indicator.color)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 20)
                .padding(.top, 1)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(row.title).font(.callout.weight(.semibold))
                Text(row.detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(row.status.label)
                .font(.footnote.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.top, 2)
        }
        .padding(.horizontal, 13)
        .padding(.vertical, 11)
        .accessibilityElement(children: .combine)
    }
}
