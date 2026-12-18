import Foundation

@main
struct SettingsSelfTest {
    static func check(_ condition: @autoclosure () -> Bool, _ message: String) {
        if !condition() {
            print("FAIL \(message)")
            exit(1)
        }
    }

    static func main() {
        // 1. 带 query / userinfo 的 endpoint：真实请求 URL 必须正确拼接且保留 query。
        let config = LocalAIConfig(endpoint: "https://user:pass@example.com:8443/v1?api-version=2024-01-01&api-key=SECRET",
                                   model: "demo-model",
                                   apiKey: "sk-demo",
                                   temperature: 0.1,
                                   maxTokens: 800,
                                   contextEnabled: false,
                                   apiKeyRevision: "rev1")
        guard let chat = config.chatCompletionsURL else {
            print("FAIL chat URL nil"); exit(1)
        }
        let chatComponents = URLComponents(url: chat, resolvingAgainstBaseURL: false)
        check(chatComponents?.path == "/v1/chat/completions", "chat path with query")
        check(chatComponents?.queryItems?.contains { $0.name == "api-version" && $0.value == "2024-01-01" } == true,
              "chat keeps api-version query")
        check(chatComponents?.queryItems?.contains { $0.name == "api-key" && $0.value == "SECRET" } == true,
              "chat keeps api-key query for request")
        check(chatComponents?.user == "user" && chatComponents?.password == "pass",
              "chat keeps userinfo for request")
        guard let models = config.modelsURL else { print("FAIL models URL nil"); exit(1) }
        let modelComponents = URLComponents(url: models, resolvingAgainstBaseURL: false)
        check(modelComponents?.path == "/v1/models", "models path with query")
        check(modelComponents?.query == chatComponents?.query, "models keeps query")

        // 2. 缓存签名与同意身份不得包含 query 凭据 / userinfo。
        let signature = config.cacheSignature
        check(!signature.contains("SECRET") && !signature.contains("api-key"), "signature hides query token")
        check(!signature.contains("pass") && !signature.contains("user"), "signature hides userinfo")
        check(!signature.contains("?"), "signature is not raw URL")
        check(signature.contains("https://example.com:8443/v1/chat/completions"), "signature keeps safe identity")
        check(signature.contains("|q="), "signature keeps query digest")
        check(config.remoteConsentIdentity == "https://example.com:8443/v1/chat/completions",
              "consent identity strips credentials and query")

        var changedQuery = config
        changedQuery.endpoint = "https://user:pass@example.com:8443/v1?api-version=2024-02-01&api-key=SECRET"
        check(changedQuery.cacheSignature != signature, "query change changes signature")
        var otherUser = config
        otherUser.endpoint = "https://other:otherpass@example.com:8443/v1?api-version=2024-01-01&api-key=SECRET"
        check(otherUser.cacheSignature == signature, "userinfo change does not change signature")

        // 3. 无路径 / 已含 /v1 / 已含完整子路径 / 非 http 地址。
        var base = config
        base.endpoint = "http://127.0.0.1:1235"
        check(base.chatCompletionsURL?.absoluteString == "http://127.0.0.1:1235/v1/chat/completions",
              "base endpoint gets /v1")
        check(base.modelsURL?.absoluteString == "http://127.0.0.1:1235/v1/models", "base models URL")
        check(base.isLoopback, "loopback detection")
        base.endpoint = "http://127.0.0.1:1235/v1/chat/completions?x=1"
        check(URLComponents(url: base.chatCompletionsURL!, resolvingAgainstBaseURL: false)?.path == "/v1/chat/completions",
              "full path not duplicated")
        check(URLComponents(url: base.chatCompletionsURL!, resolvingAgainstBaseURL: false)?.query == "x=1",
              "full path keeps query")
        base.endpoint = "https://gateway.example/openai/v1?api-version=2"
        check(URLComponents(url: base.chatCompletionsURL!, resolvingAgainstBaseURL: false)?.path == "/openai/v1/chat/completions",
              "custom prefix keeps path")
        base.endpoint = "https://gateway.example/openai"
        check(URLComponents(url: base.chatCompletionsURL!, resolvingAgainstBaseURL: false)?.path == "/openai/v1/chat/completions",
              "custom prefix adds v1")
        base.endpoint = "ftp://example.com/v1"
        check(base.chatCompletionsURL == nil && base.modelsURL == nil, "non-http endpoint rejected")
        base.endpoint = ""
        check(base.chatCompletionsURL == nil, "empty endpoint rejected")

        // 4. 本地 AI 请求参数与专名判断。
        check(LocalAIClient.shouldSendReasoningEffort("qwen3-8b"), "qwen3 reasoning")
        check(LocalAIClient.shouldSendReasoningEffort("o1-mini"), "o1 reasoning")
        check(!LocalAIClient.shouldSendReasoningEffort("qwen2.5-1.5b-instruct"), "qwen2.5 no reasoning")
        check(!LocalAIClient.shouldSendReasoningEffort("gpt-4o"), "gpt-4o no reasoning")
        check(!LocalAIClient.looksLikeProperName("CANCEL"), "CANCEL is translatable")
        check(!LocalAIClient.looksLikeProperName("SAVE"), "SAVE is translatable")
        check(!LocalAIClient.looksLikeProperName("NEXT"), "NEXT is translatable")
        check(!LocalAIClient.looksLikeProperName("DONE"), "DONE is translatable")
        check(!LocalAIClient.looksLikeProperName("Version 2"), "Version 2 is translatable")
        check(LocalAIClient.looksLikeProperName("API"), "API acronym preserved")
        check(LocalAIClient.looksLikeProperName("GitHub"), "GitHub preserved")
        check(LocalAIClient.looksLikeProperName("Python"), "Python preserved")
        check(LocalAIClient.looksLikeProperName("A17"), "product code preserved")
        check(LocalAIClient.looksLikeProperName("123"), "number preserved")

        // 5. 语言码清单在 AppLanguage 与术语/记忆模块之间保持一致。
        check(Set(AppLanguage.targets.map(\.code)) == Set(CustomGlossaryStore.knownTargetCodes),
              "known target codes match AppLanguage.targets")

        print("PASS endpoint=query-safe signature=redacted consent=stripped fallback=probe-decoupled proper-name=ui-words")
    }
}