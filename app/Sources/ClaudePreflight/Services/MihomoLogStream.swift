import Foundation
import Network

final class MihomoLogStream: @unchecked Sendable {
    struct Evidence {
        var outbound: Set<String> = []
        var routes: Set<String> {
            Set(outbound.map { name in
                if name == ClashSnapshot.overseas || name.hasPrefix(ClashSnapshot.overseas + "[") {
                    return ClashSnapshot.overseas
                }
                if name == "DIRECT" || name.hasPrefix("DIRECT[") { return "DIRECT" }
                return "其他出站"
            })
        }
        var rules: Set<String> = []
        var resolvers: Set<String> = []

        func uses(_ selection: ExitSelection) -> Bool {
            !outbound.isEmpty && outbound.allSatisfy(selection.matches)
        }

        mutating func record(rule: String, outbound: String) {
            self.outbound.insert(outbound)
            rules.insert(String(rule.prefix(while: { $0.isLetter })))
        }
    }

    private struct Flow {
        let destination: String
        let rule: String
        let outbound: String
    }

    private let connection: NWConnection
    private let queue = DispatchQueue(label: "local.claude-preflight.mihomo-logs")
    private let opened = DispatchSemaphore(value: 0)
    private let hosts: Set<String>
    private var connected = false
    private var buffer = Data()
    private var evidence: [String: Evidence] = [:]
    private var flows: [Int: [Flow]] = [:]
    private let routePattern = try! NSRegularExpression(pattern: #"^\[TCP\] \S+:(\d+) --> ([\w.-]+):443 match (.+?) using (.+)"#)
    private let dnsPattern = try! NSRegularExpression(pattern: #"^\[DNS\] resolve ([\w.-]+) \w+ from (\S+)"#)

    init(controller: MihomoController, hosts: Set<String>) {
        self.hosts = hosts
        connection = NWConnection(to: .unix(path: controller.socket), using: .tcp)
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let key = Data((0..<16).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
                let query = [
                    "GET /logs?level=debug HTTP/1.1", "Host: localhost",
                    "Authorization: Bearer \(controller.secret)", "Connection: Upgrade",
                    "Upgrade: websocket", "Sec-WebSocket-Version: 13", "Sec-WebSocket-Key: \(key)", "", "",
                ].joined(separator: "\r\n")
                self.connection.send(content: Data(query.utf8), completion: .contentProcessed { error in
                    if error == nil { self.receive() }
                    else { self.opened.signal() }
                })
            case .failed, .cancelled:
                self.opened.signal()
            default: break
            }
        }
        connection.start(queue: queue)
    }

    func waitForUpgrade() -> Bool {
        _ = opened.wait(timeout: .now() + 2)
        return queue.sync { connected }
    }

    func observedResolver(_ host: String) -> Bool {
        queue.sync { evidence[host]?.resolvers.isEmpty == false }
    }

    func evidence(for host: String, probe: HTTPSProbe) -> Evidence {
        queue.sync {
            var result = evidence[host] ?? Evidence()
            if let localPort = probe.localPort {
                let matching = flows[localPort, default: []].filter {
                    $0.destination == host || $0.destination == probe.peer
                }
                if !matching.isEmpty {
                    result.outbound.removeAll()
                    result.rules.removeAll()
                    for flow in matching { result.record(rule: flow.rule, outbound: flow.outbound) }
                } else if probe.status != nil {
                    // A completed HTTPS request can be attributed to its actual socket only.
                    result.outbound.removeAll()
                    result.rules.removeAll()
                }
            }
            return result
        }
    }

    func close() { connection.cancel() }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [weak self] data, _, done, error in
            guard let self else { return }
            if let data {
                self.buffer.append(data)
                self.consume()
            }
            if done || error != nil { self.opened.signal() }
            else { self.receive() }
        }
    }

    private func consume() {
        if !connected {
            guard let end = buffer.range(of: Data("\r\n\r\n".utf8))?.upperBound else {
                if buffer.count > 8192 { connection.cancel() }
                return
            }
            let header = String(decoding: buffer[..<end], as: UTF8.self)
            buffer = Data(buffer[end...])
            guard header.hasPrefix("HTTP/1.1 101 ") else {
                connection.cancel()
                return
            }
            connected = true
            opened.signal()
        }
        // Mihomo's log endpoint sends one JSON event per unfragmented text frame.
        while buffer.count >= 2 {
            let opcode = buffer[0] & 0x0F
            let mask = buffer[1] & 0x80
            let marker = Int(buffer[1] & 0x7F)
            let header = marker == 127 ? 10 : marker == 126 ? 4 : 2
            guard buffer.count >= header else { return }
            let length = header == 2 ? UInt64(marker) : buffer[2..<header].reduce(0) { $0 << 8 | UInt64($1) }
            guard mask == 0, length <= 1_048_576 else {
                connection.cancel()
                return
            }
            let end = header + Int(length)
            guard buffer.count >= end else { return }
            if opcode == 1 { record(Data(buffer[header..<end])) }
            if opcode == 8 { connection.cancel(); return }
            buffer = Data(buffer[end...])
        }
    }

    private func record(_ data: Data) {
        guard let log = LocalCommand.json(data)?["payload"] as? String else { return }
        let range = NSRange(log.startIndex..., in: log)
        func field(_ match: NSTextCheckingResult, _ index: Int) -> String {
            Range(match.range(at: index), in: log).map { String(log[$0]) } ?? ""
        }
        if let match = dnsPattern.firstMatch(in: log, range: range) {
            let host = field(match, 1).lowercased()
            guard hosts.contains(host) else { return }
            let upstream = field(match, 2)
            let resolver: String
            if upstream == "https://1.1.1.1:443/dns-query" || upstream == "https://1.1.1.1/dns-query" {
                resolver = "Cloudflare DoH"
            } else if ["223.5.5.5", "119.29.29.29"].contains(where: { upstream.contains($0 + ":53") || upstream == $0 }) {
                resolver = "国内 DNS"
            } else {
                resolver = "其他 DNS"
            }
            evidence[host, default: Evidence()].resolvers.insert(resolver)
        } else if let match = routePattern.firstMatch(in: log, range: range) {
            let destination = field(match, 2).lowercased()
            let outbound = field(match, 4).trimmingCharacters(in: .whitespaces)
            let rule = field(match, 3)
            let flow = Flow(destination: destination, rule: rule, outbound: outbound)
            if let port = Int(field(match, 1)) {
                if flows.count >= 2048, flows[port] == nil { flows.removeAll(keepingCapacity: true) }
                if flows[port, default: []].count < 8 { flows[port, default: []].append(flow) }
            }
            if hosts.contains(destination) { evidence[destination, default: Evidence()].record(rule: rule, outbound: outbound) }
        }
    }
}
