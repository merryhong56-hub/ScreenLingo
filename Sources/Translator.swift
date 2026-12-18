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
    /// 服务端 429 返回的全局冷却截止时间；这比逐条 45 秒负缓存更准确。
    private var onlineCooldownUntil: Double = 0

    // MARK: - 语言包状态

    /// 语言包安装完成/用户点重试时清掉失败状态、在线负缓存和翻译缓存，
    /// 避免重试仍命中服务层旧译文。
    func resetFailures() {
        failedPairs.removeAll()
        onlineFailureUntil.removeAll()
        localSessions.removeAll()
        nextOnlineSlotAt = 0
        // 不能在这里强行把 onlineRequestInFlight 置为 false：重置发生时旧请求
        // 可能仍在途，提前放行会让两个 MyMemory 请求重叠。只清时间槽，
        // 在途请求结束后由它自己的 defer 释放串行门。
        onlineCooldownUntil = 0
        cache.removeAll()
    }

    func installedStatus(from: String, to: String) async -> Bool {
        let availability = LanguageAvailability()
        let status = await availability.status(from: Locale.Language(identifier: from),
                                               to: Locale.Language(identifier: to))
        return status == .installed
    }

    // MARK: - 对外接口

    func translate(texts: [String], from: String, to: String, mode: EngineKind,
                   localAIConfig: LocalAIConfig? = nil,
                   context: [TranslationContextItem] = [],
                   glossary: [GlossaryHint] = []) async throws -> [String: String] {
        try Task.checkCancellation()
        guard from != to else { return [:] }
        var result: [String: String] = [:]
        var pending: [String] = []
        var coolingUntil: Double = 0

        let now = Date().timeIntervalSince1970
        for text in texts {
            let key = cacheKey(from: from, to: to, text: text, mode: mode, config: localAIConfig,
                               context: context, glossary: glossary)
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
        if mode == .online, onlineCooldownUntil > now {
            let seconds = max(1, Int(ceil(onlineCooldownUntil - now)))
            throw TranslationFailure.onlineCoolingDown(retryAfter: seconds)
        }

        switch mode {
        case .local:
            try Task.checkCancellation()
            let translated = try await localTranslate(pending, from: from, to: to)
            // 取消发生在翻译过程中时，不能在取消后写缓存或返回部分结果。
            try Task.checkCancellation()
            for (source, target) in translated {
                result[source] = target
                cache[cacheKey(from: from, to: to, text: source, mode: mode, config: localAIConfig,
                               context: context, glossary: glossary)] = target
            }
        case .localAI:
            guard let localAIConfig else { throw LocalAIError.invalidEndpoint }
            let translated = try await LocalAIClient.translate(texts: pending, from: from, to: to,
                                                              config: localAIConfig, context: context,
                                                              glossary: glossary)
            try Task.checkCancellation()
            for (source, target) in translated {
                result[source] = target
                cache[cacheKey(from: from, to: to, text: source, mode: mode, config: localAIConfig,
                               context: context, glossary: glossary)] = target
            }
            // 小模型可能只漏掉个别行。保留已成功的译文，由上层按 missing
            // 显示“部分失败”，不要因为一行失败而丢掉整屏结果。
            _ = Set(pending).subtracting(translated.keys)
        case .online:
            let translated = try await myMemoryTranslate(pending, from: from, to: to)
            // 切应用/锁屏会取消当前扫描；取消后不能写译文缓存，更不能写 45 秒负缓存。
            try Task.checkCancellation()
            for (source, target) in translated {
                result[source] = target
                cache[cacheKey(from: from, to: to, text: source, mode: mode, config: localAIConfig,
                               context: context, glossary: glossary)] = target
            }
            // 负缓存：失败或超长的文本 45 秒内不再发网络请求。
            let failed = Set(pending).subtracting(translated.keys)
            for source in failed {
                onlineFailureUntil[cacheKey(from: from, to: to, text: source, mode: mode,
                                            config: localAIConfig, context: context, glossary: glossary)] = Date().timeIntervalSince1970 + 45
            }
            if translated.isEmpty, !pending.isEmpty {
                throw TranslationFailure.onlineUnavailable
            }
        }
        trimCacheIfNeeded()
        return result
    }

    private func cacheKey(from: String, to: String, text: String, mode: EngineKind,
                          config: LocalAIConfig? = nil,
                          context: [TranslationContextItem] = [],
                          glossary: [GlossaryHint] = []) -> String {
        let tag = mode == .localAI ? "\(mode.rawValue)|\(config?.cacheSignature ?? "")" : mode.rawValue
        let contextTag = (mode == .localAI && !context.isEmpty)
            ? "|ctx:\(Self.contextFingerprint(context))"
            : ""
        let glossaryTag = (mode == .localAI && !glossary.isEmpty)
            ? "|gl:\(Self.glossaryFingerprint(glossary))"
            : ""
        return "\(tag)\(contextTag)\(glossaryTag)|\(from)|\(to)|\(text)"
    }

    private static func glossaryFingerprint(_ glossary: [GlossaryHint]) -> String {
        var hash: UInt64 = 14695981039346656037
        for item in glossary {
            for byte in "\(item.source)\u{1F}\(item.translation)\u{1F}".utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 1099511628211
            }
        }
        return String(hash, radix: 16)
    }

    /// 稳定 FNV-1a 摘要，不能使用 Swift 的 hashValue（每次进程启动会随机化）。
    private static func contextFingerprint(_ context: [TranslationContextItem]) -> String {
        var hash: UInt64 = 14695981039346656037
        for item in context {
            for byte in "\(item.source)\u{1F}\(item.translation)\u{1F}".utf8 {
                hash ^= UInt64(byte)
                hash = hash &* 1099511628211
            }
        }
        return String(hash, radix: 16)
    }

    private func trimCacheIfNeeded() {
        if cache.count > 5000 { cache.removeAll(keepingCapacity: true) }
        let now = Date().timeIntervalSince1970
        onlineFailureUntil = onlineFailureUntil.filter { $0.value > now }
    }

    // MARK: - Apple 本地翻译

    private func localTranslate(_ texts: [String], from: String, to: String) async throws -> [String: String] {
        let pairKey = "\(from)|\(to)"

        // 每次都查一次 LanguageAvailability：用户可能在运行中刚装好语言包，
        // 不能因为 failedPairs 曾标记过缺失就永久拒绝。只有状态确实仍是
        // .supported（未安装）时才保留失败标记。
        let availability = LanguageAvailability()
        let status = await availability.status(from: Locale.Language(identifier: from),
                                               to: Locale.Language(identifier: to))
        switch status {
        case .installed:
            failedPairs.remove(pairKey)
        case .supported:
            failedPairs.insert(pairKey)
            throw TranslationFailure.notInstalled(from: from, to: to)
        default:
            failedPairs.remove(pairKey)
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
            switch try await Self.myMemoryOne(text: text, source: source, target: target) {
            case .success(let translated):
                result[text] = translated
            case .failure:
                break
            case .rateLimited(let seconds):
                let retry = max(1, seconds)
                onlineCooldownUntil = Date().timeIntervalSince1970 + Double(retry)
                if result.isEmpty {
                    throw TranslationFailure.onlineCoolingDown(retryAfter: retry)
                }
                // 429 之前的成功条目必须保留：先返回部分结果，让上层缓存已成功
                // 的译文；缺失条目由 Translator 写入负缓存，下一轮不再重复请求。
                STLog.log("myMemory 429 after \(result.count) successes; cooling \(retry)s")
                return result
            }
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
                // 取消不应占用一个在线时间槽：归还本次预留的 slot。
                nextOnlineSlotAt = slot
                onlineRequestInFlight = false
                throw error
            }
        }
    }

    private enum MyMemoryLookup {
        case success(String)
        case failure
        case rateLimited(Int)
    }

    private static func myMemoryOne(text: String, source: String, target: String) async throws -> MyMemoryLookup {
        guard text.utf8.count <= 460 else { return .failure }
        var components = URLComponents(string: "https://api.mymemory.translated.net/get")
        components?.queryItems = [
            URLQueryItem(name: "q", value: text),
            URLQueryItem(name: "langpair", value: "\(source)|\(target)")
        ]
        guard let url = components?.url else { return .failure }

        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        request.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X) ScreenTranslator/1.0", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .failure }
            if http.statusCode == 429 {
                return .rateLimited(retryAfterSeconds(from: http))
            }
            guard http.statusCode == 200 else { return .failure }
            try Task.checkCancellation()
            let decoded = try JSONDecoder().decode(MyMemoryResponse.self, from: data)
            var text = decoded.responseData.translatedText.trimmingCharacters(in: .whitespacesAndNewlines)
            if text.isEmpty { return .failure }
            if text.uppercased().contains("MYMEMORY WARNING") { return .failure }
            text = Self.unescapeHTML(text)
            return .success(text)
        } catch is CancellationError {
            // 取消不是“翻译失败”，不能被吞成 nil 后写入 45 秒负缓存。
            throw CancellationError()
        } catch {
            return .failure
        }
    }

    /// 解析 429 的 Retry-After：支持秒数，也支持 HTTP-date。
    private static func retryAfterSeconds(from response: HTTPURLResponse) -> Int {
        guard let raw = response.value(forHTTPHeaderField: "Retry-After")?
            .trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return 45
        }
        if let seconds = Int(raw) { return max(1, seconds) }
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: raw) {
                return max(1, Int(ceil(date.timeIntervalSinceNow)))
            }
        }
        return 45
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
