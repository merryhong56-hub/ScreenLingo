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
        let reasoning_effort: String?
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

    /// 连接测试：先查 /models，再用一小段文本跑一次真实翻译。
    static func probe(config: LocalAIConfig) async throws -> String {
        guard let modelsURL = config.modelsURL else { throw LocalAIError.invalidEndpoint }
        var request = URLRequest(url: modelsURL)
        request.timeoutInterval = 12
        authorize(&request, config: config)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LocalAIError.emptyResponse }
        guard http.statusCode == 200 else {
            throw LocalAIError.badStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        let models = (try? JSONDecoder().decode(ModelsResponse.self, from: data))?.data.map(\.id) ?? []
        if !config.model.isEmpty, !models.contains(config.model) {
            throw LocalAIError.modelNotFound(config.model, models)
        }
        let translated = try await translate(texts: ["Hello, this is a connection test."],
                                             from: "en", to: "zh-Hans",
                                             config: config, context: [])
        let sample = translated.first?.value ?? ""
        guard !sample.isEmpty else { throw LocalAIError.emptyResponse }
        return "连接成功，模型 \(config.model)；测试译文：\(sample.prefix(80))"
    }

    /// 批量翻译。优先一次请求多条，模型输出数量不对时再逐条回退。
    static func translate(texts: [String], from: String, to: String,
                          config: LocalAIConfig,
                          context: [TranslationContextItem]) async throws -> [String: String] {
        guard !texts.isEmpty else { return [:] }
        var result: [String: String] = [:]
        if texts.count <= 8 {
            result = try await translateBatch(texts: texts, from: from, to: to,
                                             config: config, context: context)
        } else {
            var index = 0
            while index < texts.count {
                let end = min(index + 8, texts.count)
                let chunk = Array(texts[index..<end])
                let part = try await translateBatch(texts: chunk, from: from, to: to,
                                                   config: config, context: context)
                result.merge(part) { _, new in new }
                index = end
            }
        }

        // 小模型偶尔会把其中一行原样抄回英文。批量输出数量正确时这种错误
        // 不会被发现，因此对可疑行单独重试；仍失败就从结果中剔除，交给上层
        // 显示“部分翻译失败”，绝不把英文原文当成译文画上去。
        let suspects = texts.filter { text in
            guard let translated = result[text] else { return false }
            return looksUntranslated(source: text, translation: translated, to: to)
        }
        for text in suspects {
            guard let single = try? await translateBatch(texts: [text], from: from, to: to,
                                                        config: config, context: context),
                  let translated = single[text],
                  !looksUntranslated(source: text, translation: translated, to: to) else {
                result[text] = nil
                continue
            }
            result[text] = translated
        }
        return result
    }

    private static func looksUntranslated(source: String, translation: String, to: String) -> Bool {
        let sourceKey = source.lowercased().filter { !$0.isWhitespace }
        let translationKey = translation.lowercased().filter { !$0.isWhitespace }
        if !sourceKey.isEmpty, sourceKey == translationKey { return true }
        let target = to.lowercased()
        let targetIsCJK = target.hasPrefix("zh") || target.hasPrefix("ja") || target.hasPrefix("ko")
        if targetIsCJK {
            let sourceHasLatin = source.rangeOfCharacter(from: .letters) != nil &&
                source.unicodeScalars.contains { (0x41...0x7A).contains($0.value) }
            let translationHasCJK = translation.unicodeScalars.contains {
                (0x4E00...0x9FFF).contains($0.value) || (0x3040...0x30FF).contains($0.value) ||
                (0xAC00...0xD7AF).contains($0.value)
            }
            if sourceHasLatin, !translationHasCJK, sourceKey.count >= 8 { return true }
        }
        if target.hasPrefix("en") {
            let sourceHasCJK = source.unicodeScalars.contains { (0x4E00...0x9FFF).contains($0.value) }
            let translationHasLatin = translation.unicodeScalars.contains { (0x41...0x7A).contains($0.value) }
            if sourceHasCJK, !translationHasLatin { return true }
        }
        return false
    }

    private static func translateBatch(texts: [String], from: String, to: String,
                                       config: LocalAIConfig,
                                       context: [TranslationContextItem]) async throws -> [String: String] {
        guard let url = config.chatCompletionsURL else { throw LocalAIError.invalidEndpoint }
        let sourceName = AppLanguage.normalized(from)?.name ?? from
        let targetName = AppLanguage.normalized(to)?.name ?? to

        var system = """
        You are a precise screen translator. Translate every input line from \(sourceName) to \(targetName).
        Preserve meaning, punctuation, line breaks, UI labels, product names, numbers and code identifiers.
        Do not add explanations, notes or quotation marks. Do not merge separate input lines.
        Return ONLY a JSON array of strings, with exactly one string per input line, in the same order.
        """
        if !context.isEmpty {
            let recent = context.prefix(6).map { "\($0.source) => \($0.translation)" }.joined(separator: "\n")
            system += "\n\nRecent screen context for terminology consistency (do not translate these context lines):\n\(recent)"
        }

        let payload = ChatRequest(model: config.model,
                                  messages: [.init(role: "system", content: system),
                                             .init(role: "user", content: jsonArray(texts))],
                                  temperature: config.temperature,
                                  max_tokens: max(config.maxTokens, min(4096, texts.count * 90 + 160)),
                                  stream: false,
                                  reasoning_effort: "none")
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        authorize(&request, config: config)
        request.httpBody = try JSONEncoder().encode(payload)

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw LocalAIError.emptyResponse }
        guard http.statusCode == 200 else {
            throw LocalAIError.badStatus(http.statusCode, String(data: data, encoding: .utf8) ?? "")
        }
        let decoded = try JSONDecoder().decode(ChatResponse.self, from: data)
        guard let message = decoded.choices.first?.message else { throw LocalAIError.emptyResponse }
        let raw = message.content?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !raw.isEmpty else {
            throw LocalAIError.emptyResponse
        }

        if let array = decodeStringArray(raw), array.count == texts.count {
            var result: [String: String] = [:]
            for (index, text) in texts.enumerated() {
                let translated = array[index].trimmingCharacters(in: .whitespacesAndNewlines)
                if !translated.isEmpty { result[text] = translated }
            }
            return result
        }
        // 有些模型不严格遵守 JSON；按行拆分，数量一致时才采用。
        let lines = raw.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if lines.count == texts.count {
            return Dictionary(uniqueKeysWithValues: zip(texts, lines))
        }
        // 批量解析失败时逐条重试，避免一条坏输出拖垮整屏。
        var result: [String: String] = [:]
        for text in texts {
            let single = try await translateBatch(texts: [text], from: from, to: to,
                                                 config: config, context: context)
            result.merge(single) { _, new in new }
        }
        return result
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
