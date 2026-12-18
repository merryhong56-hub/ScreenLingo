import Foundation

// 自测用的最小 EngineKind 定义；与 Sources/Settings.swift 中的 rawValue 保持一致。
enum EngineKind: String, CaseIterable {
    case local
    case localAI
    case online

    var shortName: String {
        switch self {
        case .local: return "本地"
        case .localAI: return "本地 AI"
        case .online: return "在线"
        }
    }
}