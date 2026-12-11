import Darwin
import Foundation

enum StunProbe {
    static func mappedIPv4() -> String? {
        var hints = addrinfo()
        hints.ai_family = AF_INET
        hints.ai_socktype = SOCK_DGRAM
        var addresses: UnsafeMutablePointer<addrinfo>?
        guard getaddrinfo("stun.cloudflare.com", "3478", &hints, &addresses) == 0,
              let addresses else { return nil }
        defer { freeaddrinfo(addresses) }

        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return nil }
        defer { close(fd) }
        guard connect(fd, addresses.pointee.ai_addr, addresses.pointee.ai_addrlen) == 0 else { return nil }

        let cookie: [UInt8] = [0x21, 0x12, 0xa4, 0x42]
        let transaction = (0..<12).map { _ in UInt8.random(in: .min ... .max) }
        let request: [UInt8] = [0, 1, 0, 0] + cookie + transaction
        let sent = request.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
        guard sent == request.count else { return nil }

        var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
        guard poll(&ready, 1, 3000) > 0 else { return nil }
        var response = [UInt8](repeating: 0, count: 4096)
        let size = response.withUnsafeMutableBytes { recv(fd, $0.baseAddress, $0.count, 0) }
        guard size >= 20, response[0] == 1, response[1] == 1,
              Array(response[4..<8]) == cookie, Array(response[8..<20]) == transaction else { return nil }

        func word(_ at: Int) -> Int { Int(response[at]) << 8 | Int(response[at + 1]) }
        let length = word(2)
        guard size == 20 + length, length.isMultiple(of: 4) else { return nil }
        var offset = 20
        while offset + 4 <= size {
            let type = word(offset)
            let count = word(offset + 2)
            let data = offset + 4
            let next = data + ((count + 3) & ~3)
            guard next <= size else { return nil }
            if (type == 0x20 || type == 1), count == 8, response[data + 1] == 1 {
                return (0..<4).map { i in
                    String(response[data + 4 + i] ^ (type == 0x20 ? cookie[i] : 0))
                }.joined(separator: ".")
            }
            offset = next
        }
        return nil
    }
}
