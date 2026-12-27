import Foundation
import Security

/// Roadmap AP-4.7 – what the "Weiterschauen" widget shows. The app writes the first few entries
/// into one keychain item of a shared access group (every App Store profile allows the team's
/// groups, so no App Group has to be registered); the widget reads it. Pictures are loaded by the widget.
struct ContinueShareItem: Codable, Hashable {
    let key: String          // PlayItem key – the link "couchpotato://continue/<key>"
    let title: String
    let subtitle: String?
    let image: String?
    let fraction: Double
}

enum ContinueShare {
    private static let account = "continue.v1"
    private static var group: String? {
        (Bundle.main.object(forInfoDictionaryKey: "CPKeychainGroup") as? String).flatMap { $0.isEmpty || $0.hasPrefix("$(") ? nil : $0 }
    }

    private static func query() -> [String: Any] {
        var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: "de.koeven.couchpotato.widget",
                                kSecAttrAccount as String: account]
        if let group { q[kSecAttrAccessGroup as String] = group }
        return q
    }

    static func write(_ items: [ContinueShareItem]) {
        guard let data = try? JSONEncoder().encode(Array(items.prefix(4))) else { return }
        let q = query()
        let attrs: [String: Any] = [kSecValueData as String: data, kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock]
        if SecItemUpdate(q as CFDictionary, attrs as CFDictionary) == errSecItemNotFound {
            SecItemAdd(q.merging(attrs) { a, _ in a } as CFDictionary, nil)
        }
    }

    static func read() -> [ContinueShareItem] {
        var q = query()
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return [] }
        return (try? JSONDecoder().decode([ContinueShareItem].self, from: data)) ?? []
    }
}
