import Foundation

struct HTTPSProbe: Sendable {
    let status: Int?
    let localPort: Int?
    let peer: String?
    let body: String

    static func run(_ url: String, head: Bool = false, proxyPort: Int? = nil) -> HTTPSProbe {
        let separator = "\n---claude-preflight-curl---\n"
        var args = [
            "-q", "-4", "-sS", "--connect-timeout", "3", "--max-time", "6", "--max-filesize", "65536",
            "--noproxy", proxyPort == nil ? "*" : "", "--write-out",
            separator + "%{http_code}\n%{local_port}\n%{remote_ip}",
        ]
        if head { args += ["--head", "--output", "/dev/null"] }
        if let proxyPort { args += ["--proxy", "http://127.0.0.1:\(proxyPort)"] }
        let data = LocalCommand.run("/usr/bin/curl", args + [url], includeFailedOutput: true)
        if let data, let text = String(data: data, encoding: .utf8),
           let delimiter = text.range(of: separator, options: .backwards) {
            let fields = text[delimiter.upperBound...].split(separator: "\n", omittingEmptySubsequences: false)
            if fields.count == 3 {
                return HTTPSProbe(status: Int(fields[0]).flatMap { (100...599).contains($0) ? $0 : nil },
                                  localPort: Int(fields[1]).flatMap { $0 > 0 ? $0 : nil },
                                  peer: fields[2].isEmpty ? nil : String(fields[2]),
                                  body: String(text[..<delimiter.lowerBound]))
            }
        }
        return HTTPSProbe(status: nil, localPort: nil, peer: nil, body: "")
    }
}
