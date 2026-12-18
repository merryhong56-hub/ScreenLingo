import Foundation

struct TranslationContextItem: Equatable {
    let source: String
    let translation: String
}

enum LocalAIError: LocalizedError {
    case invalidEndpoint
    case badStatus(Int, String)
    case emptyResponse
    case malformedResponse(String)
    case outputMismatch(expected: Int, actual: Int)
    case modelNotFound(String, [String])

    var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            return "本地 AI 地址无效，请填写 http://127.0.0.1:1235/v1 这类地址"
        case let .badStatus(code, body):
            return "本地 AI 返回 HTTP \(code)：\(body.prefix(120))"
        case .emptyResponse:
            return "本地 AI 返回空内容；请确认 Bionic/LM Studio 已加载对话模型"
        case let .malformedResponse(text):
            return "本地 AI 输出无法解析：\(text.prefix(120))"
        case let .outputMismatch(expected, actual):
            return "本地 AI 返回 \(actual) 条译文，预期 \(expected) 条"
        case let .modelNotFound(model, available):
            let list = available.isEmpty ? "没有可用模型" : available.joined(separator: "、")
            return "本地 AI 找不到模型 \(model)；当前可用：\(list)"
        }
    }
}

/// OpenAI 兼容的本地翻译客户端，适配 Bionic / LM Studio / Ollama / 其他兼容服务。
enum LocalAIClient {
    private struct ModelsResponse: Decodable {
        struct Model: Decodable { let id: String }
        let data: [Model]
    }

    private struct ChatRequest: Encodable {
        struct Message: Encodable {
            let role: String
            let content: String
        }
        let model: String
        let messages: [Message]
        let temperature: Double
        let max_tokens: Int
        let stream: Bool
        var reasoning_effort: String?
    }

    private struct ChatResponse: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable {
                let content: String?
                let reasoning_content: String?
            }
            let message: Message
            let finish_reason: String?
        }
        let choices: [Choice]
    }

    /// 获取 /v1/models 列表，供设置窗口展示和选择本地模型。
    static func fetchModels(config: LocalAIConfig) async throws -> [String] {
        guard let modelsURL = config.modelsURL else { throw LocalAIError.invalidEndpoint }
        var request = URLRequest(url: modelsURL)
        request.timeoutInterval = 12
        authorize(&request, config: config)
        let (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw LocalAIError.emptyResponse }
        guard http.statusCode == 200 else {
            throw LocalAIError.badStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        let models = (try? JSONDecoder().decode(ModelsResponse.self, from: data))?.data.map(\.id) ?? []
        return Array(Set(models)).sorted()
    }

    /// 连接测试：先查 /models（服务端不支持时跳过），再用一小段文本跑一次真实翻译。
    static func probe(config: LocalAIConfig) async throws -> String {
        var note = ""
        do {
            let models = try await fetchModels(config: config)
            if !config.model.isEmpty, !models.isEmpty, !models.contains(config.model) {
                throw LocalAIError.modelNotFound(config.model, models)
            }
            if models.isEmpty {
                note = "（/models 返回空列表，已直接测试对话接口）"
            }
        } catch let error as LocalAIError {
            if case let .badStatus(code, _) = error, code == 404 || code == 405 {
                note = "（服务端不支持 /models，已直接测试对话接口）"
            } else {
                throw error
            }
        }
        let translated = try await translate(texts: ["Hello, this is a connection test."],
                                             from: "en", to: "zh-Hans",
                                             config: config, context: [])
        let sample = translated.first?.value ?? ""
        guard !sample.isEmpty else { throw LocalAIError.emptyResponse }
        return "连接成功，模型 \(config.model)\(note)；测试译文：\(sample.prefix(80))"
    }

    /// 批量翻译。批量输出数量不对时逐条回退；单条回退只执行一次，禁止递归。
    static func translate(texts: [String], from: String, to: String,
                          config: LocalAIConfig,
                          context: [TranslationContextItem],
                          glossary: [GlossaryHint] = []) async throws -> [String: String] {
        guard !texts.isEmpty else { return [:] }
        var result: [String: String] = [:]
        if texts.count <= 8 {
            try Task.checkCancellation()
            result = try await translateChunkWithFallback(texts: texts, from: from, to: to,
                                                         config: config, context: context,
                                                         glossary: glossary)
        } else {
            var index = 0
            while index < texts.count {
                try Task.checkCancellation()
                let end = min(index + 8, texts.count)
                let chunk = Array(texts[index..<end])
                let part = try await translateChunkWithFallback(texts: chunk, from: from, to: to,
                                                               config: config, context: context,
                                                               glossary: glossary)
                result.merge(part) { _, new in new }
                index = end
            }
        }

        // 小模型偶尔会把其中一行原样抄回英文，或返回没有目标文字的标点变体。
        // 批量输出数量正确时这种错误不会被发现，因此对可疑行单独重试；
        // 仍失败就从结果中剔除，交给上层显示“部分翻译失败”。
        let suspects = texts.filter { text in
            guard let translated = result[text] else { return false }
            return looksUntranslated(source: text, translation: translated, to: to)
        }
        for text in suspects {
            try Task.checkCancellation()
            do {
                let translated = try await translateOne(text: text, from: from, to: to,
                                                        config: config, context: context,
                                                        glossary: glossary)
                if looksUntranslated(source: text, translation: translated, to: to) {
                    result[text] = nil
                } else {
                    result[text] = translated
                }
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                result[text] = nil
            }
        }
        return result
    }

    private static func translateChunkWithFallback(texts: [String], from: String, to: String,
                                                   config: LocalAIConfig,
                                                   context: [TranslationContextItem],
                                                   glossary: [GlossaryHint] = []) async throws -> [String: String] {
        do {
            return try await requestBatch(texts: texts, from: from, to: to,
                                         config: config, context: context, glossary: glossary)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as LocalAIError {
            switch error {
            case .emptyResponse, .malformedResponse, .outputMismatch:
                // 输出格式/数量问题逐条回退。
                return try await translateIndividually(texts: texts, from: from, to: to,
                                                       config: config, context: context, glossary: glossary)
            case .badStatus(let code, _) where code == 400 || code == 413 || code == 422:
                // 批量请求过大/被严格网关拒绝时也逐条回退，避免整组失败。
                return try await translateIndividually(texts: texts, from: from, to: to,
                                                       config: config, context: context, glossary: glossary)
            default:
                // 地址错误、401/403、5xx 等直接抛，避免服务不可用时对同一地址连发 8 个请求。
                throw error
            }
        }
    }

    private static func translateIndividually(texts: [String], from: String, to: String,
                                              config: LocalAIConfig,
                                              context: [TranslationContextItem],
                                              glossary: [GlossaryHint]) async throws -> [String: String] {
        var result: [String: String] = [:]
        for text in texts {
            try Task.checkCancellation()
            do {
                let translated = try await translateOne(text: text, from: from, to: to,
                                                        config: config, context: context,
                                                        glossary: glossary)
                result[text] = translated
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                continue
            }
        }
        return result
    }

    /// 单条请求最多尝试一次重试；第二次使用更强的“只返回一个字符串”提示。
    /// 该函数不会再次进入批量回退，因此模型持续返回多行时不会递归。
    private static func translateOne(text: String, from: String, to: String,
                                     config: LocalAIConfig,
                                     context: [TranslationContextItem],
                                     glossary: [GlossaryHint] = []) async throws -> String {
        var lastError: Error = LocalAIError.emptyResponse
        for attempt in 0..<2 {
            try Task.checkCancellation()
            do {
                let result = try await requestBatch(texts: [text], from: from, to: to,
                                                   config: config, context: context,
                                                   strictSingle: attempt > 0, glossary: glossary)
                guard let translated = result[text], !translated.isEmpty else {
                    throw LocalAIError.outputMismatch(expected: 1, actual: 0)
                }
                return translated
            } catch is CancellationError {
                throw CancellationError()
            } catch let error as LocalAIError {
                lastError = error
                switch error {
                case .emptyResponse, .malformedResponse, .outputMismatch:
                    continue
                default:
                    throw error
                }
            } catch {
                lastError = error
                throw error
            }
        }
        throw lastError
    }

    private static func requestBatch(texts: [String], from: String, to: String,
                                     config: LocalAIConfig,
                                     context: [TranslationContextItem],
                                     strictSingle: Bool = false,
                                     glossary: [GlossaryHint] = []) async throws -> [String: String] {
        try Task.checkCancellation()
        guard let url = config.chatCompletionsURL else { throw LocalAIError.invalidEndpoint }
        let sourceName = AppLanguage.normalized(from)?.name ?? from
        let targetName = AppLanguage.normalized(to)?.name ?? to

        var system = """
        You are a precise screen translator. Translate every input line from \(sourceName) to \(targetName).
        Preserve meaning, punctuation, line breaks, UI labels, product names, numbers and code identifiers.
        Do not add explanations, notes or quotation marks. Do not merge separate input lines.
        Return ONLY a JSON array of strings, with exactly one string per input line, in the same order.
        """
        if strictSingle {
            system += """

            There is exactly one input line in this request.
            Return exactly one JSON string in an array, for example ["译文"].
            Do not include thinking, explanations, markdown or any extra text.
            """
        }
        if !context.isEmpty {
            let recent = context.suffix(6).map { "\($0.source) => \($0.translation)" }.joined(separator: "\n")
            system += "\n\nRecent screen context for terminology consistency (do not translate these context lines):\n\(recent)"
        }
        if !glossary.isEmpty {
            let terms = glossary.prefix(12).map { "\($0.source) => \($0.translation)" }.joined(separator: "\n")
            system += "\n\nMandatory user glossary. When the source term appears, you MUST use the given translation:\n\(terms)"
        }

        let sendReasoningEffort = shouldSendReasoningEffort(config.model)
        var payload = ChatRequest(model: config.model,
                                  messages: [.init(role: "system", content: system),
                                             .init(role: "user", content: jsonArray(texts))],
                                  temperature: config.temperature,
                                  // 这是用户设置的上限，不再用 max() 突破它。
                                  max_tokens: min(4096, max(64, config.maxTokens)),
                                  stream: false,
                                  reasoning_effort: sendReasoningEffort ? "none" : nil)
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request, config: config)
        request.httpBody = try JSONEncoder().encode(payload)

        var data: Data
        var response: URLResponse
        (data, response) = try await URLSession.shared.data(for: request)
        try Task.checkCancellation()
        var http = response as? HTTPURLResponse
        // 推理模型参数并非所有网关都支持：若 400 明确指向 reasoning_effort，去掉该字段重试一次。
        if sendReasoningEffort, http?.statusCode == 400,
           let body = String(data: data, encoding: .utf8),
           body.lowercased().contains("reasoning_effort") {
            payload.reasoning_effort = nil
            request.httpBody = try JSONEncoder().encode(payload)
            (data, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            http = response as? HTTPURLResponse
        }
        guard let http else { throw LocalAIError.emptyResponse }
        guard http.statusCode == 200 else {
            throw LocalAIError.badStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let message = decoded.choices.first?.message else { throw LocalAIError.emptyResponse }
        let raw = message.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else { throw LocalAIError.emptyResponse }

        if let array = decodeStringArray(raw), array.count == texts.count {
            var result: [String: String] = [:]
            for (index, text) in texts.enumerated() {
                let translated = array[index].trimmingCharacters(in: .whitespacesAndNewlines)
                if !translated.isEmpty { result[text] = translated }
            }
            if result.count == texts.count { return result }
        }
        // 有些模型不严格遵守 JSON；只有明显是纯文本行、且数量一致时才采用。
        let lines = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if lines.count == texts.count,
           !lines.contains(where: { $0.hasPrefix("[") || $0.hasPrefix("{") || $0.hasPrefix("```") }) {
            var result: [String: String] = [:]
            for (index, text) in texts.enumerated() {
                let translated = lines[index]
                if !translated.isEmpty { result[text] = translated }
            }
            return result
        }
        let actual = decodeStringArray(raw)?.count ?? lines.count
        throw LocalAIError.outputMismatch(expected: texts.count, actual: actual)
    }

    private static func looksUntranslated(source: String, translation: String, to: String) -> Bool {
        let sourceKey = normalizedForComparison(source)
        let translationKey = normalizedForComparison(translation)
        if !sourceKey.isEmpty, sourceKey == translationKey {
            // 产品名、版本号、代码标识符允许原样保留；普通界面词仍判为可疑。
            return !looksLikeProperName(source)
        }

        let target = to.lowercased()
        let targetIsCJK = target.hasPrefix("zh") || target.hasPrefix("ja") || target.hasPrefix("ko")
        if targetIsCJK {
            let sourceHasLatin = source.unicodeScalars.contains { (0x41...0x7A).contains($0.value) }
            let translationHasCJK = translation.unicodeScalars.contains {
                (0x4E00...0x9FFF).contains($0.value) || (0x3040...0x30FF).contains($0.value) ||
                (0xAC00...0xD7AF).contains($0.value)
            }
            // 短标签的“只改标点/大小写”由上面的 normalized 相等判断处理。
            // 这里只拦明显的英文解释句，避免把 iPhone、GitHub 等应保留的产品名误删。
            if sourceHasLatin, !translationHasCJK {
                let lower = translation.lowercased()
                if lower.hasPrefix("the translation") || lower.hasPrefix("here is") ||
                    lower.hasPrefix("translation:") || translation.count > source.count + 16 {
                    return true
                }
            }
        }
        if target.hasPrefix("en") {
            let sourceHasCJK = source.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            let translationHasLatin = translation.unicodeScalars.contains { (0x41...0x7A).contains($0.value) }
            if sourceHasCJK, !translationHasLatin, translation.count > source.count + 8 { return true }
        }
        return false
    }

    private static func normalizedForComparison(_ text: String) -> String {
        text.lowercased()
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: ".!?;:,，。！？；：\"'“”‘’"))
    }

    /// 只对可能识别 reasoning_effort 的推理模型附带该字段；普通模型/旧网关不带，避免 400。
    static func shouldSendReasoningEffort(_ model: String) -> Bool {
        let lower = model.lowercased()
        let markers = ["qwen3", "qwq", "thinking", "reasoner", "deepseek-r1", "/r1", "gpt-5"]
        if markers.contains(where: { lower.contains($0) }) { return true }
        let prefixes = ["o1", "o3", "o4"]
        return prefixes.contains { lower == $0 || lower.hasPrefix($0 + "-") || lower.hasPrefix($0 + "/") }
    }

    static func looksLikeProperName(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let hasDigit = trimmed.unicodeScalars.contains { (0x30...0x39).contains($0.value) }
        if hasDigit {
            // 纯数字或粘连的产品代号（A17、v2.0、5G）视为专名；含空格的 "Version 2" 仍应翻译。
            if !trimmed.contains(where: { $0.isWhitespace }) { return true }
        }
        if trimmed.contains("#") || trimmed.contains("+") || trimmed.contains("/") { return true }
        // camelCase / PascalCase 中的连续大写（GitHub、iPhone、macOS、OpenAI）
        let scalars = Array(trimmed.unicodeScalars)
        if scalars.count >= 2 {
            for index in 1..<scalars.count {
                if (0x61...0x7A).contains(scalars[index - 1].value),
                   (0x41...0x5A).contains(scalars[index].value) {
                    return true
                }
            }
        }
        // 只把常见缩写当专名；CANCEL / SAVE / NEXT 等全大写 UI 词必须继续翻译。
        let knownAcronyms: Set<String> = [
            "API", "URL", "URI", "HTTP", "HTTPS", "HTML", "CSS", "JSON", "XML", "SQL",
            "PDF", "PNG", "JPG", "JPEG", "GIF", "SVG", "USB", "SSD", "HDD", "CPU", "GPU",
            "RAM", "UI", "UX", "CLI", "SDK", "IDE", "VPN", "DNS", "IP", "TCP", "UDP",
            "FTP", "SSH", "TLS", "SSL", "UTF", "ASCII", "REST", "CRUD", "CRM", "ERP",
            "QR", "HDMI", "AI", "ML"
        ]
        let letters = trimmed.filter { $0.isLetter }
        if letters.count >= 2, letters.allSatisfy({ $0.isUppercase }),
           knownAcronyms.contains(trimmed.uppercased()) { return true }
        let known: Set<String> = [
            "python", "swift", "javascript", "typescript", "java", "rust", "golang",
            "linux", "windows", "android", "ios", "macos", "github", "gitlab", "docker",
            "kubernetes", "sqlite", "postgresql", "mysql", "redis", "openai", "chatgpt",
            "iphone", "ipad", "macbook", "airpods", "safari", "chrome", "firefox",
            "vscode", "xcode", "photoshop", "figma", "notion", "slack", "discord"
        ]
        return known.contains(trimmed.lowercased())
    }

    private static func authorize(_ request: inout URLRequest, config: LocalAIConfig) {
        let key = config.apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if !key.isEmpty {
            request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        }
    }

    private static func jsonArray(_ texts: [String]) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.withoutEscapingSlashes]
        if let data = try? encoder.encode(texts), let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "[]"
    }

    private static func decodeStringArray(_ raw: String) -> [String]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("```") {
            if let firstNewline = text.firstIndex(of: "\n") {
                text = String(text[text.index(after: firstNewline)...])
            }
            if text.hasSuffix("```") { text.removeLast(3) }
            text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]") else { return nil }
        let slice = String(text[start...end])
        guard let data = slice.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode([String].self, from: data)
    }
}
