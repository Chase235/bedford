import Foundation
import Security

public struct KeychainError: Error, Sendable, Equatable {
    public let status: Int32
}

public struct KeychainTokenStore: TokenStore {
    private let service: String
    private let legacyService: String?
    private let account = "token"

    /// A token saved under `legacyService` is moved to `service` the first time it is read.
    public init(service: String = "app.bedford.lichess", legacyService: String? = "app.bedford") {
        self.service = service
        self.legacyService = legacyService
    }

    private func key(_ service: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }

    public func load() async throws -> String? {
        if let token = try read(service) { return token }
        guard let legacyService, let old = try read(legacyService) else { return nil }
        try await save(old)
        SecItemDelete(key(legacyService) as CFDictionary)
        return old
    }

    private func read(_ service: String) throws -> String? {
        var query = key(service)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else { throw KeychainError(status: status) }
        return String(data: data, encoding: .utf8)
    }

    public func save(_ token: String) async throws {
        let data = Data(token.utf8)
        let update = SecItemUpdate(key(service) as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if update == errSecSuccess { return }
        // An item this build may not change, left by a build signed another way, is replaced so it cannot block a sign-in.
        if update != errSecItemNotFound { SecItemDelete(key(service) as CFDictionary) }
        var add = key(service)
        add[kSecValueData as String] = data
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        let status = SecItemAdd(add as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    public func delete() async throws {
        let status = SecItemDelete(key(service) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
