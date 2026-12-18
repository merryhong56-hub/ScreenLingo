import Foundation

/// 用户自定义术语：命中时优先于内置界面词表和模型输出。
struct CustomGlossaryEntry: Codable, Equatable {
    var source: String
    var translation: String
    /// 目标语言代码（如 zh-Hans）；空字符串或 "*" 表示所有目标语言。
    var targetLanguage: String
    var enabled: Bool

    init(source: String, translation: String, targetLanguage: String, enabled: Bool = true) {
        self.source = source
        self.translation = translation
        self.targetLanguage = targetLanguage
        self.enabled = enabled
    }

    private enum CodingKeys: String, CodingKey {
        case source, translation, targetLanguage, enabled
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decode(String.self, forKey: .source)
        translation = try container.decode(String.self, forKey: .translation)
        let rawTarget = try container.decodeIfPresent(String.self, forKey: .targetLanguage) ?? ""
        targetLanguage = GlossaryText.normalizedTarget(rawTarget)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
    }
}

struct GlossaryHint: Equatable, Codable {
    let source: String
    let translation: String
}

struct GlossaryFile: Codable {
    var version: Int
    var entries: [CustomGlossaryEntry]
}

struct GlossaryImportResult: Equatable {
    let imported: Int
    let added: Int
    let updated: Int
    let skipped: Int
    var effective: Int { added + updated }
}

enum GlossaryText {
    /// 术语匹配用规范化：去首尾空白、合并连续空白、去尾部省略号/冒号、折叠大小写与全半角。
    static func normalizedKey(_ text: String) -> String {
        let collapsed = text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        var trimmed = collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
        while let last = trimmed.last, "….:：".contains(last) {
            trimmed.removeLast()
        }
        return trimmed.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
    }

    /// 统一通配目标语言：空字符串和 "*" 都归一化为 ""。
    static func normalizedTarget(_ target: String) -> String {
        let trimmed = target.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed == "*" ? "" : trimmed
    }
}

/// 用户术语库文件：`~/Library/Application Support/ScreenLingo/glossary.json`，0600 原子写入。
final class CustomGlossaryStore {
    static let maxEntries = 2000
    private(set) var entries: [CustomGlossaryEntry] = []
    /// 最近一次 save() 是否失败，供窗口提示“仅保存在内存、重启会丢失”。
    private(set) var lastSaveFailed = false
    private let fileURL: URL?
    private var lookupCache: [String: String] = [:]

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
                try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
            } catch {
                STLog.log("glossary dir failed: \(error.localizedDescription)")
            }
            fileURL = directory.appendingPathComponent("glossary.json")
        } else {
            fileURL = nil
        }
        load()
    }

    var pathDescription: String { fileURL?.path ?? "（不可用）" }
    var count: Int { entries.count }
    var enabledCount: Int { entries.filter(\.enabled).count }

    func reload() {
        entries.removeAll()
        lookupCache.removeAll()
        load()
    }

    @discardableResult
    func addOrUpdate(source: String, translation: String, targetLanguage: String) -> Bool {
        let cleanSource = source.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTranslation = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTarget = GlossaryText.normalizedTarget(targetLanguage)
        guard !GlossaryText.normalizedKey(cleanSource).isEmpty, !cleanTranslation.isEmpty else { return false }
        let key = GlossaryText.normalizedKey(cleanSource)
        if let index = entries.firstIndex(where: {
            GlossaryText.normalizedKey($0.source) == key && $0.targetLanguage == cleanTarget
        }) {
            entries[index].source = cleanSource
            entries[index].translation = cleanTranslation
            // 更新译文时保留原有启用/停用状态：停用是显式选择，不应被编辑悄悄撤销。
        } else {
            guard entries.count < Self.maxEntries else { return false }
            entries.append(CustomGlossaryEntry(source: cleanSource,
                                               translation: cleanTranslation,
                                               targetLanguage: cleanTarget))
        }
        rebuildCache()
        save()
        return true
    }

    func remove(at index: Int) {
        guard entries.indices.contains(index) else { return }
        entries.remove(at: index)
        rebuildCache()
        save()
    }

    func setEnabled(at index: Int, enabled: Bool) {
        guard entries.indices.contains(index) else { return }
        entries[index].enabled = enabled
        rebuildCache()
        save()
    }

    func removeAll() {
        entries.removeAll()
        lookupCache.removeAll()
        save()
    }

    /// 命中当前目标语言的启用术语（先精确规范化匹配）。
    func translation(for text: String, targetCode: String) -> String? {
        let key = GlossaryText.normalizedKey(text)
        guard !key.isEmpty else { return nil }
        return lookupCache["\(targetCode)|\(key)"]
    }

    /// 为本地 AI prompt 提取与当前批次文字相关的术语（最多 12 条）。
    func hints(for texts: [String], targetCode: String) -> [GlossaryHint] {
        var result: [GlossaryHint] = []
        let options: String.CompareOptions = [.caseInsensitive, .widthInsensitive]
        let joinedFolded = texts.map { $0.folding(options: options, locale: nil) }.joined(separator: "\n")
        let joinedKeys = Set(texts.map { GlossaryText.normalizedKey($0) })
        for entry in entries where entry.enabled {
            guard entry.targetLanguage.isEmpty || entry.targetLanguage == "*" ||
                    entry.targetLanguage == targetCode else { continue }
            let key = GlossaryText.normalizedKey(entry.source)
            guard !key.isEmpty else { continue }
            let matched = joinedKeys.contains(key) ||
                Self.containsWholeTerm(entry.source.folding(options: options, locale: nil), in: joinedFolded)
            if matched {
                result.append(GlossaryHint(source: entry.source, translation: entry.translation))
                if result.count >= 12 { break }
            }
        }
        return result
    }

    /// 提示词里的子串匹配加词边界，避免 "AI"/"OK" 在 "maintain"/"token" 中误命中；
    /// 短于 4 个字符的术语只允许整行精确匹配。
    private static func containsWholeTerm(_ term: String, in text: String) -> Bool {
        let folded = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard folded.count >= 4, folded.count <= text.count else { return false }
        let escaped = NSRegularExpression.escapedPattern(for: folded)
        func isASCIIWord(_ scalar: Unicode.Scalar) -> Bool {
            (scalar.value >= 48 && scalar.value <= 57) ||
            (scalar.value >= 65 && scalar.value <= 90) ||
            (scalar.value >= 97 && scalar.value <= 122) ||
            scalar.value == 95
        }
        let leading = folded.unicodeScalars.first.map(isASCIIWord) ?? false
        let trailing = folded.unicodeScalars.last.map(isASCIIWord) ?? false
        let pattern = (leading ? "(?<![A-Za-z0-9_])" : "") + escaped + (trailing ? "(?![A-Za-z0-9_])" : "")
        return text.range(of: pattern, options: .regularExpression) != nil
    }

    func exportData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(GlossaryFile(version: 1, entries: entries))
    }

    /// 导入 JSON（数组或 {"entries":[...]}）；merge=true 时合并更新，否则替换。
    /// 通配语言 "*" 统一为 ""，同 key+语言去重，并返回实际新增/更新/丢弃计数。
    @discardableResult
    func importData(_ data: Data, merge: Bool) throws -> GlossaryImportResult {
        let decoder = JSONDecoder()
        var rawImported: [CustomGlossaryEntry]
        if let file = try? decoder.decode(GlossaryFile.self, from: data) {
            guard file.version == 1 else {
                throw NSError(domain: "ScreenLingo.Glossary", code: 1,
                              userInfo: [NSLocalizedDescriptionKey: "不支持的术语库文件版本：\(file.version)"])
            }
            rawImported = file.entries
        } else {
            rawImported = try decoder.decode([CustomGlossaryEntry].self, from: data)
        }
        let imported: [CustomGlossaryEntry] = rawImported.compactMap { raw in
            let source = raw.source.trimmingCharacters(in: .whitespacesAndNewlines)
            let translation = raw.translation.trimmingCharacters(in: .whitespacesAndNewlines)
            let target = GlossaryText.normalizedTarget(raw.targetLanguage)
            guard !GlossaryText.normalizedKey(source).isEmpty, !translation.isEmpty else { return nil }
            return CustomGlossaryEntry(source: source, translation: translation,
                                       targetLanguage: target, enabled: raw.enabled)
        }
        guard !imported.isEmpty else {
            return GlossaryImportResult(imported: 0, added: 0, updated: 0, skipped: 0)
        }
        if !merge {
            entries.removeAll(keepingCapacity: true)
        }
        var indexByKey: [String: Int] = [:]
        for (index, entry) in entries.enumerated() {
            indexByKey["\(GlossaryText.normalizedKey(entry.source))|\(entry.targetLanguage)"] = index
        }
        var added = 0
        var updated = 0
        var skipped = 0
        for entry in imported {
            let composite = "\(GlossaryText.normalizedKey(entry.source))|\(entry.targetLanguage)"
            if let index = indexByKey[composite] {
                entries[index] = entry
                updated += 1
            } else if entries.count < Self.maxEntries {
                indexByKey[composite] = entries.count
                entries.append(entry)
                added += 1
            } else {
                skipped += 1
            }
        }
        rebuildCache()
        save()
        return GlossaryImportResult(imported: imported.count, added: added, updated: updated, skipped: skipped)
    }

    private func rebuildCache() {
        lookupCache.removeAll(keepingCapacity: true)
        let enabled = entries.filter(\.enabled)
        // 先写入通配术语，再用指定目标语言的术语覆盖：具体语言优先于通配。
        for entry in enabled where entry.targetLanguage.isEmpty || entry.targetLanguage == "*" {
            let key = GlossaryText.normalizedKey(entry.source)
            guard !key.isEmpty else { continue }
            for code in Self.knownTargetCodes {
                let cacheKey = "\(code)|\(key)"
                if lookupCache[cacheKey] == nil { lookupCache[cacheKey] = entry.translation }
            }
        }
        for entry in enabled where !(entry.targetLanguage.isEmpty || entry.targetLanguage == "*") {
            let key = GlossaryText.normalizedKey(entry.source)
            guard !key.isEmpty else { continue }
            lookupCache["\(entry.targetLanguage)|\(key)"] = entry.translation
        }
    }

    /// 与 AppLanguage.targets 的 code 保持一致；数据来源见 KnownTargetCodes。
    static let knownTargetCodes: [String] = KnownTargetCodes.all

    @discardableResult
    func save() -> Bool {
        guard let data = try? exportData(), let fileURL else {
            lastSaveFailed = true
            STLog.log("glossary save failed: unable to encode or no file URL")
            return false
        }
        do {
            try data.write(to: fileURL, options: .atomic)
            try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            lastSaveFailed = false
            return true
        } catch {
            lastSaveFailed = true
            STLog.log("glossary save failed: \(error.localizedDescription)")
            return false
        }
    }

    private func load() {
        guard let fileURL, FileManager.default.fileExists(atPath: fileURL.path) else { return }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch {
            STLog.log("glossary read failed: \(error.localizedDescription)")
            return
        }
        guard let file = try? JSONDecoder().decode(GlossaryFile.self, from: data),
              file.version == 1 else {
            // 文件损坏或版本不支持时先改名备份，避免下一次保存静默覆盖原文件。
            let formatter = DateFormatter()
            formatter.dateFormat = "yyyyMMdd-HHmmss"
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("glossary.corrupt-\(formatter.string(from: Date())).json")
            do {
                try FileManager.default.moveItem(at: fileURL, to: backup)
                STLog.log("glossary file unreadable, backed up to \(backup.lastPathComponent)")
            } catch {
                STLog.log("glossary corrupt backup failed: \(error.localizedDescription)")
            }
            return
        }
        entries = Array(file.entries.prefix(Self.maxEntries)).map {
            CustomGlossaryEntry(source: $0.source.trimmingCharacters(in: .whitespacesAndNewlines),
                                translation: $0.translation.trimmingCharacters(in: .whitespacesAndNewlines),
                                targetLanguage: GlossaryText.normalizedTarget($0.targetLanguage),
                                enabled: $0.enabled)
        }
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
        rebuildCache()
        STLog.log("glossary loaded: \(entries.count) entries")
    }
}