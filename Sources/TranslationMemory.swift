import Foundation

/// 磁盘翻译记忆：把成功的译文按“引擎|目标语言|源语言|原文”持久化。
/// 参考 Translation-Overlay 的 SQLite 缓存思路，但保持单文件、原子写入和 0600 权限。
/// 与 AppLanguage.targets 的 code 保持一致；放在不依赖 AppKit 的文件里供术语库/记忆共用。
enum KnownTargetCodes {
    static let all: [String] = [
        "en", "zh-Hans", "zh-Hant", "ja", "ko", "fr", "de",
        "es", "ru", "pt", "it", "ar", "th", "vi"
    ]
}

struct TranslationMemoryFile: Codable {
    var version: Int
    var entries: [String: String]
    /// 2 版新增：持久化真实 FIFO 顺序，避免重载后依赖字典遍历顺序。
    var order: [String]? = nil
}

struct TranslationMemoryRecord: Equatable {
    let engine: String
    let target: String
    let source: String
    let original: String
    let translation: String
}

struct TranslationMemoryImportResult: Equatable {
    /// 文件中通过基本校验的条目数。
    let imported: Int
    let added: Int
    let updated: Int
    /// 因达到 3000 条上限或无效而被丢弃的条目数。
    let skipped: Int
    var effective: Int { added + updated }
}

final class TranslationMemoryStore {
    static let maxEntries = 3000
    private static let trimTarget = 2200

    private(set) var entries: [String: String] = [:]
    private var order: [String] = []
    private let fileURL: URL?
    private let ioQueue = DispatchQueue(label: "com.merryhong.screentranslator.translation-memory",
                                        qos: .utility)
    /// 异步落盘的合并令牌：0.8 秒内的多次写入只编码/写盘一次，避免 0.1 秒刷新时每秒 10 次全量 JSON。
    private var pendingFlushGeneration: UInt64 = 0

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
                // 已有目录也要重新收紧权限，createDirectory 的 attributes 不保证覆盖旧目录。
                try? FileManager.default.setAttributes([.posixPermissions: 0o700],
                                                      ofItemAtPath: directory.path)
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

    /// 删除满足条件的记忆条目（例如配置签名已过期的本地 AI 译文），返回删除数量。
    @discardableResult
    func removeEntries(where shouldRemove: (String) -> Bool) -> Int {
        let keysToRemove = order.filter(shouldRemove)
        guard !keysToRemove.isEmpty else { return 0 }
        let removedSet = Set(keysToRemove)
        for key in keysToRemove {
            entries.removeValue(forKey: key)
        }
        order.removeAll { removedSet.contains($0) }
        return keysToRemove.count
    }

    func clear() {
        entries.removeAll(keepingCapacity: true)
        order.removeAll(keepingCapacity: true)
    }

    var count: Int { entries.count }
    var pathDescription: String { fileURL?.path ?? "（不可用）" }

    /// 导出当前记忆为可直接再导入的 JSON。
    func exportData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(TranslationMemoryFile(version: 2, entries: entries, order: order))
    }

    /// 导入记忆：merge=true 合并（同 key 覆盖），否则替换；返回新增/更新/丢弃计数。
    @discardableResult
    func importData(_ data: Data, merge: Bool) throws -> TranslationMemoryImportResult {
        let file = try JSONDecoder().decode(TranslationMemoryFile.self, from: data)
        guard file.version == 1 || file.version == 2 else {
            throw NSError(domain: "ScreenLingo.TranslationMemory", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "不支持的翻译记忆文件版本：\(file.version)"])
        }
        let importedEntries = file.entries.filter { !$0.key.isEmpty && !$0.value.isEmpty }
        guard !importedEntries.isEmpty else {
            return TranslationMemoryImportResult(imported: 0, added: 0, updated: 0, skipped: 0)
        }
        let importedOrder: [String] = {
            let ordered = file.order ?? Array(importedEntries.keys)
            var seen = Set<String>()
            var result = ordered.filter { key in
                guard importedEntries[key] != nil, !seen.contains(key) else { return false }
                seen.insert(key)
                return true
            }
            for key in importedEntries.keys.sorted() where !seen.contains(key) {
                result.append(key)
            }
            return result
        }()
        if !merge {
            // 替换导入也遵守 3000 条上限：丢弃最旧条目（order 头部）。
            let overflow = max(0, importedOrder.count - Self.maxEntries)
            let keptOrder = Array(importedOrder.dropFirst(overflow))
            let keptKeys = Set(keptOrder)
            entries = importedEntries.filter { keptKeys.contains($0.key) }
            order = keptOrder
            let skipped = importedEntries.count - keptOrder.count
            return TranslationMemoryImportResult(imported: importedEntries.count,
                                                 added: keptOrder.count, updated: 0, skipped: skipped)
        }
        var added = 0
        var updated = 0
        var skipped = 0
        var existing = Set(order)
        for key in importedOrder {
            guard let value = importedEntries[key] else { continue }
            if existing.contains(key) {
                entries[key] = value
                // 覆盖已有条目时刷新到最近位置，避免导入的新译文仍按旧顺序被先淘汰。
                if let index = order.firstIndex(of: key) {
                    order.remove(at: index)
                }
                order.append(key)
                updated += 1
            } else if order.count < Self.maxEntries {
                entries[key] = value
                order.append(key)
                existing.insert(key)
                added += 1
            } else {
                skipped += 1
            }
        }
        return TranslationMemoryImportResult(imported: importedEntries.count,
                                             added: added, updated: updated, skipped: skipped)
    }

    /// 按最近使用倒序返回可展示的记录；无法解析的 key 会被跳过。
    func recentRecords(limit: Int = 300) -> [TranslationMemoryRecord] {
        var records: [TranslationMemoryRecord] = []
        for key in order.reversed() {
            guard let value = entries[key], !value.isEmpty else { continue }
            if let record = Self.parse(key: key, translation: value) {
                records.append(record)
            }
            if records.count >= limit { break }
        }
        return records
    }

    static func parse(key: String, translation: String) -> TranslationMemoryRecord? {
        let parts = key.components(separatedBy: "|")
        guard parts.count >= 4 else { return nil }
        let codes = Set(KnownTargetCodes.all)
        // 目标语言和源语言代码都来自 AppLanguage；first 匹配避免原文中的 "|" 干扰。
        for index in 1..<(parts.count - 1) {
            guard codes.contains(parts[index]) else { continue }
            let source = parts[index + 1]
            guard !source.isEmpty, source.count <= 12,
                  source.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "-".unicodeScalars.contains($0) })
            else { continue }
            let engine = parts[..<index].joined(separator: "|")
            let original = parts[(index + 2)...].joined(separator: "|")
            return TranslationMemoryRecord(engine: engine, target: parts[index], source: source,
                                           original: original, translation: translation)
        }
        return nil
    }

    /// 同步落盘，供自检和退出前使用。
    @discardableResult
    func flush() -> Bool {
        pendingFlushGeneration &+= 1
        guard let data = encoded(), let fileURL else { return false }
        // 通过同一串行队列写入：先完成此前排队的旧快照，再写当前最新快照，
        // 避免退出时同步 flush 后，较早的异步写入反而覆盖新数据。
        return ioQueue.sync { Self.write(data, to: fileURL) }
    }

    /// 正常运行时异步落盘：0.8 秒 debounce，编码仍在调用线程（约定为主线程）读取最新状态。
    func flushAsync() {
        guard fileURL != nil else { return }
        pendingFlushGeneration &+= 1
        let generation = pendingFlushGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self, self.pendingFlushGeneration == generation else { return }
            guard let data = self.encoded(), let fileURL = self.fileURL else { return }
            self.ioQueue.async {
                _ = Self.write(data, to: fileURL)
            }
        }
    }

    private static func write(_ data: Data, to url: URL) -> Bool {
        do {
            try data.write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
            return true
        } catch {
            STLog.log("translation memory save failed: \(error.localizedDescription)")
            return false
        }
    }

    private func encoded() -> Data? {
        do {
            return try JSONEncoder().encode(TranslationMemoryFile(version: 2, entries: entries, order: order))
        } catch {
            STLog.log("translation memory encode failed: \(error.localizedDescription)")
            return nil
        }
    }

    private func load() {
        guard let fileURL,
              let data = try? Data(contentsOf: fileURL),
              let file = try? JSONDecoder().decode(TranslationMemoryFile.self, from: data),
              file.version == 1 || file.version == 2 else { return }
        entries = file.entries
        // 已有文件也重新收紧为 0600；不能只依赖首次写入时的权限设置。
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        // 旧版没有 order：只能一次性取字典 key 作为初始顺序；从 2 版开始顺序持久化。
        let loadedOrder = file.order ?? Array(file.entries.keys)
        var seen = Set<String>()
        order = loadedOrder.filter { key in
            guard entries[key] != nil, !seen.contains(key) else { return false }
            seen.insert(key)
            return true
        }
        // 兼容旧文件里“有 entry 但 order 缺失”的情况。
        for key in entries.keys where !seen.contains(key) {
            order.append(key)
        }
        trimIfNeeded()
        STLog.log("translation memory loaded: \(entries.count) entries, order=\(order.count)")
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
