import Foundation
import Security

/// Stores the OpenAI API key in the macOS login Keychain as a generic password.
/// The key is never written to UserDefaults, files, or logs.
struct KeychainService {
    static let shared = KeychainService()

    private let service = AppInfo.bundleID
    private let account = "openai-api-key"

    enum KeychainError: LocalizedError {
        case unexpectedStatus(OSStatus)
        var errorDescription: String? {
            switch self {
            case .unexpectedStatus(let status):
                let msg = SecCopyErrorMessageString(status, nil) as String? ?? "code \(status)"
                return L("钥匙串出错：\(msg)", "Keychain error: \(msg)")
            }
        }
    }

    private var baseQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
    }

    func readAPIKey() -> String? {
        var query = baseQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        guard status == errSecSuccess, let data = item as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    func saveAPIKey(_ key: String) throws {
        let trimmed = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = trimmed.data(using: .utf8) else { return }
        // Try update first, then add.
        let attributes: [String: Any] = [kSecValueData as String: data]
        let updateStatus = SecItemUpdate(baseQuery as CFDictionary, attributes as CFDictionary)
        if updateStatus == errSecSuccess { return }
        if updateStatus != errSecItemNotFound {
            throw KeychainError.unexpectedStatus(updateStatus)
        }
        var addQuery = baseQuery
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        addQuery[kSecAttrLabel as String] = "\(AppInfo.name) API Key"
        let addStatus = SecItemAdd(addQuery as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError.unexpectedStatus(addStatus) }
    }

    func deleteAPIKey() throws {
        let status = SecItemDelete(baseQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError.unexpectedStatus(status)
        }
    }

    var hasAPIKey: Bool { readAPIKey()?.isEmpty == false }
}

/// The API key has exactly one home: the Keychain item above.
enum APIKeyProvider {
    enum Source { case keychain, none }

    static func resolve() -> (key: String?, source: Source) {
        if let key = KeychainService.shared.readAPIKey(), !key.isEmpty {
            return (key, .keychain)
        }
        return (nil, .none)
    }

    /// "sk-proj…abcd" style masked display; never reveals the middle of the key.
    static func masked(_ key: String) -> String {
        guard key.count > 12 else { return String(repeating: "•", count: key.count) }
        let prefix = key.prefix(7)
        let suffix = key.suffix(4)
        return "\(prefix)••••••••••••\(suffix)"
    }
}
