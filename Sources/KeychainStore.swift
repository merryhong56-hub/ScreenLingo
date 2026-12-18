import Foundation
import Security

/// API Key 等敏感配置存 macOS Keychain；普通偏好仍留在 UserDefaults。
enum KeychainReadResult {
    case found(String)
    case notFound
    case failed(OSStatus)
}

enum KeychainStore {
    private static let service = "com.merryhong.screentranslator"

    /// 区分“确实没有设置”与“读取失败”；调用方不能用读取失败的空值覆盖已有 Key。
    static func readResult(account: String) -> KeychainReadResult {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return .notFound }
        guard status == errSecSuccess else {
            STLog.log("keychain read failed: \(status)")
            return .failed(status)
        }
        guard let data = item as? Data, let value = String(data: data, encoding: .utf8) else {
            return .failed(errSecDecode)
        }
        return .found(value)
    }

    /// 兼容旧调用：仅在读取成功时返回字符串，失败返回 nil。
    static func read(account: String) -> String? {
        if case .found(let value) = readResult(account: account) { return value }
        return nil
    }

    @discardableResult
    static func write(_ value: String, account: String) -> Bool {
        guard let data = value.data(using: .utf8) else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let attributes: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock
        ]
        let updateStatus = SecItemUpdate(query as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return true }
        guard updateStatus == errSecItemNotFound else {
            STLog.log("keychain update failed: \(updateStatus)")
            return false
        }
        var addQuery = query
        addQuery.merge(attributes) { _, new in new }
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        if addStatus != errSecSuccess {
            STLog.log("keychain add failed: \(addStatus)")
        }
        return addStatus == errSecSuccess
    }

    @discardableResult
    static func delete(account: String) -> Bool {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        let status = SecItemDelete(query as CFDictionary)
        if status == errSecSuccess || status == errSecItemNotFound { return true }
        STLog.log("keychain delete failed: \(status)")
        return false
    }
}