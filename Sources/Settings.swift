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

enum EngineKind: String {
    case local
    case online

    var name: String {
        switch self {
        case .local: return "本地翻译（Apple，离线）"
        case .online: return "在线翻译（MyMemory）"
        }
    }

    var shortName: String {
        switch self {
        case .local: return "本地"
        case .online: return "在线"
        }
    }
}

final class Settings {
    static let shared = Settings()
    private let defaults = UserDefaults.standard

    private enum Key {
        static let source = "sourceLanguage"
        static let target = "targetLanguage"
        static let engine = "engineKind"
        static let cover = "coverBackground"
        static let interval = "refreshInterval"
        static let onlineConsent = "onlineConsent"
        static let excludedApps = "excludedApps"
    }

    private init() {}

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
            let value = defaults.double(forKey: Key.interval)
            return value == 0 ? 0.6 : value
        }
        set { defaults.set(newValue, forKey: Key.interval) }
    }

    /// 不需要翻译的应用（Bundle Identifier）
    var excludedBundleIDs: [String] {
        get { defaults.stringArray(forKey: Key.excludedApps) ?? [] }
        set { defaults.set(newValue, forKey: Key.excludedApps) }
    }

    var onlineConsentGiven: Bool {
        get { defaults.bool(forKey: Key.onlineConsent) }
        set { defaults.set(newValue, forKey: Key.onlineConsent) }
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
