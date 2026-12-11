import Foundation

enum TelemetryCheck {
    private struct Target: Sendable {
        let host: String
        var path = "/"
    }

    private struct Sample: Sendable {
        let host: String
        let response: HTTPSProbe
        let dnsStatus: Int?
        let hasIPv4: Bool
    }

    private static let articleHosts = """
        claude.ai claude.com clau.de anthropic.com claudeusercontent.com claudemcpcontent.com
        modelcontextprotocol.io sentry.io datadoghq.com growthbook.io segment.io siftscience.com
        usefathom.com hcaptcha.com challenges.cloudflare.com recaptcha.net stripe.com stripe.network
        stripecdn.com intercom.io intercomcdn.com withpersona.com datadoghq-browser-agent.com
        hexagon-analytics.com segment.com statsigapi.net claude.site cdnjs.cloudflare.com cdn.jsdelivr.net
        """
    private static let endpointHosts = """
        api.anthropic.com s-cdn.anthropic.com statsig.anthropic.com releases.claude.com downloads.claude.ai
        cdn.segment.com api.segment.io o1158394.ingest.us.sentry.io
        browser-intake-datadoghq.com browser-intake-datadoghq.eu browser-intake-us3-datadoghq.com
        browser-intake-us5-datadoghq.com browser-intake-ap1-datadoghq.com browser-intake-ap2-datadoghq.com
        browser-intake-ddog-gov.com accounts.google.com www.datadoghq-browser-agent.com
        sandbox.claudemcpcontent.com c3d80a4ed901ee05b21755a88273b4a4.claudemcpcontent.com
        """
    private static let paths = [
        "s-cdn.anthropic.com": "/s.js",
        "www.datadoghq-browser-agent.com": "/us1/v7/datadog-rum.js",
    ]
    private static let targets = (articleHosts + " " + endpointHosts).split(whereSeparator: \.isWhitespace).map {
        Target(host: String($0), path: paths[String($0)] ?? "/")
    }
    private static let domestic = ["www.baidu.com", "www.bilibili.com"]
    private static let address = "1.1.1.1"
    private static let title = "文章域名与遥测端点"

    static func run(_ controller: MihomoController?, selection: ExitSelection?) async -> [CheckRow] {
        let unavailable = [
            CheckRow("telemetry", title, .unknown, "读不到本地 Mihomo 连接日志，未发送域名探测。"),
            CheckRow("domesticProbe", "国内直连实测", .unknown, "缺少内核日志，未测试国内分流。"),
            CheckRow("ipProbe", "公网 IP 经 TUN", .unknown, "缺少内核日志，未测试直接访问公网 IP。"),
        ]
        guard let controller else { return unavailable }
        let probes = targets + domestic.map { Target(host: $0) } + [Target(host: address, path: "/cdn-cgi/trace")]
        let stream = MihomoLogStream(controller: controller, hosts: Set(probes.map(\.host)))
        defer { stream.close() }
        guard await LocalCommand.background({ stream.waitForUpgrade() }) else { return unavailable }
        let results = await withTaskGroup(of: Sample.self, returning: [String: Sample].self) { group in
            var queue = probes.makeIterator()
            for _ in 0..<10 {
                if let target = queue.next() { group.addTask { await probe(target, controller: controller, logs: stream) } }
            }
            var samples: [String: Sample] = [:]
            for await sample in group {
                samples[sample.host] = sample
                if let target = queue.next() { group.addTask { await probe(target, controller: controller, logs: stream) } }
            }
            return samples
        }
        let evidence = results.mapValues { stream.evidence(for: $0.host, probe: $0.response) }
        let children = targets.compactMap { target in
            results[target.host].map { row($0, evidence: evidence[target.host] ?? .init(), selection: selection) }
        }
        let overseas = children.filter { evidence[$0.id]?.routes == [ClashSnapshot.overseas] }.count
        let sameNode = selection.map { selected in
            children.filter { evidence[$0.id]?.uses(selected) == true }.count
        }
        let doh = children.filter { evidence[$0.id]?.resolvers == ["Cloudflare DoH"] }.count
        let replies = targets.filter { results[$0.host]?.response.status != nil }.count
        let nodeSummary = sameNode.map { "，\($0) 个确认使用同一住宅 SOCKS5" } ?? "，住宅节点未确认"
        let telemetry = CheckRow("telemetry", title, aggregate(children),
            "\(overseas)/\(targets.count) 个主机确认走「海外出口」\(nodeSummary)。\(doh) 个使用 Cloudflare DoH，\(replies) 个有 HTTPS 响应。",
            children: children)
        let domesticRows = domestic.compactMap { host in
            results[host].map { row($0, evidence: evidence[host] ?? .init(), selection: nil, domestic: true) }
        }
        let direct = CheckRow("domesticProbe", "国内直连实测", aggregate(domesticRows),
            "用百度和哔哩哔哩核对 DIRECT、国内解析器和 HTTPS。", children: domesticRows)
        let ip = evidence[address] ?? .init()
        let ipStatus = results[address]?.response.status
        let ipRoute = ip.routes == [ClashSnapshot.overseas]
        let sameIPNode = selection.map(ip.uses)
        let ipVerdict: CheckStatus
        if ip.routes.isEmpty || (ipRoute && sameIPNode == nil) { ipVerdict = .unknown }
        else if !ipRoute || sameIPNode == false { ipVerdict = .fail }
        else { ipVerdict = ipStatus == nil ? .warning : .pass }
        let ipCheck = CheckRow("ipProbe", "公网 IP 经 TUN", ipVerdict,
            "直接连接 \(address) · " + (ipRoute ? "海外出口" : ip.routes.isEmpty ? "未捕获出站" : "出站不符")
                + (ipRoute ? sameIPNode.map { $0 ? " · 同一住宅节点" : " · 住宅节点不一致" } ?? " · 住宅节点未确认" : "")
                + (ipStatus.map { " · HTTPS \($0)" } ?? " · 无 HTTPS 响应"))
        return [telemetry, direct, ipCheck]
    }

    private static func probe(_ target: Target, controller: MihomoController, logs: MihomoLogStream) async -> Sample {
        await LocalCommand.background {
            let dns = target.host == address ? nil : controller.get("/dns/query?name=\(target.host)&type=A")
            let answers = dns?["Answer"] as? [[String: Any]] ?? []
            let response = HTTPSProbe.run("https://" + target.host + target.path, head: true)
            if target.host != address {
                // Mihomo's DNS policy ignores case, while its resolver cache keys include the question spelling.
                // Retry with a different cache key only when the first query did not reveal the upstream.
                for type in ["A", "CAA", "TXT"] where !logs.observedResolver(target.host) {
                    let spelling = target.host.enumerated().map { index, character in
                        index == 0 || Bool.random() ? character.uppercased() : String(character)
                    }.joined()
                    _ = controller.get("/dns/query?name=\(spelling)&type=\(type)")
                }
            }
            return Sample(host: target.host, response: response,
                          dnsStatus: dns?["Status"] as? Int, hasIPv4: answers.contains { $0["type"] as? Int == 1 })
        }
    }

    private static func row(_ sample: Sample, evidence: MihomoLogStream.Evidence, selection: ExitSelection?, domestic: Bool = false) -> CheckRow {
        let expectedRoute = domestic ? "DIRECT" : ClashSnapshot.overseas
        let expectedDNS = domestic ? "国内 DNS" : "Cloudflare DoH"
        let routeOK = evidence.routes == [expectedRoute]
        let sameNode = selection.map(evidence.uses)
        let dnsOK = evidence.resolvers == [expectedDNS]
        let route = evidence.routes.isEmpty ? "未捕获出站" : evidence.routes.sorted().joined(separator: " / ")
        let rule = evidence.rules.isEmpty ? "" : "（" + evidence.rules.sorted().joined(separator: " / ") + "）"
        let resolver = evidence.resolvers.isEmpty ? "上游未确认" : evidence.resolvers.sorted().joined(separator: " / ")
        let reachable: String
        if let status = sample.response.status { reachable = "HTTPS \(status)" }
        else if sample.dnsStatus == 3 { reachable = "NXDOMAIN" }
        else if sample.dnsStatus == 0 && !sample.hasIPv4 { reachable = "无 IPv4 记录" }
        else { reachable = "无 HTTPS 响应" }
        let status: CheckStatus
        if (!routeOK && !evidence.routes.isEmpty) || (!dnsOK && !evidence.resolvers.isEmpty)
            || (routeOK && sameNode == false) { status = .fail }
        else if !routeOK || !dnsOK || (!domestic && sameNode == nil) { status = .unknown }
        else if sample.response.status == nil { status = .warning }
        else { status = .pass }
        let node = routeOK && !domestic
            ? sameNode.map { $0 ? " · 同一住宅节点" : " · 住宅节点不一致" } ?? " · 住宅节点未确认"
            : ""
        return CheckRow(sample.host, sample.host, status, "\(route)\(rule)\(node) · \(resolver) · \(reachable)")
    }

    private static func aggregate(_ rows: [CheckRow]) -> CheckStatus {
        if rows.contains(where: { $0.status == .fail }) { return .fail }
        if rows.isEmpty || rows.contains(where: { $0.status == .unknown }) { return .unknown }
        if rows.contains(where: { $0.status == .warning }) { return .warning }
        return .pass
    }
}
