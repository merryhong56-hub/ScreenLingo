import Foundation
import Translation
import NaturalLanguage

enum TranslationFailure: LocalizedError {
    case notInstalled(from: String, to: String)
    case unsupportedPair(from: String, to: String)
    case requestFailed
    case onlineUnavailable
    case onlineCoolingDown(retryAfter: Int)

    var errorDescription: String? {
        switch self {
        case let .notInstalled(from, to):
            return "\(from) → \(to) 的离线语言包尚未安装"
        case let .unsupportedPair(from, to):
            return "系统不支持 \(from) → \(to) 的翻译"
        case .requestFailed:
            return "翻译请求失败"
        case .onlineUnavailable:
            return "在线翻译暂时不可用（可能额度用尽或网络失败），可切换到本地翻译"
        case let .onlineCoolingDown(seconds):
            return "在线翻译冷却中，约 \(max(1, seconds)) 秒后自动重试；也可手动点“重试翻译”"
        }
    }
}

actor TranslationService {
    private var localSessions: [String: TranslationSession] = [:]
    private var cache: [String: String] = [:]
    private var failedPairs: Set<String> = []
    /// 在线失败的文本短时间内不再重试，避免 0.1 秒档把匿名额度瞬间打光。
    private var onlineFailureUntil: [String: Double] = [:]
    /// 下一次允许发起在线请求的时间戳；在 actor 内先占位再 await，
    /// 避免多个调用同时睡醒后一起发请求。
    private var nextOnlineSlotAt: Double = 0
    /// 同一时间只允许一个 MyMemory HTTP 请求在途。
    private var onlineRequestInFlight = false

    // MARK: - 语言包状态

    /// 语言包安装完成/用户点重试时清掉失败状态、在线负缓存和翻译缓存，
    /// 避免重试仍命中服务层旧译文。
    func resetFailures() {
        failedPairs.removeAll()
        onlineFailureUntil.removeAll()
        localSessions.removeAll()
        nextOnlineSlotAt = 0
        onlineRequestInFlight = false
        cache.removeAll()
    }

    func installedStatus(from: String, to: String) async -> Bool {
        let availability = LanguageAvailability()
        let status = await availability.status(from: Locale.Language(identifier: from),
                                               to: Locale.Language(identifier: to))
        return status == .installed
    }

    // MARK: - 对外接口

    func translate(texts: [String], from: String, to: String, mode: EngineKind) async throws -> [String: String] {
        try Task.checkCancellation()
        guard from != to else { return [:] }
        var result: [String: String] = [:]
        var pending: [String] = []
        var coolingUntil: Double = 0

        let now = Date().timeIntervalSince1970
        for text in texts {
            let key = cacheKey(from: from, to: to, text: text, mode: mode)
            if let cached = cache[key] {
                result[text] = cached
                continue
            }
            if mode == .online, let until = onlineFailureUntil[key], until > now {
                coolingUntil = max(coolingUntil, until)
                continue
            }
            if !pending.contains(text) {
                pending.append(text)
            }
        }
        if pending.isEmpty {
            // 全部命中负缓存时不能静默返回空，否则界面会显示绿色“正在翻译”但实际没翻。
            if mode == .online, coolingUntil > 0 {
                let seconds = max(1, Int(ceil(coolingUntil - now)))
                throw TranslationFailure.onlineCoolingDown(retryAfter: seconds)
            }
            return result
        }

        switch mode {
        case .local:
            try Task.checkCancellation()
            let translated = try await localTranslate(pending, from: from, to: to)
            // 取消发生在翻译过程中时，不能在取消后写缓存或返回部分结果。
            try Task.checkCancellation()
            for (source, target) in translated {
                result[source] = target
                cache[cacheKey(from: from, to: to, text: source, mode: mode)] = target
            }
        case .online:
            let translated = try await myMemoryTranslate(pending, from: from, to: to)
            // 切应用/锁屏会取消当前扫描；取消后不能写译文缓存，更不能写 45 秒负缓存。
            try Task.checkCancellation()
            for (source, target) in translated {
                result[source] = target
                cache[cacheKey(from: from, to: to, text: source, mode: mode)] = target
            }
            // 负缓存：失败或超长的文本 45 秒内不再发网络请求。
            let failed = Set(pending).subtracting(translated.keys)
            for source in failed {
                onlineFailureUntil[cacheKey(from: from, to: to, text: source, mode: mode)] = Date().timeIntervalSince1970 + 45
            }
            if translated.isEmpty, !pending.isEmpty {
                throw TranslationFailure.onlineUnavailable
            }
        }
        trimCacheIfNeeded()
        return result
    }

    private func cacheKey(from: String, to: String, text: String, mode: EngineKind) -> String {
        "\(mode.rawValue)|\(from)|\(to)|\(text)"
    }

    private func trimCacheIfNeeded() {
        if cache.count > 5000 { cache.removeAll(keepingCapacity: true) }
        let now = Date().timeIntervalSince1970
        onlineFailureUntil = onlineFailureUntil.filter { $0.value > now }
    }

    // MARK: - Apple 本地翻译

    private func localTranslate(_ texts: [String], from: String, to: String) async throws -> [String: String] {
        let pairKey = "\(from)|\(to)"
        if failedPairs.contains(pairKey) { throw TranslationFailure.notInstalled(from: from, to: to) }

        let availability = LanguageAvailability()
        let status = await availability.status(from: Locale.Language(identifier: from),
                                               to: Locale.Language(identifier: to))
        switch status {
        case .installed:
            break
        case .supported:
            // 已经查过一次缺失就记住，避免每轮都调用 LanguageAvailability；
            // 用户安装语言包后走 resetFailures。
            failedPairs.insert(pairKey)
            throw TranslationFailure.notInstalled(from: from, to: to)
        default:
            throw TranslationFailure.unsupportedPair(from: from, to: to)
        }

        try Task.checkCancellation()
        let session: TranslationSession
        if let existing = localSessions[pairKey] {
            session = existing
        } else {
            session = TranslationSession(installedSource: Locale.Language(identifier: from),
                                         target: Locale.Language(identifier: to))
            localSessions[pairKey] = session
        }

        do {
            let requests = texts.map { TranslationSession.Request(sourceText: $0) }
            let responses = try await session.translations(from: requests)
            var translated: [String: String] = [:]
            for response in responses {
                translated[response.sourceText] = response.targetText
            }
            if translated.isEmpty {
                // 某些实现不回传 sourceText，按顺序对应
                if responses.count == texts.count {
                    for (index, response) in responses.enumerated() {
                        translated[texts[index]] = response.targetText
                    }
                }
            }
            return translated
        } catch let error as TranslationError {
            if error ~= TranslationError.notInstalled {
                failedPairs.insert(pairKey)
                throw TranslationFailure.notInstalled(from: from, to: to)
            }
            throw TranslationFailure.requestFailed
        } catch {
            throw TranslationFailure.requestFailed
        }
    }

    // MARK: - MyMemory 在线翻译

    private func myMemoryCode(_ code: String) -> String {
        switch code {
        case "zh-Hans": return "zh-CN"
        case "zh-Hant": return "zh-TW"
        default: return code
        }
    }

    private func myMemoryTranslate(_ texts: [String], from: String, to: String) async throws -> [String: String] {
        let source = myMemoryCode(from)
        let target = myMemoryCode(to)
        var result: [String: String] = [:]

        // 串行发送，并在每个 HTTP 请求前执行间隔控制。原先的批次级等待
        // 配合 4 路 task group，实际会在每批内同时发出多个请求。
        for text in texts {
            try Task.checkCancellation()
            try await acquireOnlineSlot()
            defer { onlineRequestInFlight = false }
            let translated = try await Self.myMemoryOne(text: text, source: source, target: target)
            if let translated { result[text] = translated }
        }
        return result
    }


    /// 串行化在线请求，并按请求开始时间做 0.65 秒间隔。
    /// actor 在 await 期间可重入，因此必须先占住 nextOnlineSlotAt，
    /// 再睡眠等待，不能等睡醒后才更新时间戳。
    private func acquireOnlineSlot() async throws {
        while onlineRequestInFlight {
            try await Task.sleep(nanoseconds: 50_000_000)
            try Task.checkCancellation()
        }
        onlineRequestInFlight = true

        let now = Date().timeIntervalSince1970
        let slot = max(now, nextOnlineSlotAt)
        nextOnlineSlotAt = slot + 0.65
        if slot > now {
            do {
                try await Task.sleep(nanoseconds: UInt64((slot - now) * 1_000_000_000))
            } catch {
                onlineRequestInFlight = false
                throw error
            }
        }
    }

    private static func myMemoryOne(text: String, source: String, target: String) async throws -> String? {
        guard text.utf8.count <= 460 else { return nil }
        var components = URLComponents(string: "https://api.mymemory.translated.net/get")
        components?.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "\(source)|\(target)")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X) ScreenTranslator/1.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            try Task.checkCancellation()
            let decoded = try JSONDecoder().decode(MyMemoryResponse.self, from: data)
            var text = decoded.responseData.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return nil }
            if text.uppercased().contains("MYMEMORY WARNING") { return nil }
            text = Self.unescapeHTML(text)
            return text
        } catch is CancellationError {
            // 取消不是“翻译失败”，不能被吞成 nil 后写入 45 秒负缓存。
            throw CancellationError()
        } catch {
            return nil
        }
    }

    private static func unescapeHTML(_ text: String) -> String {
        var value = text
        let entities = ["&quot;": "\"", "&#39;": "'", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&nbsp;": " "]
        for (entity, replacement) in entities {
            value = value.replacingOccurrences(of: entity, with: replacement)
        }
        return value
    }
}

private struct MyMemoryResponse: Decodable {
    struct Data: Decodable {
        let translatedText: String
    }
    let responseData: Data
}
