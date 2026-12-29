import Foundation
import Security

enum CredentialField: String, CaseIterable { case username, password, token, transferQueue, restoreKey }
struct SourceCredentials {
    var username = ""
    var password = ""
    var token = ""
}
final class CredentialStore: @unchecked Sendable {
    private let service = "moe.tarsin.localviewer.network.v1"
    private func query(_ id: UUID, _ field: CredentialField) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
         kSecAttrAccount as String: id.uuidString + ":" + field.rawValue]
    }
    func read(_ id: UUID, _ field: CredentialField) throws -> String {
        var request = query(id, field); request[kSecReturnData as String] = true; request[kSecMatchLimit as String] = kSecMatchLimitOne
        var value: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &value)
        if status == errSecItemNotFound { return "" }
        guard status == errSecSuccess, let data = value as? Data, let text = String(data: data, encoding: .utf8) else { throw NetworkFailure.authentication }
        return text
    }
    func write(_ value: String, id: UUID, field: CredentialField) throws {
        let request = query(id, field)
        if value.isEmpty {
            let status = SecItemDelete(request as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else { throw NetworkFailure.authentication }; return
        }
        let attributes: [String: Any] = [kSecValueData as String: Data(value.utf8),
                                       kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        let updated = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if updated == errSecItemNotFound {
            var entry = request; attributes.forEach { entry[$0.key] = $0.value }
            guard SecItemAdd(entry as CFDictionary, nil) == errSecSuccess else { throw NetworkFailure.authentication }
        } else if updated != errSecSuccess { throw NetworkFailure.authentication }
    }
    func load(_ id: UUID) throws -> SourceCredentials {
        try SourceCredentials(username: read(id, .username), password: read(id, .password), token: read(id, .token))
    }
    func save(_ value: SourceCredentials, id: UUID) throws {
        let old = try load(id)
        do {
            try write(value.username, id: id, field: .username); try write(value.password, id: id, field: .password); try write(value.token, id: id, field: .token)
        } catch {
            try? write(old.username, id: id, field: .username); try? write(old.password, id: id, field: .password); try? write(old.token, id: id, field: .token)
            throw error
        }
    }
    func remove(_ id: UUID) throws {
        try save(SourceCredentials(), id: id)
        try write("", id: id, field: .transferQueue)
    }
}
