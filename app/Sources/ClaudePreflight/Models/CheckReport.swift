import Foundation

enum CheckStatus: String, Codable, Sendable {
    case pass, warning, fail, unknown

    var label: String {
        switch self {
        case .pass: "通过"
        case .warning: "留意"
        case .fail: "异常"
        case .unknown: "未确认"
        }
    }
}

struct CheckRow: Identifiable, Codable, Sendable {
    let id: String
    let title: String
    let status: CheckStatus
    let detail: String
    let children: [CheckRow]?

    init(_ id: String, _ title: String, _ status: CheckStatus, _ detail: String, children: [CheckRow]? = nil) {
        self.id = id
        self.title = title
        self.status = status
        self.detail = detail
        self.children = children
    }
}

struct CheckReport: Codable, Sendable {
    let date: Date
    let online: Bool
    let publicIPv4: String?
    let publicCountry: String?
    let rows: [CheckRow]

    var summary: String {
        if rows.contains(where: { $0.status == .fail }) { return "发现需要处理的异常" }
        if rows.contains(where: { $0.status == .warning || $0.status == .unknown }) { return "部分项目需要留意" }
        return "已通过本次抽查"
    }
}
