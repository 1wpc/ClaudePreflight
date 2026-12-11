import Darwin
import Foundation

enum NetworkCheck {
    static func run(online: Bool) async -> CheckReport {
        async let local = LocalCommand.background { ClashSnapshot.read() }
        async let guardCheck = LocalCommand.background { GuardCheck.run() }
        let snapshot = await local
        async let route = LocalCommand.background { routeRow(expected: snapshot.tunDevice) }
        var rows = [await route] + snapshot.rows + [await guardCheck]
        var publicExit: PublicExitCheck.Measurement?
        if online {
            async let telemetry = TelemetryCheck.run(snapshot.controller, selection: snapshot.selection)
            async let egress = PublicExitCheck.run(snapshot)
            async let udp = LocalCommand.background { StunProbe.mappedIPv4() }
            async let dns = LocalCommand.background { resolvers() }
            async let ipv6 = LocalCommand.background { ipv6Row() }
            async let fakeIP = LocalCommand.background { fakeIPRow() }
            let exit = await egress
            publicExit = exit.primary
            rows.append(exit.row)
            rows.append(dnsRow(await dns, exitCountry: publicExit?.country))
            rows.append(await ipv6)
            rows.append(await fakeIP)
            rows.append(udpRow(await udp, tcp: publicExit?.address))
            rows.append(contentsOf: await telemetry)
            rows.append(await LocalCommand.background { selectionRow(snapshot) })
        }
        return CheckReport(date: Date(), online: online, publicIPv4: publicExit?.address,
                           publicCountry: publicExit?.country, rows: rows)
    }

    private static func routeRow(expected: String?) -> CheckRow {
        let raw = LocalCommand.text("/sbin/route", ["-n", "get", "1.1.1.1"])
        guard let line = raw?.split(separator: "\n").first(where: { $0.contains("interface:") }),
              let name = line.split(whereSeparator: \.isWhitespace).last else {
            return CheckRow("route", "IPv4 路由", .unknown, "未找到测试目标的 IPv4 路由。")
        }
        guard let expected else {
            return CheckRow("route", "IPv4 路由", .unknown, "系统使用 \(name)，当前 Clash TUN 网卡未确认。")
        }
        return CheckRow("route", "IPv4 路由", name == expected ? .pass : .fail,
            name == expected ? "到测试地址的路由经过 Clash 的 \(expected)。"
                : "到测试地址的路由经过 \(name)，预期网卡为 \(expected)。")
    }

    private static func selectionRow(_ snapshot: ClashSnapshot) -> CheckRow {
        guard let first = snapshot.selection, let last = snapshot.controller?.exitSelection() else {
            return CheckRow("selection", "代理节点稳定性", .unknown, "未能读全检查起止的住宅节点和跳板选择。")
        }
        let same = first == last
        return CheckRow("selection", "代理节点稳定性", same ? .pass : .fail,
                        same ? "检查开始及结束时，选中的住宅节点和跳板一致。"
                             : "检查期间住宅节点或跳板发生变化，请用当前选择重新检查。")
    }

    private static func dnsRow(_ countries: [String]?, exitCountry: String?) -> CheckRow {
        guard let countries, !countries.isEmpty else {
            return CheckRow("dns", "系统 DNS 样本", .unknown, "测试服务未返回可用的递归解析器样本。")
        }
        let regions = countries.joined(separator: "、")
        guard let exitCountry else {
            return CheckRow("dns", "系统 DNS 样本", .unknown, "观察到解析器地区 \(regions)。缺少 HTTPS 出口样本用于比较。")
        }
        let mismatch = countries.contains { $0 != exitCountry }
        return CheckRow("dns", "系统 DNS 样本", mismatch ? .warning : .pass,
            mismatch ? "解析器地区为 \(regions)，HTTPS 出口为 \(exitCountry)。地区差异需要结合规则判断。"
                     : "本次测试观察到的解析器地区为 \(regions)，与 HTTPS 出口一致。")
    }

    private static func resolvers() -> [String]? {
        guard let data = LocalCommand.curl(["-4", "https://bash.ws/id"]),
              let id = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
              id.range(of: "^[a-z0-9]{8,40}$", options: .regularExpression) != nil else { return nil }
        // With fake-ip, a connection causes the proxy core to resolve the unique DNS name.
        DispatchQueue.concurrentPerform(iterations: 6) { i in
            _ = LocalCommand.curl(["-4", "--max-time", "2", "-o", "/dev/null", "http://\(i + 1).\(id).bash.ws/"])
        }
        Thread.sleep(forTimeInterval: 1)
        guard let rows = LocalCommand.curl(["-4", "https://bash.ws/dnsleak/test/\(id)?json"]),
              let entries = (try? JSONSerialization.jsonObject(with: rows)) as? [[String: Any]] else { return nil }
        let countries = entries.compactMap { item -> String? in
            guard item["type"] as? String == "dns",
                  let code = (item["country"] as? String)?.uppercased(), validCountry(code) else { return nil }
            return code
        }
        return Set(countries).sorted()
    }

    private static func fakeIPRow() -> CheckRow {
        let output = LocalCommand.text("/usr/bin/dscacheutil", ["-q", "host", "-a", "name", "claude.ai"]) ?? ""
        let addresses = output.split(separator: "\n").compactMap { line -> String? in
            let pair = line.split(whereSeparator: \.isWhitespace)
            guard pair.count == 2, ["ip_address:", "ipv6_address:"].contains(pair[0]) else { return nil }
            return String(pair[1])
        }
        let fake = addresses.allSatisfy { ($0.hasPrefix("198.18.") || $0.hasPrefix("198.19.")) && addressFamily($0, AF_INET) }
        let detail = addresses.isEmpty ? "系统解析未返回地址，无法确认 Fake-IP。"
            : fake ? "系统为 claude.ai 返回了 Fake-IP，未观测到 IPv6 地址。"
            : "系统为 claude.ai 返回了非 Fake-IP 或 IPv6 地址，可能是缓存或 DNS 路径发生变化。"
        return CheckRow("fakeIP", "系统 Fake-IP 样本", addresses.isEmpty ? .unknown : fake ? .pass : .warning, detail)
    }

    private static func ipv6Row() -> CheckRow {
        let url = "https://api6.ipify.org/?format=json"
        let ip = LocalCommand.json(LocalCommand.curl(["-6", url]))?["ip"] as? String
        if let ip, addressFamily(ip, AF_INET6) {
            return CheckRow("ipv6", "公网 IPv6", .warning, "测到了公网 IPv6 出口。工具尚无法确认它与 IPv4 是否经过同一条代理链。")
        }
        let route = LocalCommand.text("/sbin/route", ["-n", "get", "-inet6", "2606:4700:4700::1111"])
        if route?.contains("interface:") == true {
            return CheckRow("ipv6", "公网 IPv6", .unknown, "系统有到测试地址的 IPv6 路由，但测试未返回公网 IPv6 地址。")
        }
        return CheckRow("ipv6", "公网 IPv6", .pass, "当前网络未测到公网 IPv6 出口，也未找到到测试地址的 IPv6 路由。")
    }

    private static func udpRow(_ mappedIP: String?, tcp: String?) -> CheckRow {
        guard let mappedIP, let tcp else {
            return CheckRow("udp", "通用 UDP / STUN", .unknown, "缺少 STUN 响应或 HTTPS 出口。一次超时无法证明 UDP 已被阻断。")
        }
        let same = mappedIP == tcp
        return CheckRow("udp", "通用 UDP / STUN", same ? .pass : .warning,
            same ? "Cloudflare STUN 与 HTTPS 测到相同 IPv4 出口。"
                 : "通用 STUN 出口与 HTTPS 不一致。此项测试不经过 Claude 专用 UDP 规则。")
    }

    static func validCountry(_ value: String) -> Bool {
        value.range(of: "^[A-Z]{2}$", options: .regularExpression) != nil
    }

    static func addressFamily(_ text: String, _ family: Int32) -> Bool {
        var address = in6_addr()
        return inet_pton(family, text, &address) == 1
    }
}
