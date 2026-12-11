import Darwin
import Foundation

enum PublicExitCheck {
    struct Measurement: Sendable {
        let address: String
        let country: String?
    }

    struct Result: Sendable {
        let primary: Measurement?
        let row: CheckRow
    }

    private struct Endpoint: Sendable {
        let host: String
        let path: String
        var proxyPort: Int? = nil

        var label: String {
            if proxyPort != nil { return host + "（本地 HTTP 代理）" }
            if host == "www.cloudflare.com" { return host + "（TUN）" }
            return host
        }

        func measurement(_ response: HTTPSProbe) -> Measurement? {
            guard response.status == 200 else { return nil }
            let address: String?
            let country: String?
            if path == "/cdn-cgi/trace" {
                let lines = response.body.split(separator: "\n")
                address = lines.first(where: { $0.hasPrefix("ip=") }).map { String($0.dropFirst(3)) }
                country = lines.first(where: { $0.hasPrefix("loc=") }).map { String($0.dropFirst(4)) }
            } else {
                let json = LocalCommand.json(Data(response.body.utf8))
                address = json?["ip"] as? String
                country = json?["country"] as? String
            }
            guard let address, NetworkCheck.addressFamily(address, AF_INET) else { return nil }
            return Measurement(address: address, country: country.flatMap { NetworkCheck.validCountry($0) ? $0 : nil })
        }
    }

    static func run(_ snapshot: ClashSnapshot) async -> Result {
        // Read-only public endpoints. Claude's Cloudflare edges also return the IP they see.
        let trace = ["www.cloudflare.com", "claude.ai", "claude.com", "api.anthropic.com",
                     "anthropic.com", "claudeusercontent.com"]
        var endpoints = trace.map { Endpoint(host: $0, path: "/cdn-cgi/trace") }
        endpoints += [Endpoint(host: "api.ipify.org", path: "/?format=json"),
                      Endpoint(host: "ipinfo.io", path: "/json")]
        if let port = snapshot.port {
            endpoints.append(Endpoint(host: trace[0], path: "/cdn-cgi/trace", proxyPort: port))
        }
        let stream: MihomoLogStream?
        if let controller = snapshot.controller {
            stream = MihomoLogStream(controller: controller, hosts: Set(endpoints.map(\.host)))
        } else {
            stream = nil
        }
        defer { stream?.close() }
        if let stream { _ = await LocalCommand.background { stream.waitForUpgrade() } }
        let responses = await withTaskGroup(of: (Int, HTTPSProbe).self, returning: [Int: HTTPSProbe].self) { group in
            for (index, endpoint) in endpoints.enumerated() {
                group.addTask {
                    let probe = await LocalCommand.background {
                        HTTPSProbe.run("https://" + endpoint.host + endpoint.path, proxyPort: endpoint.proxyPort)
                    }
                    return (index, probe)
                }
            }
            var results: [Int: HTTPSProbe] = [:]
            for await (index, probe) in group { results[index] = probe }
            return results
        }
        let measurements = endpoints.enumerated().compactMap { index, endpoint in
            responses[index].flatMap(endpoint.measurement)
        }
        let primary = responses[0].flatMap(endpoints[0].measurement) ?? measurements.first
        let children = endpoints.enumerated().map { index, endpoint in
            let probe = responses[index]
            let measure = probe.flatMap(endpoint.measurement)
            let flow = probe.flatMap { stream?.evidence(for: endpoint.host, probe: $0) }
            let sameNode = snapshot.selection.flatMap { selection in
                flow.flatMap { $0.outbound.isEmpty ? nil : $0.uses(selection) }
            }
            let wrongRoute = flow.map { !$0.routes.isEmpty && $0.routes != [ClashSnapshot.overseas] } ?? false
            let different = measure.map { $0.address != primary?.address } ?? false
            let regionWrong = measure?.country.map { ["CN", "HK", "MO"].contains($0) } ?? false
            let status: CheckStatus
            if different || regionWrong || wrongRoute || sameNode == false { status = .fail }
            else if measure == nil || sameNode == nil { status = .unknown }
            else { status = .pass }
            let ip = measure.map { $0.address + ($0.country.map { "（" + $0 + "）" } ?? "") }
            let visible = ip ?? (probe?.status.map { "HTTPS \($0)，未回报 IPv4" } ?? "未取得 HTTPS 响应")
            let route = wrongRoute ? "出站规则不符" :
                sameNode.map { $0 ? "同一住宅节点" : "住宅节点不一致" } ?? "节点未确认"
            let suffix = different ? " · IP 不一致" : regionWrong ? " · 出口地区不符" : ""
            return CheckRow("exit-\(index)", endpoint.label, status, "\(visible) · \(route)\(suffix)")
        }
        let status: CheckStatus
        if children.contains(where: { $0.status == .fail }) { status = .fail }
        else if snapshot.port == nil || children.contains(where: { $0.status == .unknown }) { status = .unknown }
        else { status = .pass }
        let matching = measurements.filter { $0.address == primary?.address }.count
        let detail = "\(matching)/\(endpoints.count) 次回报同一个 IPv4，覆盖 Claude、Anthropic 和独立 IP 检测服务。"
            + (snapshot.port == nil ? " 当前未识别本地 HTTP 代理端口。" : "")
        return Result(primary: primary, row: CheckRow("exit", "海外出口 IP 一致性", status, detail, children: children))
    }
}
