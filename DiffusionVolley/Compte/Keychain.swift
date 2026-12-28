import Foundation
import Security

/// Un élément secret, gardé sur cet appareil seulement.
struct Keychain {
    static let session = Keychain(account: "base44")
    static let channels = Keychain(account: "chaines")

    let account: String

    private var query: [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "diffusion-volley", kSecAttrAccount: account]
    }

    func read() -> Data? {
        var result: CFTypeRef?
        let request = query.merging([kSecReturnData: true, kSecMatchLimit: kSecMatchLimitOne]) { $1 }
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    func write(_ data: Data) {
        delete()
        let item = query.merging([
            kSecValueData: data,
            kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
        ]) { $1 }
        SecItemAdd(item as CFDictionary, nil)
    }

    func delete() { SecItemDelete(query as CFDictionary) }
}
