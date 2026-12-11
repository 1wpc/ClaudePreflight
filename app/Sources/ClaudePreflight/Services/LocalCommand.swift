import Foundation

struct LocalCommand {
    static func run(_ path: String, _ args: [String], input: Data? = nil, includeFailedOutput: Bool = false) -> Data? {
        let process = Process()
        let out = Pipe()
        let stdin = input.map { _ in Pipe() }
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = args
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        process.standardInput = stdin ?? FileHandle.nullDevice as Any
        do {
            try process.run()
            if let input, let stdin {
                try? stdin.fileHandleForWriting.write(contentsOf: input)
                try? stdin.fileHandleForWriting.close()
            }
            // Drain the pipe before waiting so a large rule list cannot deadlock the child.
            let data = out.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return process.terminationStatus == 0 || includeFailedOutput ? data : nil
        } catch {
            return nil
        }
    }

    static func curl(_ args: [String], config: Data? = nil) -> Data? {
        run("/usr/bin/curl", ["-q", "-fsS", "--connect-timeout", "3",
                              "--max-time", "6", "--max-filesize", "4194304", "--noproxy", "*"] + args,
            input: config)
    }

    static func text(_ path: String, _ args: [String]) -> String? {
        run(path, args).flatMap { String(data: $0, encoding: .utf8) }
    }

    static func json(_ data: Data?) -> [String: Any]? {
        guard let data else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    static func background<T: Sendable>(_ work: @escaping @Sendable () -> T) async -> T {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .utility).async { continuation.resume(returning: work()) }
        }
    }
}
