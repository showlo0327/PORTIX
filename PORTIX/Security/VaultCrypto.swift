import CommonCrypto
import CryptoKit
import Foundation
import Security

enum VaultCryptoError: Error, Equatable, LocalizedError {
    case invalidParameters(String)
    case randomGenerationFailed(OSStatus)
    case keyDerivationFailed(Int32)
    case encryptionFailed
    case authenticationFailed
    case invalidSealedBox
    case unsupportedFormatVersion(Int)
    case invalidKey

    var errorDescription: String? {
        switch self {
        case .invalidParameters(let message):
            return "密码库加密参数无效：\(message)"
        case .randomGenerationFailed:
            return "无法生成密码库安全随机数"
        case .keyDerivationFailed:
            return "无法从主密码派生密码库密钥"
        case .encryptionFailed:
            return "无法加密密码库数据"
        case .authenticationFailed:
            return "密码库认证失败，主密码错误或密文已损坏"
        case .invalidSealedBox:
            return "密码库密文格式无效"
        case .unsupportedFormatVersion(let version):
            return "不支持密码库格式版本 \(version)"
        case .invalidKey:
            return "密码库密钥长度无效"
        }
    }
}

struct VaultSealedBox: Equatable, Sendable {
    var nonce: Data
    var ciphertext: Data
    var tag: Data
}

struct VaultKeyWrapContext: Equatable, Sendable {
    var formatVersion: Int
    var kdfAlgorithm: String
    var kdfIterations: Int
    var salt: Data
    var keyVersion: Int
}

struct SSHCredentialAADContext: Equatable, Sendable {
    var formatVersion: Int
    var credentialID: UUID
    var sshHostID: UUID
    var keyVersion: Int
}

enum VaultCrypto {
    static let currentFormatVersion = 1
    static let pbkdf2HMACSHA256 = "PBKDF2-HMAC-SHA256"
    static let defaultPBKDF2Iterations = 600_000
    static let minimumPBKDF2Iterations = 100_000
    static let maximumPBKDF2Iterations = 5_000_000

    static let saltByteCount = 32
    static let keyByteCount = 32
    static let nonceByteCount = 12
    static let tagByteCount = 16

    static func generateSalt() throws -> Data {
        try randomBytes(count: saltByteCount)
    }

    static func generateDEK() throws -> SymmetricKey {
        var bytes = try randomBytes(count: keyByteCount)
        defer { bytes.resetBytes(in: 0..<bytes.count) }
        return SymmetricKey(data: bytes)
    }

    static func keysAreEqual(
        _ lhs: SymmetricKey,
        _ rhs: SymmetricKey
    ) -> Bool {
        var left = lhs.withUnsafeBytes { Data($0) }
        var right = rhs.withUnsafeBytes { Data($0) }
        defer {
            left.resetBytes(in: 0..<left.count)
            right.resetBytes(in: 0..<right.count)
        }
        guard left.count == right.count else { return false }

        var difference: UInt8 = 0
        for index in left.indices {
            difference |= left[index] ^ right[index]
        }
        return difference == 0
    }

    static func deriveKEK(
        masterPassword: String,
        salt: Data,
        iterations: Int
    ) throws -> SymmetricKey {
        var passwordBytes = Data(masterPassword.utf8)
        defer { passwordBytes.resetBytes(in: 0..<passwordBytes.count) }
        return try deriveKEK(
            masterPassword: passwordBytes,
            salt: salt,
            iterations: iterations
        )
    }

    static func deriveKEK(
        masterPassword: Data,
        salt: Data,
        iterations: Int
    ) throws -> SymmetricKey {
        try validateKDFParameters(salt: salt, iterations: iterations)
        guard !masterPassword.isEmpty else {
            throw VaultCryptoError.invalidParameters("主密码不能为空")
        }
        var keyBytes = try deriveKeyBytes(
            masterPassword: masterPassword,
            salt: salt,
            iterations: iterations
        )
        defer { keyBytes.resetBytes(in: 0..<keyBytes.count) }
        return SymmetricKey(data: keyBytes)
    }

    static func validateKDFParameters(salt: Data, iterations: Int) throws {
        guard salt.count == saltByteCount else {
            throw VaultCryptoError.invalidParameters(
                "PBKDF2 Salt 必须为 \(saltByteCount) 字节"
            )
        }
        guard (minimumPBKDF2Iterations...maximumPBKDF2Iterations).contains(iterations) else {
            throw VaultCryptoError.invalidParameters(
                "PBKDF2 迭代次数必须在 \(minimumPBKDF2Iterations) 至 \(maximumPBKDF2Iterations) 之间"
            )
        }
    }

    private static func deriveKeyBytes(
        masterPassword: Data,
        salt: Data,
        iterations: Int
    ) throws -> Data {
        guard !masterPassword.isEmpty, !salt.isEmpty else {
            throw VaultCryptoError.invalidParameters("PBKDF2 输入不能为空")
        }
        guard iterations > 0, iterations <= Int(UInt32.max) else {
            throw VaultCryptoError.invalidParameters("PBKDF2 迭代次数无效")
        }

        var derived = [UInt8](repeating: 0, count: keyByteCount)
        let status = masterPassword.withUnsafeBytes { passwordBytes in
            salt.withUnsafeBytes { saltBytes in
                CCKeyDerivationPBKDF(
                    CCPBKDFAlgorithm(kCCPBKDF2),
                    passwordBytes.bindMemory(to: Int8.self).baseAddress,
                    masterPassword.count,
                    saltBytes.bindMemory(to: UInt8.self).baseAddress,
                    salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                    UInt32(iterations),
                    &derived,
                    derived.count
                )
            }
        }
        guard status == kCCSuccess else {
            derived.resetBytes(in: 0..<derived.count)
            throw VaultCryptoError.keyDerivationFailed(status)
        }
        let result = Data(derived)
        derived.resetBytes(in: 0..<derived.count)
        return result
    }

    static func wrapDEK(
        _ dek: SymmetricKey,
        usingKEK kek: SymmetricKey,
        context: VaultKeyWrapContext
    ) throws -> VaultSealedBox {
        try validateKey(dek)
        try validateKey(kek)
        try validateKeyWrapContext(context)
        var plaintext = dek.withUnsafeBytes { Data($0) }
        defer { plaintext.resetBytes(in: 0..<plaintext.count) }
        return try seal(
            plaintext,
            using: kek,
            authenticatedData: keyWrapAAD(context)
        )
    }

    static func unwrapDEK(
        from sealedBox: VaultSealedBox,
        usingKEK kek: SymmetricKey,
        context: VaultKeyWrapContext
    ) throws -> SymmetricKey {
        try validateKey(kek)
        try validateKeyWrapContext(context)
        var plaintext = try open(
            sealedBox,
            using: kek,
            authenticatedData: keyWrapAAD(context)
        )
        defer { plaintext.resetBytes(in: 0..<plaintext.count) }
        guard plaintext.count == keyByteCount else {
            throw VaultCryptoError.invalidKey
        }
        return SymmetricKey(data: plaintext)
    }

    static func encryptSSHPassword(
        _ password: String,
        usingDEK dek: SymmetricKey,
        context: SSHCredentialAADContext
    ) throws -> VaultSealedBox {
        try validateKey(dek)
        try validateCredentialContext(context)
        var plaintext = Data(password.utf8)
        defer { plaintext.resetBytes(in: 0..<plaintext.count) }
        return try seal(
            plaintext,
            using: dek,
            authenticatedData: sshCredentialAAD(context)
        )
    }

    static func decryptSSHPassword(
        from sealedBox: VaultSealedBox,
        usingDEK dek: SymmetricKey,
        context: SSHCredentialAADContext
    ) throws -> String {
        try validateKey(dek)
        try validateCredentialContext(context)
        var plaintext = try open(
            sealedBox,
            using: dek,
            authenticatedData: sshCredentialAAD(context)
        )
        defer { plaintext.resetBytes(in: 0..<plaintext.count) }
        guard let password = String(data: plaintext, encoding: .utf8) else {
            throw VaultCryptoError.invalidSealedBox
        }
        return password
    }

    private static func randomBytes(count: Int) throws -> Data {
        guard count > 0 else {
            throw VaultCryptoError.invalidParameters("随机字节数量必须大于 0")
        }
        var data = Data(count: count)
        let status = data.withUnsafeMutableBytes { buffer in
            SecRandomCopyBytes(kSecRandomDefault, count, buffer.baseAddress!)
        }
        guard status == errSecSuccess else {
            throw VaultCryptoError.randomGenerationFailed(status)
        }
        return data
    }

    private static func validateKey(_ key: SymmetricKey) throws {
        let byteCount = key.withUnsafeBytes { $0.count }
        guard byteCount == keyByteCount else {
            throw VaultCryptoError.invalidKey
        }
    }

    private static func validateKeyWrapContext(
        _ context: VaultKeyWrapContext
    ) throws {
        guard context.formatVersion == currentFormatVersion else {
            throw VaultCryptoError.unsupportedFormatVersion(context.formatVersion)
        }
        guard context.kdfAlgorithm == pbkdf2HMACSHA256 else {
            throw VaultCryptoError.invalidParameters(
                "不支持的 KDF 算法：\(context.kdfAlgorithm)"
            )
        }
        try validateKDFParameters(
            salt: context.salt,
            iterations: context.kdfIterations
        )
        guard context.keyVersion > 0 else {
            throw VaultCryptoError.invalidParameters("密钥版本必须大于 0")
        }
    }

    private static func validateCredentialContext(
        _ context: SSHCredentialAADContext
    ) throws {
        guard context.formatVersion == currentFormatVersion else {
            throw VaultCryptoError.unsupportedFormatVersion(context.formatVersion)
        }
        guard context.keyVersion > 0 else {
            throw VaultCryptoError.invalidParameters("密钥版本必须大于 0")
        }
    }

    private static func seal(
        _ plaintext: Data,
        using key: SymmetricKey,
        authenticatedData: Data
    ) throws -> VaultSealedBox {
        do {
            let box = try AES.GCM.seal(
                plaintext,
                using: key,
                authenticating: authenticatedData
            )
            let nonce = box.nonce.withUnsafeBytes { Data($0) }
            return VaultSealedBox(
                nonce: nonce,
                ciphertext: box.ciphertext,
                tag: box.tag
            )
        } catch {
            throw VaultCryptoError.encryptionFailed
        }
    }

    private static func open(
        _ sealedBox: VaultSealedBox,
        using key: SymmetricKey,
        authenticatedData: Data
    ) throws -> Data {
        guard sealedBox.nonce.count == nonceByteCount,
              sealedBox.tag.count == tagByteCount else {
            throw VaultCryptoError.invalidSealedBox
        }
        do {
            let nonce = try AES.GCM.Nonce(data: sealedBox.nonce)
            let box = try AES.GCM.SealedBox(
                nonce: nonce,
                ciphertext: sealedBox.ciphertext,
                tag: sealedBox.tag
            )
            return try AES.GCM.open(
                box,
                using: key,
                authenticating: authenticatedData
            )
        } catch {
            throw VaultCryptoError.authenticationFailed
        }
    }

    /// Stable binary AAD:
    /// "PORTIX-VAULT-KEY-WRAP" + NUL
    /// + UInt32BE(formatVersion)
    /// + UInt16BE(kdfAlgorithm UTF-8 length) + kdfAlgorithm bytes
    /// + UInt32BE(kdfIterations)
    /// + UInt16BE(salt length) + salt bytes
    /// + UInt32BE(keyVersion)
    static func keyWrapAAD(_ context: VaultKeyWrapContext) -> Data {
        let algorithm = Data(context.kdfAlgorithm.utf8)
        var aad = domainPrefix("PORTIX-VAULT-KEY-WRAP")
        aad.appendUInt32BE(UInt32(clamping: context.formatVersion))
        aad.appendLengthPrefixed(algorithm)
        aad.appendUInt32BE(UInt32(clamping: context.kdfIterations))
        aad.appendLengthPrefixed(context.salt)
        aad.appendUInt32BE(UInt32(clamping: context.keyVersion))
        return aad
    }

    /// Stable binary AAD:
    /// "PORTIX-SSH-CREDENTIAL" + NUL
    /// + UInt32BE(formatVersion)
    /// + UInt16BE(36) + canonical uppercase credential UUID ASCII
    /// + UInt16BE(36) + canonical uppercase SSH host UUID ASCII
    /// + UInt32BE(keyVersion)
    static func sshCredentialAAD(_ context: SSHCredentialAADContext) -> Data {
        var aad = domainPrefix("PORTIX-SSH-CREDENTIAL")
        aad.appendUInt32BE(UInt32(clamping: context.formatVersion))
        aad.appendLengthPrefixed(Data(context.credentialID.uuidString.uppercased().utf8))
        aad.appendLengthPrefixed(Data(context.sshHostID.uuidString.uppercased().utf8))
        aad.appendUInt32BE(UInt32(clamping: context.keyVersion))
        return aad
    }

    private static func domainPrefix(_ value: String) -> Data {
        var result = Data(value.utf8)
        result.append(0)
        return result
    }
}

private extension Data {
    mutating func appendUInt32BE(_ value: UInt32) {
        var bigEndian = value.bigEndian
        Swift.withUnsafeBytes(of: &bigEndian) { bytes in
            append(contentsOf: bytes)
        }
    }

    mutating func appendLengthPrefixed(_ value: Data) {
        precondition(value.count <= Int(UInt16.max))
        var length = UInt16(value.count).bigEndian
        Swift.withUnsafeBytes(of: &length) { bytes in
            append(contentsOf: bytes)
        }
        append(value)
    }
}
