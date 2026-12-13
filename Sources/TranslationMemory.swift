import Foundation

/// 磁盘翻译记忆：把成功的译文按“引擎|目标语言|源语言|原文”持久化。
/// 参考 Translation-Overlay 的 SQLite 缓存思路，但保持单文件、原子写入和 0600 权限。
struct TranslationMemoryFile: Codable {
    var version: Int
    var entries: [String: String]
}

final class TranslationMemoryStore {
    static let maxEntries = 3000
    private static let trimTarget = 2200

    private(set) var entries: [String: String] = [:]
    private var order: [String] = []
    private let fileURL: URL?
    private let ioQueue = DispatchQueue(label: "com.merryhong.screentranslator.translation-memory",
                                        qos: .utility)

    init(baseDirectory: URL? = nil) {
        let directory: URL?
        if let baseDirectory {
            directory = baseDirectory
        } else {
            directory = FileManager.default.urls(for: .applicationSupportDirectory,
                                                 in: .userDomainMask).first?
                .appendingPathComponent("ScreenLingo", isDirectory: true)
        }
        if let directory {
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
            } catch {
                STLog.log("translation memory dir failed: \(error.localizedDescription)")
            }
            fileURL = directory.appendingPathComponent("translation-memory.json")
        } else {
            fileURL = nil
        }
        load()
    }

    func set(_ value: String, forKey key: String) {
        if entries[key] == nil {
            order.append(key)
        }
        entries[key] = value
        trimIfNeeded()
    }

    func clear() {
        entries.removeAll(keepingCapacity: true)
        order.removeAll(keepingCapacity: true)
    }

    /// 同步落盘，供自检和退出前使用。
    @discardableResult
    func flush() -> Bool {
        guard let data = encoded() else { return false }
        guard let fileURL else { return false }
        do {
            try data.write(to: fileURL, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                 ofItemAtPath: fileURL.path)
            return true
        } catch {
            STLog.log("translation memory save failed: \(error.localizedDescription)")
            return false
        }
    }

    /// 正常运行时异步落盘，避免阻塞主线程。
    func flushAsync() {
        guard let data = encoded(), let fileURL else { return }
        ioQueue.async {
            do {
                try data.write(to: fileURL, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600],
                                                     ofItemAtPath: fileURL.path)
            } catch {
                STLog.log("translation memory save failed: \(error.localizedDescription)")
            }
        }
    }

    private func encoded() -> Data? {
        do {
            return try JSONEncoder().encode(TranslationMemoryFile(version: 1, entries: entries))
        } catch {
            STLog.log("translation memory encode failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func load() {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let file = try? JSONDecoder().decode(TranslationMemoryFile.self, from: data),
              file.version == 1 else { return }
        entries = file.entries
        order = Array(file.entries.keys)
        trimIfNeeded()
        STLog.log("translation memory loaded: \(entries.count) entries")
    }

    private func trimIfNeeded() {
        guard order.count > Self.maxEntries else { return }
        let overflow = order.count - Self.trimTarget
        for key in order.prefix(overflow) {
            entries.removeValue(forKey: key)
        }
        order.removeFirst(overflow)
    }
}
