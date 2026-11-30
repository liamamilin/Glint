import Foundation
import os

enum PerfLog {
    private static let logger = Logger(subsystem: "com.glint.app", category: "perf")
    private static let logPath = "/tmp/glint-app-perf.log"
    private static let queue = DispatchQueue(label: "com.glint.perflog", qos: .utility)

    static func record(_ line: String) {
        logger.notice("\(line, privacy: .public)")
        let ts = ISO8601DateFormatter().string(from: Date())
        let entry = "\(ts) \(line)\n"
        queue.async {
            guard let data = entry.data(using: .utf8) else { return }
            if FileManager.default.fileExists(atPath: logPath),
               let handle = FileHandle(forWritingAtPath: logPath) {
                defer { try? handle.close() }
                _ = try? handle.seekToEnd()
                try? handle.write(contentsOf: data)
            } else {
                FileManager.default.createFile(atPath: logPath, contents: data)
            }
        }
    }
}
