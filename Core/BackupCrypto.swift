import Foundation
#if canImport(CryptoKit) && canImport(CommonCrypto)
import CryptoKit
import CommonCrypto
#elseif canImport(CBackupCrypto)
import CBackupCrypto
#endif

enum BackupFailure: String, Error { case invalid, tooLarge, password, authentication, unsupported, conflict, rollback }

enum BackupCrypto {
    static let rounds = 600_000
    static func digest(_ data: Data) throws -> Data {
        #if canImport(CryptoKit) && canImport(CommonCrypto)
        return Data(SHA256.hash(data: data))
        #elseif canImport(CBackupCrypto)
        var output = [UInt8](repeating: 0, count: 32)
        let status = data.withUnsafeBytes { lv_sha256($0.baseAddress?.assumingMemoryBound(to: UInt8.self), $0.count, &output) }
        guard status == 1 else { throw BackupFailure.authentication }; return Data(output)
        #else
        throw BackupFailure.unsupported
        #endif
    }
    static func checkPassword(_ password: String) throws {
        guard (12...1024).contains(password.utf8.count), !password.contains("\0"),
              password.contains(where: { !$0.isWhitespace }), Set(password).count >= 4 else { throw BackupFailure.password }
    }
    static func random(_ count: Int) throws -> Data {
        guard count > 0, count <= 1024 else { throw BackupFailure.invalid }
        #if canImport(CryptoKit) && canImport(CommonCrypto)
        var generator = SystemRandomNumberGenerator()
        return Data((0..<count).map { _ in UInt8.random(in: .min ... .max, using: &generator) })
        #elseif canImport(CBackupCrypto)
        var bytes = [UInt8](repeating: 0, count: count)
        guard lv_random(&bytes, Int32(count)) == 1 else { throw BackupFailure.authentication }
        return Data(bytes)
        #else
        throw BackupFailure.unsupported
        #endif
    }
    static func derive(_ password: String, salt: Data, rounds: Int = rounds) throws -> Data {
        try checkPassword(password)
        guard salt.count == 16, rounds == Self.rounds else { throw BackupFailure.invalid }
        let bytes = Array(password.utf8)
        var key = [UInt8](repeating: 0, count: 32)
        #if canImport(CryptoKit) && canImport(CommonCrypto)
        let status = bytes.withUnsafeBytes { pass in salt.withUnsafeBytes { salt in
            CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), pass.baseAddress?.assumingMemoryBound(to: Int8.self), bytes.count,
                salt.baseAddress?.assumingMemoryBound(to: UInt8.self), salt.count, CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), UInt32(rounds), &key, 32)
        } }
        guard status == kCCSuccess else { throw BackupFailure.authentication }
        #elseif canImport(CBackupCrypto)
        let status = salt.withUnsafeBytes { salt in
            lv_pbkdf2(bytes, Int32(bytes.count), salt.baseAddress?.assumingMemoryBound(to: UInt8.self), Int32(salt.count), Int32(rounds), &key)
        }
        guard status == 1 else { throw BackupFailure.authentication }
        #else
        throw BackupFailure.unsupported
        #endif
        return Data(key)
    }
    // Combined representation: 12-byte nonce, ciphertext, 16-byte authentication tag.
    static func seal(_ data: Data, key: Data, aad: Data) throws -> Data {
        guard key.count == 32, data.count <= BackupArchive.maximumBytes else { throw BackupFailure.invalid }
        #if canImport(CryptoKit) && canImport(CommonCrypto)
        guard let combined = try AES.GCM.seal(data, using: SymmetricKey(data: key), authenticating: aad).combined else { throw BackupFailure.authentication }
        return combined
        #elseif canImport(CBackupCrypto)
        let nonce = try random(12)
        var tag = [UInt8](repeating: 0, count: 16), output = [UInt8](repeating: 0, count: max(1, data.count))
        let status = key.withUnsafeBytes { key in nonce.withUnsafeBytes { nonce in aad.withUnsafeBytes { aad in data.withUnsafeBytes { input in
            lv_gcm(1, key.baseAddress?.assumingMemoryBound(to: UInt8.self), nonce.baseAddress?.assumingMemoryBound(to: UInt8.self),
                aad.baseAddress?.assumingMemoryBound(to: UInt8.self), Int32(aad.count), input.baseAddress?.assumingMemoryBound(to: UInt8.self), Int32(input.count), &output, &tag)
        } } } }
        guard status == 1 else { throw BackupFailure.authentication }
        return nonce + Data(output.prefix(data.count)) + Data(tag)
        #else
        throw BackupFailure.unsupported
        #endif
    }
    static func open(_ combined: Data, key: Data, aad: Data) throws -> Data {
        guard key.count == 32, combined.count >= 28, combined.count <= BackupArchive.maximumBytes + 28 else { throw BackupFailure.invalid }
        #if canImport(CryptoKit) && canImport(CommonCrypto)
        do { return try AES.GCM.open(AES.GCM.SealedBox(combined: combined), using: SymmetricKey(data: key), authenticating: aad) }
        catch { throw BackupFailure.authentication }
        #elseif canImport(CBackupCrypto)
        let nonce = Data(combined.prefix(12)), input = Data(combined.dropFirst(12).dropLast(16))
        var tag = Array(combined.suffix(16)), output = [UInt8](repeating: 0, count: max(1, input.count))
        let status = key.withUnsafeBytes { key in nonce.withUnsafeBytes { nonce in aad.withUnsafeBytes { aad in input.withUnsafeBytes { input in
            lv_gcm(0, key.baseAddress?.assumingMemoryBound(to: UInt8.self), nonce.baseAddress?.assumingMemoryBound(to: UInt8.self),
                aad.baseAddress?.assumingMemoryBound(to: UInt8.self), Int32(aad.count), input.baseAddress?.assumingMemoryBound(to: UInt8.self), Int32(input.count), &output, &tag)
        } } } }
        guard status == 1 else { throw BackupFailure.authentication }
        return Data(output.prefix(input.count))
        #else
        throw BackupFailure.unsupported
        #endif
    }
}
