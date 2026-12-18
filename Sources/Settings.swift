import Foundation
import AppKit

/// 支持的语言。auto 仅用于源语言。
enum AppLanguage: String, CaseIterable {
    case auto
    case english
    case simplifiedChinese
    case traditionalChinese
    case japanese
    case korean
    case french
    case german
    case spanish
    case russian
    case portuguese
    case italian
    case arabic
    case thai
    case vietnamese

    var code: String {
        switch self {
        case .auto: return ""
        case .english: return "en"
        case .simplifiedChinese: return "zh-Hans"
        case .traditionalChinese: return "zh-Hant"
        case .japanese: return "ja"
        case .korean: return "ko"
        case .french: return "fr"
        case .german: return "de"
        case .spanish: return "es"
        case .russian: return "ru"
        case .portuguese: return "pt"
        case .italian: return "it"
        case .arabic: return "ar"
        case .thai: return "th"
        case .vietnamese: return "vi"
        }
    }

    /// Vision OCR 使用的 BCP-47 标识
    var visionCode: String {
        switch self {
        case .auto: return ""
        case .english: return "en-US"
        case .simplifiedChinese: return "zh-Hans"
        case .traditionalChinese: return "zh-Hant"
        case .japanese: return "ja-JP"
        case .korean: return "ko-KR"
        case .french: return "fr-FR"
        case .german: return "de-DE"
        case .spanish: return "es-ES"
        case .russian: return "ru-RU"
        case .portuguese: return "pt-BR"
        case .italian: return "it-IT"
        case .arabic: return "ar-SA"
        case .thai: return "th-TH"
        case .vietnamese: return "vi-VN"
        }
    }

    var name: String {
        switch self {
        case .auto: return "自动检测"
        case .english: return "英语"
        case .simplifiedChinese: return "简体中文"
        case .traditionalChinese: return "繁體中文"
        case .japanese: return "日语"
        case .korean: return "韩语"
        case .french: return "法语"
        case .german: return "德语"
        case .spanish: return "西班牙语"
        case .russian: return "俄语"
        case .portuguese: return "葡萄牙语"
        case .italian: return "意大利语"
        case .arabic: return "阿拉伯语"
        case .thai: return "泰语"
        case .vietnamese: return "越南语"
        }
    }

    var locale: Locale.Language {
        Locale.Language(identifier: code)
    }

    static var sources: [AppLanguage] { allCases }

    static var targets: [AppLanguage] { allCases.filter { $0 != .auto } }

    /// 把任意 BCP-47 标识规范化为本枚举
    static func normalized(_ identifier: String) -> AppLanguage? {
        let lower = identifier.lowercased()
        if lower == "zh" || lower.hasPrefix("zh-hans") || lower == "zh-cn" || lower == "zh-sg" { return .simplifiedChinese }
        if lower.hasPrefix("zh-hant") || lower == "zh-tw" || lower == "zh-hk" || lower == "zh-mo" { return .traditionalChinese }
        for language in allCases where language != .auto {
            let code = language.code.lowercased()
            if lower == code || lower.hasPrefix(code + "-") { return language }
        }
        if lower.hasPrefix("zh") { return .simplifiedChinese }
        return nil
    }

    var isCJK: Bool {
        [.simplifiedChinese, .traditionalChinese, .japanese, .korean].contains(self)
    }
}

enum EngineKind: String, CaseIterable {
    case local
    case localAI
    case online

    var name: String {
        switch self {
        case .local: return "本地翻译（Apple，离线）"
        case .localAI: return "本地 AI（OpenAI 兼容）"
        case .online: return "在线翻译（MyMemory）"
        }
    }

    var shortName: String {
        switch self {
        case .local: return "本地"
        case .localAI: return "本地 AI"
        case .online: return "在线"
        }
    }
}

/// 本地 AI 引擎配置。默认指向 Bionic / LM Studio 的 OpenAI 兼容服务。
struct LocalAIConfig: Equatable {
    var endpoint: String
    var model: String
    var apiKey: String
    var temperature: Double
    var maxTokens: Int
    /// 参与 prompt 的近期上下文是否开启；同时用于缓存签名。
    var contextEnabled: Bool = false
    /// Opaque revision changes when the credential changes; the API key itself is never
    /// embedded in cache keys or logs.
    var apiKeyRevision: String = ""

    static let defaultEndpoint = "http://127.0.0.1:1235/v1"
    static let defaultModel = "qwen2.5-1.5b-instruct"

    static var defaultValue: LocalAIConfig {
        LocalAIConfig(endpoint: defaultEndpoint,
                      model: defaultModel,
                      apiKey: "",
                      temperature: 0.1,
                      maxTokens: 800,
                      contextEnabled: false)
    }

    var host: String? {
        chatCompletionsURL?.host?.lowercased()
    }

    /// 只有回环地址才默认视为“文字不离开本机”。
    var isLoopback: Bool {
        guard let rawHost = host else { return false }
        let normalized = rawHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).lowercased()
        if normalized == "localhost" || normalized.hasSuffix(".localhost") || normalized == "::1" {
            return true
        }
        // The complete 127.0.0.0/8 range is IPv4 loopback, not only 127.0.0.1.
        let octets = normalized.split(separator: ".")
        if octets.count == 4,
           octets[0] == "127",
           octets.dropFirst().allSatisfy({ part in
               guard let value = Int(part) else { return false }
               return (0...255).contains(value)
           }) {
            return true
        }
        return false
    }

    /// Consent is bound to the normalized request endpoint (scheme/host/port/path),
    /// not only the host. Changing service port or API path requires fresh consent.
    var remoteConsentIdentity: String? {
        guard let url = chatCompletionsURL,
              let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased(),
              ["http", "https"].contains(scheme) else { return nil }
        var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        components?.scheme = scheme
        components?.host = host
        // Endpoint query/user-info may contain tokens; they are not needed to identify
        // the destination consent scope and must not be copied into UserDefaults.
        components?.user = nil
        components?.password = nil
        components?.query = nil
        components?.fragment = nil
        return components?.string
    }

    var isPlainHTTP: Bool {
        chatCompletionsURL?.scheme?.lowercased() == "http"
    }

    /// 规范化基础地址：允许 http://host:port、.../v1、.../v1/chat/completions；
    /// 用 URLComponents 拼路径，保留 query（如 api-version）且不把 query 拼进路径。
    private var openAIBaseComponents: URLComponents? {
        let raw = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty,
              var components = URLComponents(string: raw),
              let scheme = components.scheme?.lowercased(),
              ["http", "https"].contains(scheme),
              components.host != nil else { return nil }
        var path = components.path
        while path.hasSuffix("/") { path.removeLast() }
        for suffix in ["/chat/completions", "/models"] where path.hasSuffix(suffix) {
            path = String(path.dropLast(suffix.count))
        }
        if path.hasSuffix("/v1") {
            components.path = path
        } else if path.isEmpty {
            components.path = "/v1"
        } else {
            components.path = path + "/v1"
        }
        return components
    }

    /// 端点规范化：允许用户只填 http://host:port 或 .../v1；保留原有 query。
    var chatCompletionsURL: URL? {
        guard var components = openAIBaseComponents else { return nil }
        components.path += "/chat/completions"
        return components.url
    }

    var modelsURL: URL? {
        guard var components = openAIBaseComponents else { return nil }
        components.path += "/models"
        return components.url
    }

    private static func stableDigest(_ text: String) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1099511628211
        }
        return String(hash, radix: 16)
    }

    /// 影响译文结果的配置必须进入缓存 key；凭据只使用随机 revision，不暴露密钥本身。
    /// endpoint 的 userinfo/query 不写入缓存签名，只保留 query 的不可逆短摘要。
    var cacheSignature: String {
        let temp = String(format: "%.3f", temperature)
        let auth: String
        if apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            auth = "none"
        } else {
            auth = "set-\(apiKeyRevision.isEmpty ? "legacy" : apiKeyRevision)"
        }
        let ctx = contextEnabled ? "ctx=1" : "ctx=0"
        var safeEndpoint = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if var components = URLComponents(string: safeEndpoint) {
            components.user = nil
            components.password = nil
            components.query = nil
            components.fragment = nil
            safeEndpoint = components.string ?? ""
        } else if let queryStart = safeEndpoint.firstIndex(of: "?") {
            safeEndpoint = String(safeEndpoint[..<queryStart])
        }
        let identity = remoteConsentIdentity ?? safeEndpoint
        let query = URLComponents(string: endpoint.trimmingCharacters(in: .whitespacesAndNewlines))?
            .percentEncodedQuery ?? ""
        let queryTag = query.isEmpty ? "" : "|q=\(Self.stableDigest(query))"
        return "\(identity)\(queryTag)|\(model)|t=\(temp)|m=\(maxTokens)|\(ctx)|auth=\(auth)"
    }
}

/// 软件列表的两种筛选方式：黑名单（不翻译勾选的应用）或白名单（只翻译勾选的应用）。
enum AppFilterMode: String, CaseIterable {
    case exclude
    case include

    var name: String {
        switch self {
        case .exclude: return "不翻译勾选的软件"
        case .include: return "只翻译勾选的软件"
        }
    }

    var shortName: String {
        switch self {
        case .exclude: return "排除勾选"
        case .include: return "只翻勾选"
        }
    }
}

/// 捕获/翻译范围：整屏，或只翻译当前最前面的普通窗口。
enum CaptureScope: String, CaseIterable {
    case fullScreen
    case frontWindow

    var name: String {
        switch self {
        case .fullScreen: return "整屏"
        case .frontWindow: return "仅当前活动窗口"
        }
    }
}

enum APIKeySaveOutcome {
    case deleted
    case keychain
    case plaintextFallback
    /// 读取 Keychain 失败时，空输入不覆盖/删除原 Key。
    case preservedAfterReadFailure
}

final class Settings {
    static let shared = Settings()

    /// 菜单里可选的刷新间隔；0.1 秒是允许的最小值
    static let intervalOptions: [Double] = [0.1, 0.2, 0.4, 0.6, 0.8, 1.2, 2.0, 3.0]
    private let defaults = UserDefaults.standard

    // API Key 只在启动后第一次访问时同步读一次 Keychain；之后全部走内存缓存，
    // 避免 0.1 秒扫描在主线程反复触发 Keychain IPC。
    private var cachedLocalAIKey: String = ""
    private var localAIKeyCacheLoaded = false
    private var localAIKeyInPlaintextPreferences = false
    private(set) var localAIAPIKeyReadFailed = false

    private enum Key {
        static let source = "sourceLanguage"
        static let target = "targetLanguage"
        static let engine = "engineKind"
        static let cover = "coverBackground"
        static let interval = "refreshInterval"
        static let onlineConsent = "onlineConsent"
        static let excludedApps = "excludedApps"
        static let selectedApps = "selectedApps"
        static let excludedBundleIDs = "excludedBundleIDs"
        static let includedBundleIDs = "includedBundleIDs"
        static let appFilterMode = "appFilterMode"
        static let keyboardProtectionPrompted = "keyboardProtectionPrompted"
        static let stabilityGate = "stabilityGateEnabled"
        static let paragraphMerge = "paragraphMergeEnabled"
        static let localAIEndpoint = "localAIEndpoint"
        static let localAIModel = "localAIModel"
        static let localAIAPIKey = "localAIAPIKey"
        static let localAITemperature = "localAITemperature"
        static let localAIMaxTokens = "localAIMaxTokens"
        static let localAIContext = "localAIContextEnabled"
        static let localAIRemoteConsentIdentity = "localAIRemoteConsentIdentity"
        static let localAIKeyRevision = "localAIKeyRevision"
        static let fallbackToLocal = "fallbackToLocalEnabled"
        static let fallbackToOnline = "fallbackToOnlineEnabled"
        static let captureScope = "captureScope"
        static let filterDefaultsVersion = "filterDefaultsVersion"
        static let filterDefaultsInitialized = "filterDefaultsInitialized"
    }

    private init() {
        migrateFilterDefaultsIfNeeded()
    }

    var source: AppLanguage {
        get {
            if let raw = defaults.string(forKey: Key.source), let value = AppLanguage(rawValue: raw) { return value }
            return .english
        }
        set { defaults.set(newValue.rawValue, forKey: Key.source) }
    }

    var target: AppLanguage {
        get {
            if let raw = defaults.string(forKey: Key.target), let value = AppLanguage(rawValue: raw), value != .auto { return value }
            return .simplifiedChinese
        }
        set { defaults.set(newValue.rawValue, forKey: Key.target) }
    }

    var engine: EngineKind {
        get {
            if let raw = defaults.string(forKey: Key.engine), let value = EngineKind(rawValue: raw) { return value }
            return .local
        }
        set { defaults.set(newValue.rawValue, forKey: Key.engine) }
    }

    var coverBackground: Bool {
        get {
            if defaults.object(forKey: Key.cover) == nil { return true }
            return defaults.bool(forKey: Key.cover)
        }
        set { defaults.set(newValue, forKey: Key.cover) }
    }

    var interval: Double {
        get {
            // 0.1 秒是明确的产品取舍：优先响应速度，允许用户在高 CPU 场景
            // 通过控制窗调高间隔；这里不再声称是修正旧的 UI 显示问题。
            guard defaults.object(forKey: Key.interval) != nil else { return 0.1 }
            return min(3.0, max(0.1, defaults.double(forKey: Key.interval)))
        }
        set { defaults.set(min(3.0, max(0.1, newValue)), forKey: Key.interval) }
    }

    var keyboardProtectionPrompted: Bool {
        get { defaults.bool(forKey: Key.keyboardProtectionPrompted) }
        set { defaults.set(newValue, forKey: Key.keyboardProtectionPrompted) }
    }

    /// 两帧稳定确认：默认开启。关闭后恢复“识别到就立刻翻译”的旧行为。
    var stabilityGateEnabled: Bool {
        get {
            if defaults.object(forKey: Key.stabilityGate) == nil { return true }
            return defaults.bool(forKey: Key.stabilityGate)
        }
        set { defaults.set(newValue, forKey: Key.stabilityGate) }
    }

    /// 保守的段落合并：只合并同栏、同字号、间距很小的单行。
    var paragraphMergeEnabled: Bool {
        get {
            if defaults.object(forKey: Key.paragraphMerge) == nil { return true }
            return defaults.bool(forKey: Key.paragraphMerge)
        }
        set { defaults.set(newValue, forKey: Key.paragraphMerge) }
    }

    var localAIEndpoint: String {
        get {
            let value = defaults.string(forKey: Key.localAIEndpoint)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value! : LocalAIConfig.defaultEndpoint
        }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.localAIEndpoint) }
    }

    var localAIModel: String {
        get {
            let value = defaults.string(forKey: Key.localAIModel)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return value?.isEmpty == false ? value! : LocalAIConfig.defaultModel
        }
        set { defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: Key.localAIModel) }
    }

    private func loadLocalAIAPIKeyIfNeeded() {
        guard !localAIKeyCacheLoaded else { return }
        localAIKeyCacheLoaded = true
        let legacy = defaults.string(forKey: Key.localAIAPIKey) ?? ""
        switch KeychainStore.readResult(account: "localAIAPIKey") {
        case .found(let stored):
            cachedLocalAIKey = stored
            localAIKeyInPlaintextPreferences = false
            localAIAPIKeyReadFailed = false
            // Keychain 已有值：若旧版 UserDefaults 还有明文副本，迁移只做一次清理。
            if !legacy.isEmpty {
                defaults.removeObject(forKey: Key.localAIAPIKey)
            }
        case .notFound:
            localAIAPIKeyReadFailed = false
            if !legacy.isEmpty {
                if KeychainStore.write(legacy, account: "localAIAPIKey") {
                    cachedLocalAIKey = legacy
                    localAIKeyInPlaintextPreferences = false
                    defaults.removeObject(forKey: Key.localAIAPIKey)
                    if defaults.string(forKey: Key.localAIKeyRevision) == nil {
                        defaults.set(UUID().uuidString, forKey: Key.localAIKeyRevision)
                    }
                } else {
                    STLog.log("keychain migration unavailable; legacy API key remains in UserDefaults")
                    cachedLocalAIKey = legacy
                    localAIKeyInPlaintextPreferences = true
                }
            } else {
                cachedLocalAIKey = ""
                localAIKeyInPlaintextPreferences = false
            }
        case .failed(let status):
            // 读取失败不能当成“没有设置”：优先保留旧版明文副本供本次使用，
            // 但绝不因为一次读取失败就写空值覆盖 Keychain。
            localAIAPIKeyReadFailed = true
            if !legacy.isEmpty {
                cachedLocalAIKey = legacy
                localAIKeyInPlaintextPreferences = true
            } else {
                cachedLocalAIKey = ""
                localAIKeyInPlaintextPreferences = false
            }
            STLog.log("keychain read failed (\(status)); cached API key not overwritten")
        }
    }

    var localAIAPIKey: String {
        get {
            loadLocalAIAPIKeyIfNeeded()
            return cachedLocalAIKey
        }
        set { _ = saveLocalAIAPIKey(newValue) }
    }

    /// 写入 Keychain；若 Keychain 不可用，为兼容旧系统仍保留本机偏好设置兜底。
    @discardableResult
    func saveLocalAIAPIKey(_ newValue: String) -> APIKeySaveOutcome {
        loadLocalAIAPIKeyIfNeeded()
        let value = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.isEmpty {
            if localAIAPIKeyReadFailed {
                STLog.log("skip deleting API key: previous Keychain read failed")
                return .preservedAfterReadFailure
            }
            let deleted = KeychainStore.delete(account: "localAIAPIKey")
            defaults.removeObject(forKey: Key.localAIAPIKey)
            defaults.removeObject(forKey: Key.localAIKeyRevision)
            if deleted {
                cachedLocalAIKey = ""
                localAIKeyInPlaintextPreferences = false
                return .deleted
            }
            // 删除失败时仍保留内存中的值，避免界面误以为已清空。
            return .preservedAfterReadFailure
        }
        let previous = cachedLocalAIKey
        let changed = previous != value
        if KeychainStore.write(value, account: "localAIAPIKey") {
            cachedLocalAIKey = value
            localAIKeyInPlaintextPreferences = false
            localAIAPIKeyReadFailed = false
            defaults.removeObject(forKey: Key.localAIAPIKey)
            if changed || defaults.string(forKey: Key.localAIKeyRevision) == nil {
                defaults.set(UUID().uuidString, forKey: Key.localAIKeyRevision)
            }
            return .keychain
        }
        STLog.log("keychain unavailable, API key falls back to UserDefaults")
        cachedLocalAIKey = value
        localAIKeyInPlaintextPreferences = true
        defaults.set(value, forKey: Key.localAIAPIKey)
        if changed || defaults.string(forKey: Key.localAIKeyRevision) == nil {
            defaults.set(UUID().uuidString, forKey: Key.localAIKeyRevision)
        }
        return .plaintextFallback
    }

    var localAIAPIKeyStorageDescription: String {
        loadLocalAIAPIKeyIfNeeded()
        if localAIAPIKeyReadFailed {
            return cachedLocalAIKey.isEmpty ? "Keychain 读取失败（保留原值）" : "Keychain 读取失败，使用本机明文备用值"
        }
        if localAIKeyInPlaintextPreferences {
            return "本机偏好设置（明文兜底）"
        }
        if !cachedLocalAIKey.isEmpty { return "macOS Keychain" }
        return "未设置"
    }

    var localAIAPIKeyRevision: String {
        defaults.string(forKey: Key.localAIKeyRevision) ?? ""
    }

    /// 同意绑定到具体请求 endpoint；端口、协议或 API 路径变化会重新确认。
    var localAIRemoteConsentIdentity: String? {
        get { defaults.string(forKey: Key.localAIRemoteConsentIdentity) }
        set {
            if let newValue, !newValue.isEmpty {
                defaults.set(newValue, forKey: Key.localAIRemoteConsentIdentity)
            } else {
                defaults.removeObject(forKey: Key.localAIRemoteConsentIdentity)
            }
        }
    }

    var localAITemperature: Double {
        get {
            guard defaults.object(forKey: Key.localAITemperature) != nil else { return 0.1 }
            return min(1.0, max(0.0, defaults.double(forKey: Key.localAITemperature)))
        }
        set { defaults.set(min(1.0, max(0.0, newValue)), forKey: Key.localAITemperature) }
    }

    var localAIMaxTokens: Int {
        get {
            guard defaults.object(forKey: Key.localAIMaxTokens) != nil else { return 800 }
            return min(4096, max(64, defaults.integer(forKey: Key.localAIMaxTokens)))
        }
        set { defaults.set(min(4096, max(64, newValue)), forKey: Key.localAIMaxTokens) }
    }

    var localAIContextEnabled: Bool {
        get {
            // 默认关闭上下文，避免初次启用时把额外屏幕文字随请求发送。
            if defaults.object(forKey: Key.localAIContext) == nil { return false }
            return defaults.bool(forKey: Key.localAIContext)
        }
        set { defaults.set(newValue, forKey: Key.localAIContext) }
    }

    var localAIConfig: LocalAIConfig {
        LocalAIConfig(endpoint: localAIEndpoint,
                      model: localAIModel,
                      apiKey: localAIAPIKey,
                      temperature: localAITemperature,
                      maxTokens: localAIMaxTokens,
                      contextEnabled: localAIContextEnabled,
                      apiKeyRevision: localAIAPIKeyRevision)
    }

    /// 软件筛选方式。旧版本的 excludedApps 默认按黑名单解释，升级后行为不变。
    var appFilterMode: AppFilterMode {
        get {
            if let raw = defaults.string(forKey: Key.appFilterMode),
               let value = AppFilterMode(rawValue: raw) {
                return value
            }
            return .exclude
        }
        set { defaults.set(newValue.rawValue, forKey: Key.appFilterMode) }
    }

    /// 新安装的默认黑名单：代码/终端/设计/密码管理类应用默认不翻译。
    /// 用户一旦在设置里保存过列表，就以用户列表为准（空列表也尊重）。
    static let defaultExcludedBundleIDs: [String] = [
        "com.apple.dt.Xcode",
        "com.apple.Terminal",
        "com.googlecode.iterm2",
        "dev.warp.Warp-Stable",
        "com.microsoft.VSCode",
        "com.sublimetext.4",
        "com.google.android.studio",
        "com.jetbrains.intellij",
        "com.jetbrains.pycharm",
        "com.jetbrains.CLion",
        "com.jetbrains.goland",
        "com.jetbrains.WebStorm",
        "com.adobe.Photoshop",
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.KeychainAccess"
    ]

    /// 当前模式对应的软件列表。黑名单和白名单使用独立存储，切换模式不会把
    /// “不翻译的 A/B”直接变成“只翻译的 A/B”。
    var selectedBundleIDs: [String] {
        get {
            let key = appFilterMode == .exclude ? Key.excludedBundleIDs : Key.includedBundleIDs
            if let list = defaults.stringArray(forKey: key) { return list }
            // 迁移旧版单一列表：只迁入黑名单；白名单未配置时保持为空，避免语义反转。
            if appFilterMode == .exclude,
               let legacy = defaults.stringArray(forKey: Key.selectedApps)
                    ?? defaults.stringArray(forKey: Key.excludedApps) {
                return legacy
            }
            return []
        }
        set {
            let key = appFilterMode == .exclude ? Key.excludedBundleIDs : Key.includedBundleIDs
            defaults.set(newValue, forKey: key)
        }
    }

    /// 默认黑名单的迁移只在 Settings 初始化时做一次，getter 不再产生副作用。
    /// 这样控制窗反复读取 selectedBundleIDs 时，默认列表不会第一次读完就消失。
    private func migrateFilterDefaultsIfNeeded() {
        let explicitExcluded = defaults.object(forKey: Key.excludedBundleIDs) != nil
        let legacy = defaults.stringArray(forKey: Key.selectedApps)
            ?? defaults.stringArray(forKey: Key.excludedApps)

        // 旧版单一列表先落到新的黑名单键，后续读取才是稳定的。
        if !explicitExcluded, let legacy {
            defaults.set(legacy, forKey: Key.excludedBundleIDs)
        }

        guard !defaults.bool(forKey: Key.filterDefaultsInitialized) else { return }

        // 判断是不是真正的“新安装”。只要用户改过任何一项可见设置，或保存过
        // 软件列表，就不能突然注入 Xcode/Terminal/1Password 默认黑名单。
        let hasExistingSettings = defaults.object(forKey: Key.source) != nil ||
            defaults.object(forKey: Key.target) != nil ||
            defaults.object(forKey: Key.engine) != nil ||
            defaults.object(forKey: Key.interval) != nil ||
            defaults.object(forKey: Key.onlineConsent) != nil ||
            defaults.object(forKey: Key.cover) != nil ||
            defaults.object(forKey: Key.appFilterMode) != nil ||
            defaults.object(forKey: Key.keyboardProtectionPrompted) != nil ||
            defaults.object(forKey: Key.includedBundleIDs) != nil ||
            defaults.object(forKey: Key.excludedBundleIDs) != nil ||
            legacy != nil

        if defaults.object(forKey: Key.excludedBundleIDs) == nil, !hasExistingSettings {
            defaults.set(Self.defaultExcludedBundleIDs, forKey: Key.excludedBundleIDs)
        }
        defaults.set(1, forKey: Key.filterDefaultsVersion)
        defaults.set(true, forKey: Key.filterDefaultsInitialized)
    }

    /// 判断某个应用是否应该翻译。未知应用按桌面/Finder 处理；
    /// 黑名单模式默认翻译，白名单模式默认不翻译。
    private var selectionCache: (signature: String, set: Set<String>)?

    private func selectedSet() -> Set<String> {
        let ids = selectedBundleIDs
        let signature = "\(appFilterMode.rawValue)|\(ids.joined(separator: "\u{1F}"))"
        if let selectionCache, selectionCache.signature == signature { return selectionCache.set }
        let set = Set(ids)
        selectionCache = (signature, set)
        return set
    }

    func shouldTranslate(bundleID: String?) -> Bool {
        let selected = selectedSet()
        let identifier = bundleID ?? ""
        switch appFilterMode {
        case .exclude:
            return !selected.contains(identifier)
        case .include:
            return selected.contains(identifier)
        }
    }

    var onlineConsentGiven: Bool {
        get { defaults.bool(forKey: Key.onlineConsent) }
        set { defaults.set(newValue, forKey: Key.onlineConsent) }
    }

    /// 主引擎失败/部分缺行时，是否允许回退到 Apple 本地离线翻译。默认开启，不上传文字。
    var fallbackToLocalEnabled: Bool {
        get {
            if defaults.object(forKey: Key.fallbackToLocal) == nil { return true }
            return defaults.bool(forKey: Key.fallbackToLocal)
        }
        set { defaults.set(newValue, forKey: Key.fallbackToLocal) }
    }

    /// 是否允许回退到在线 MyMemory。默认关闭；且必须已有在线翻译同意。
    var fallbackToOnlineEnabled: Bool {
        get { defaults.bool(forKey: Key.fallbackToOnline) }
        set { defaults.set(newValue, forKey: Key.fallbackToOnline) }
    }

    var captureScope: CaptureScope {
        get {
            if let raw = defaults.string(forKey: Key.captureScope),
               let value = CaptureScope(rawValue: raw) { return value }
            return .fullScreen
        }
        set { defaults.set(newValue.rawValue, forKey: Key.captureScope) }
    }

    var pairDescription: String {
        "\(source.name) → \(target.name)"
    }
}

extension NSColor {
    var srgbComponentsSafe: (CGFloat, CGFloat, CGFloat) {
        guard let color = usingColorSpace(.sRGB) else { return (0, 0, 0) }
        return (color.redComponent, color.greenComponent, color.blueComponent)
    }
}
