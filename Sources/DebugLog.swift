import Foundation
import CoreGraphics
import ImageIO

/// 仅在设置 ST_LOG=1 时写日志，正常使用不产生任何文件。
private func diagnosticFlagEnabled(_ name: String) -> Bool {
    guard let raw = ProcessInfo.processInfo.environment[name]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else {
        return false
    }
    return ["1", "true", "yes", "on"].contains(raw)
}

enum DiagnosticPaths {
    static var directory: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Logs/ScreenLingo", isDirectory: true)
    }

    /// 诊断目录使用 0700；其中文件由写入方设置为 0600。
    @discardableResult
    static func ensureDirectory() -> URL? {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true,
                                   attributes: [.posixPermissions: 0o700])
            try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            return directory
        } catch {
            return nil
        }
    }
}

enum STLog {
    static let enabled = diagnosticFlagEnabled("ST_LOG")
    private static let queue = DispatchQueue(label: "com.merryhong.screentranslator.log")
    private static let maxBytes = 5 * 1024 * 1024
    /// 日志目录检查只做一次，避免 0.1 秒扫描时每行日志都做 createDirectory + setAttributes。
    private static let logDirectory: URL? = DiagnosticPaths.ensureDirectory()

    static func log(_ message: String) {
        guard enabled, let dir = logDirectory else { return }
        let stamp = DateFormatter.localizedString(from: Date(), dateStyle: .none, timeStyle: .medium)
        queue.async {
            let url = dir.appendingPathComponent("ScreenLingo.log")
            let previous = dir.appendingPathComponent("ScreenLingo.prev.log")
            let fm = FileManager.default

            // 0.1 秒档开启日志时增长很快，超过 5 MB 就轮转一次，避免无限膨胀。
            if let attrs = try? fm.attributesOfItem(atPath: url.path),
               let size = attrs[.size] as? NSNumber,
               size.intValue > maxBytes {
                try? fm.removeItem(at: previous)
                try? fm.moveItem(at: url, to: previous)
            }

            let line = "[\(stamp)] \(message)\n"
            guard let data = line.data(using: .utf8) else { return }
            if fm.fileExists(atPath: url.path), let handle = FileHandle(forWritingAtPath: url.path) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: url)
            }
            try? fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        }
    }
}

enum STDump {
    /// 启用后会把完整屏幕截图写入 ~/Library/Logs/ScreenLingo；仅接受明确 true 值。
    static let enabled = diagnosticFlagEnabled("ST_DUMP")

    static func dump(_ image: CGImage, displayID: CGDirectDisplayID) {
        guard enabled, let dir = DiagnosticPaths.ensureDirectory() else { return }
        let url = dir.appendingPathComponent(String(format: "capture-%u.png", displayID))
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            return
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { return }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        prune(in: dir)
        STLog.log("dumped to \(url.path)")
    }

    /// 最多保留 20 张，并删除 7 天前的诊断截图。
    private static func prune(in dir: URL) {
        let fm = FileManager.default
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        guard let files = try? fm.contentsOfDirectory(at: dir,
                                                      includingPropertiesForKeys: Array(keys),
                                                      options: [.skipsHiddenFiles]) else { return }
        let captures = files.filter {
            $0.lastPathComponent.hasPrefix("capture-") && $0.pathExtension.lowercased() == "png"
        }
        let cutoff = Date().addingTimeInterval(-7 * 24 * 60 * 60)
        var remaining: [(URL, Date)] = []
        for url in captures {
            let date = (try? url.resourceValues(forKeys: keys).contentModificationDate) ?? .distantPast
            if date < cutoff {
                try? fm.removeItem(at: url)
            } else {
                remaining.append((url, date))
            }
        }
        remaining.sort { $0.1 > $1.1 }
        for (url, _) in remaining.dropFirst(20) {
            try? fm.removeItem(at: url)
        }
    }
}
