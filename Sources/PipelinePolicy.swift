import Foundation

/// 引擎回退链：只返回允许自动尝试的次选引擎。
/// 在线回退必须同时满足“用户开启回退”和“已明确同意联网”，绝不静默上传。
enum EngineFallbackPolicy {
    static func fallbackChain(primary: EngineKind, allowLocal: Bool,
                              allowOnline: Bool, onlineConsent: Bool) -> [EngineKind] {
        var chain: [EngineKind] = []
        if primary != .local, allowLocal {
            chain.append(.local)
        }
        if primary != .online, allowOnline, onlineConsent {
            chain.append(.online)
        }
        return chain
    }
}

/// 最新帧优先策略：翻译进行中时，只有新画面相对在途画面发生“明显变化”才抢占，
/// 避免光标闪烁/时钟跳动导致频繁取消正在进行的翻译。
enum ScanQueuePolicy {
    static let preemptPixelRatio = 0.06

    static func shouldPreempt(activeHash: UInt64?,
                              activeThumbnail: [UInt8]?,
                              latestHash: UInt64,
                              latestThumbnail: [UInt8],
                              protectionChanged: Bool = false) -> Bool {
        if protectionChanged { return true }
        guard let activeHash, let activeThumbnail else { return false }
        if activeHash == latestHash { return false }
        guard activeThumbnail.count == latestThumbnail.count, !activeThumbnail.isEmpty else {
            return true
        }
        var changed = 0
        for index in activeThumbnail.indices where
            abs(Int(activeThumbnail[index]) - Int(latestThumbnail[index])) >= 20 {
            changed += 1
        }
        return Double(changed) / Double(activeThumbnail.count) >= preemptPixelRatio
    }
}

/// 诊断文本脱敏：导出诊断信息前移除常见凭据格式、令牌和用户主目录。
enum DiagnosticRedactor {
    private static let patterns: [(String, String)] = [
        (#"(?i)bearer\s+[A-Za-z0-9._\-~+/=]+"#, "Bearer [REDACTED]"),
        (#"sk-[A-Za-z0-9_\-]{8,}"#, "[REDACTED]"),
        (#"(?i)(["']?(?:api[_\-]?key|token|password|passwd|secret)["']?\s*[:=]\s*)("[^"]*"|'[^']*'|[^\s,;}\]]+)"#,
         "$1[REDACTED]"),
        (#"(?i)(authorization\s*[:=]\s*)("[^"]*"|'[^']*'|[^\r\n]+)"#, "$1[REDACTED]"),
        (#"(?i)(https?://)([^/\s@]+)@"#, "$1[REDACTED]@")
    ]

    static func redact(_ text: String) -> String {
        var value = text
        for (pattern, replacement) in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let range = NSRange(value.startIndex..<value.endIndex, in: value)
            value = regex.stringByReplacingMatches(in: value, options: [], range: range, withTemplate: replacement)
        }
        let home = NSHomeDirectory()
        if !home.isEmpty, home.count > 1 {
            value = value.replacingOccurrences(of: home, with: "~")
        }
        return value
    }
}