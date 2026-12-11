import Darwin
import Foundation

struct ExitSelection: Equatable, Sendable {
    let egress: String
    let jump: String

    init?(proxies: [String: [String: Any]]) {
        guard let group = proxies[ClashSnapshot.overseas], group["type"] as? String == "Selector",
              let egress = group["now"] as? String, group["all"] as? [String] == [egress],
              let leaf = proxies[egress], leaf["type"] as? String == "Socks5",
              leaf["udp"] as? Bool == false, leaf["dialer-proxy"] as? String == ClashSnapshot.jump,
              let relay = proxies[ClashSnapshot.jump], relay["type"] as? String == "Selector",
              let jump = relay["now"] as? String, let node = proxies[jump], node["all"] == nil,
              let type = node["type"] as? String, !["Direct", "Reject", "Pass", "Compatible"].contains(type) else { return nil }
        self.egress = egress
        self.jump = jump
    }

    func matches(_ route: String) -> Bool {
        route == ClashSnapshot.overseas + "[" + egress + "]"
    }
}

struct MihomoController: Sendable {
    let socket: String
    let secret: String

    func exitSelection() -> ExitSelection? {
        guard let proxies = get("/proxies")?["proxies"] as? [String: [String: Any]] else { return nil }
        return ExitSelection(proxies: proxies)
    }

    func get(_ path: String) -> [String: Any]? {
        let escaped = secret.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let auth = Data("header = \"Authorization: Bearer \(escaped)\"\n".utf8)
        return LocalCommand.json(LocalCommand.curl(
            ["--unix-socket", socket, "--config", "-", "http://localhost" + path],
            config: auth
        ))
    }
}

struct ClashSnapshot: Sendable {
    static let overseas = "海外出口"
    static let jump = "跳板"
    private static let claude = ["claude.ai", "claude.com", "anthropic.com", "claudeusercontent.com", "claudemcpclient.com"]
    private static let domesticDNS = Set(["223.5.5.5", "119.29.29.29"])

    let port: Int?
    let controller: MihomoController?
    let selection: ExitSelection?
    let tunDevice: String?
    let rows: [CheckRow]

    private static let readConfig = """
    # encoding: UTF-8
    config = YAML.safe_load(File.read(ARGV[0], encoding: 'UTF-8'), aliases: true) || {}
    verge = File.file?(ARGV[1]) ? YAML.safe_load(File.read(ARGV[1], encoding: 'UTF-8'), aliases: true) : {}
    dns = (config['dns'] || {}).select { |k,_| %w[enable ipv6 enhanced-mode nameserver nameserver-policy direct-nameserver proxy-server-nameserver].include?(k) }
    providers = (config['rule-providers'] || {}).select { |k,_| %w[guard-cn-direct guard-cn-cidr].include?(k) }
    residential = Array(config['proxies']).find { |p| p['type'] == 'socks5' && p['dialer-proxy'] == '跳板' }
    puts JSON.generate(port: config['mixed-port'], secret: config['secret'], auto: (verge || {})['enable_auto_launch'],
      dns: dns, providers: providers, rules: Array(config['rules']).grep(/guard-cn-cidr/),
      residential_cidr: residential && "#{residential['server']}/32")
    """

    static func read() -> ClashSnapshot {
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/io.github.clash-verge-rev.clash-verge-rev")
        let disk = LocalCommand.json(LocalCommand.run("/usr/bin/ruby", [
            "-ryaml", "-rjson", "-e", readConfig,
            directory.appendingPathComponent("clash-verge.yaml").path,
            directory.appendingPathComponent("verge.yaml").path,
        ]))
        let port = (disk?["port"] as? Int).flatMap { (1...65535).contains($0) ? $0 : nil }
        let dnsRow = configuredDNS(disk?["dns"] as? [String: Any])
        guard let secret = disk?["secret"] as? String, !secret.isEmpty, secret.count < 512,
              !secret.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains) else {
            return unavailable(port: port, dns: dnsRow)
        }
        let controller = MihomoController(socket: "/var/run/clash-verge-service/users/\(getuid())/verge-mihomo.sock",
                                          secret: secret)
        guard let config = controller.get("/configs"),
              let rules = controller.get("/rules")?["rules"] as? [[String: Any]],
              let proxies = controller.get("/proxies")?["proxies"] as? [String: [String: Any]] else {
            return unavailable(port: port, dns: dnsRow)
        }
        let tun = config["tun"] as? [String: Any]
        let configuredDevice = tun?["device"] as? String
        let tunDevice = configuredDevice.flatMap { name in
            LocalCommand.text("/sbin/ifconfig", ["-l"])?.split(whereSeparator: \.isWhitespace).contains(Substring(name)) == true
                ? name : nil
        }
        let runtimeOK = config["mode"] as? String == "rule" && config["ipv6"] as? Bool == false
            && tun?["enable"] as? Bool == true && tun?["auto-route"] as? Bool == true && tunDevice != nil
            && Set(tun?["dns-hijack"] as? [String] ?? []).isSuperset(of: ["any:53", "tcp://any:53"])
        let auto = disk?["auto"] as? Bool
        let runtime = CheckRow("runtime", "规则模式、TUN 与开机自启",
            runtimeOK && auto == true ? .pass : .fail,
            runtimeOK
                ? "规则模式、\(tunDevice ?? "TUN")、DNS 劫持已开启，核心 IPv6 已关闭。Clash 开机自启\(auto == true ? "已开启" : "未确认开启")。"
                : "内核模式、TUN 网卡、DNS 劫持或核心 IPv6 设置与预期不符。")

        let selection = ExitSelection(proxies: proxies)
        let chainOK = selection != nil
        let chain = CheckRow("chain", "海外出口与跳板", chainOK ? .pass : .fail,
            chainOK ? "「海外出口」手动选组仅含住宅 SOCKS5，UDP 已关，经手动「跳板」出站。没有 DIRECT 或自动备选节点。"
                    : "出站组成员、选择模式、SOCKS5 UDP 或跳板绑定与预期不一致。")

        let routing = routingRow(rules, providers: disk?["providers"] as? [String: [String: Any]],
                                 cidr: disk?["rules"] as? [String], residentialCIDR: disk?["residential_cidr"] as? String)
        let udp = udpRow(rules)
        return ClashSnapshot(port: port, controller: controller, selection: selection, tunDevice: tunDevice,
                             rows: [runtime, chain, routing, dnsRow, udp])
    }

    private static func unavailable(port: Int?, dns: CheckRow) -> ClashSnapshot {
        let labels = [("runtime", "规则模式、TUN 与开机自启"), ("chain", "海外出口与跳板"),
                      ("rules", "国内直连与海外兜底"), ("udpRules", "Claude UDP 规则")]
        let rows = labels.map { CheckRow($0.0, $0.1, .unknown, "读不到 Clash Verge 的本地 mihomo 控制器。") }
        return ClashSnapshot(port: port, controller: nil, selection: nil, tunDevice: nil, rows: rows + [dns])
    }

    private static func routingRow(_ rules: [[String: Any]], providers: [String: [String: Any]]?, cidr: [String]?, residentialCIDR: String?) -> CheckRow {
        func index(_ type: String, _ payload: String, _ proxy: String) -> Int? {
            rules.firstIndex { $0["type"] as? String == type && $0["payload"] as? String == payload && $0["proxy"] as? String == proxy }
        }
        let geo = index("GeoSite", "geolocation-!cn", overseas)
        let domains = index("RuleSet", "guard-cn-direct", "DIRECT")
        let ips = index("RuleSet", "guard-cn-cidr", "DIRECT")
        let order = if let geo, let domains, let ips {
            geo < domains && domains < ips
              && claude.allSatisfy { domain in
                  index("DomainSuffix", domain, overseas).map { $0 < geo } ?? false
              }
        } else { false }
        let ending = index("Match", "", overseas) == rules.indices.last && !rules.isEmpty
        let jumpRule = residentialCIDR.flatMap { index("IPCIDR", $0, jump) }
        let jumpOrder = if let jumpRule, let geo { jumpRule < geo } else { false }
        let directRules = [
            ("IPCIDR", "100.64.0.0/10"), ("DomainKeyword", "mirrorakam"),
            ("DomainSuffix", "bilibili.com"), ("DomainSuffix", "weixin.qq.com")
        ].allSatisfy { index($0.0, $0.1, "DIRECT") != nil }
        let safeCIDR = cidr?.contains("RULE-SET,guard-cn-cidr,DIRECT,no-resolve") == true
        let daily = [("guard-cn-direct", "direct.txt"), ("guard-cn-cidr", "cncidr.txt")].allSatisfy { name, file in
            let source = providers?[name]
            let url = source?["url"] as? String ?? ""
            return url == "https://raw.githubusercontent.com/Loyalsoldier/clash-rules/release/" + file
                && source?["interval"] as? Int == 86_400
        }
        let localCIDRs: Set<String> = [
            "0.0.0.0/8", "10.0.0.0/8", "100.64.0.0/10", "127.0.0.0/8", "169.254.0.0/16",
            "172.16.0.0/12", "192.168.0.0/16", "224.0.0.0/24", "239.0.0.0/8", "240.0.0.0/4",
            "::1/128", "fc00::/7", "fe80::/10", "ff02::/16",
        ]
        let localDomains: Set<String> = [
            "bilibili.com", "bilivideo.com", "bilivideo.cn", "biliapi.com", "biliapi.net", "biliimg.com", "hdslb.com", "b23.tv",
            "weixin.qq.com", "wechat.com", "wechatpay.cn", "weixinbridge.com", "qpic.cn", "qlogo.cn", "servicewechat.com", "weixin.com",
        ]
        let allRoutes = rules.allSatisfy { rule in
            guard let type = rule["type"] as? String, let proxy = rule["proxy"] as? String,
                  let payload = rule["payload"] as? String else { return false }
            switch proxy {
            case overseas:
                return true
            case jump:
                return type == "IPCIDR" && payload == residentialCIDR
            case "DIRECT":
                switch type {
                case "IPCIDR": return localCIDRs.contains(payload)
                case "DomainSuffix": return localDomains.contains(payload)
                case "DomainKeyword": return payload == "mirrorakam"
                case "RuleSet": return ["guard-cn-direct", "guard-cn-cidr"].contains(payload)
                default: return false
                }
            case "REJECT":
                return type == "Network" && payload == "udp"
                    || type == "AND" && payload.lowercased().hasSuffix(" && (network,udp))")
            default:
                return false
            }
        }
        let ok = order && ending && jumpOrder && directRules && safeCIDR && daily && allRoutes
        let missing = [(order, "规则顺序"), (ending, "兜底"), (directRules, "直连例外"),
                       (jumpOrder, "住宅代理地址到跳板的规则"), (safeCIDR, "IP 不触发解析"),
                       (daily, "国内名单来源与更新周期"), (allRoutes, "存在额外出站或直连规则")].compactMap { $0.0 ? nil : $0.1 }
        return CheckRow("rules", "国内直连与海外兜底", ok ? .pass : .fail,
            ok ? "Claude、海外分类及最终兜底都使用同一「海外出口」。已核对所有运行规则，直连只允许已配置的国内名单、保留网段、B 站和微信。"
               : "与基准不符：\(missing.joined(separator: "、"))。")
    }

    private static func configuredDNS(_ dns: [String: Any]?) -> CheckRow {
        guard let dns else { return CheckRow("policy", "Fake-IP 与分流 DNS", .unknown, "读不到生成配置中的 DNS 设置。") }
        let policies = dns["nameserver-policy"] as? [String: Any] ?? [:]
        func list(_ value: Any?) -> [String] { (value as? [String]) ?? (value as? String).map { [$0] } ?? [] }
        func overseasDoH(_ value: Any?) -> Bool {
            let servers = list(value)
            return !servers.isEmpty && servers.allSatisfy { $0.hasPrefix("https://") && $0.hasSuffix("#" + overseas) }
        }
        func domestic(_ value: Any?) -> Bool { Set(list(value)) == domesticDNS }
        let ok = dns["enable"] as? Bool == true && dns["enhanced-mode"] as? String == "fake-ip" && dns["ipv6"] as? Bool == false
            && domestic(dns["direct-nameserver"]) && domestic(policies["rule-set:guard-cn-direct"])
            && domestic(dns["proxy-server-nameserver"])
            && overseasDoH(dns["nameserver"]) && overseasDoH(policies["geosite:geolocation-!cn"])
            && claude.allSatisfy { overseasDoH(policies["+." + $0]) }
        return CheckRow("policy", "Fake-IP 与分流 DNS", ok ? .pass : .fail,
            ok ? "Fake-IP 已开启，DNS IPv6 已关闭。海外分类与兜底的 DoH 绑定「海外出口」，国内域名和节点使用国内解析器。"
               : "生成配置里的 Fake-IP、DNS IPv6 或国内与海外解析器分流与预期不符。")
    }

    private static func udpRow(_ rules: [[String: Any]]) -> CheckRow {
        let count = claude.filter { domain in
            guard let first = rules.firstIndex(where: { $0["type"] as? String == "DomainSuffix" &&
                $0["payload"] as? String == domain && $0["proxy"] as? String == overseas }) else { return false }
            return rules[..<first].contains { rule in
                let payload = (rule["payload"] as? String ?? "").lowercased()
                return rule["type"] as? String == "AND" && rule["proxy"] as? String == "REJECT"
                    && payload.contains("(network,udp)") && payload.contains("(domainsuffix,\(domain))")
            }
        }.count
        return CheckRow("udpRules", "Claude UDP 规则", count == claude.count ? .pass : .warning,
                        "\(count)/\(claude.count) 个已配置的 Claude 域名后缀先拒绝 UDP，再匹配海外出口。")
    }
}
