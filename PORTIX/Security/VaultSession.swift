import Combine
import CryptoKit
import Foundation

enum VaultSessionState: Equatable {
    case loading
    case setupRequired
    case initializing
    case locked
    case unlocking
    case unlocked
    case error
}

enum VaultSessionError: Error, Equatable, LocalizedError {
    case locked
    case emptySSHPassword
    case sshHostNotFound

    var errorDescription: String? {
        switch self {
        case .locked:
            return "密码库尚未解锁"
        case .emptySSHPassword:
            return "SSH 密码不能为空"
        case .sshHostNotFound:
            return "SSH 主机不存在"
        }
    }
}

@MainActor
final class VaultSession: ObservableObject {
    static let minimumMasterPasswordLength = 8

    @Published private(set) var state: VaultSessionState = .loading
    @Published private(set) var errorMessage: String?

    let database: Database

    private var dek: SymmetricKey?
    private var activeFormatVersion: Int?
    private var activeKeyVersion: Int?

    init(database: Database) {
        self.database = database
    }

    var isUnlocked: Bool {
        state == .unlocked && dek != nil
    }

    var isProcessing: Bool {
        switch state {
        case .loading, .initializing, .unlocking:
            return true
        case .setupRequired, .locked, .unlocked, .error:
            return false
        }
    }

    func prepare() {
        guard state == .loading || state == .error else { return }
        state = .loading
        errorMessage = nil
        dek = nil
        activeFormatVersion = nil
        activeKeyVersion = nil

        do {
            let metadata = try database.loadVaultMetadata()
            state = metadata == nil ? .setupRequired : .locked
        } catch {
            state = .error
            errorMessage = "无法读取本地密码库信息，请确认数据文件可访问后重试。"
        }
    }

    @discardableResult
    func createVault(
        masterPassword: String,
        confirmation: String
    ) -> Bool {
        guard state == .setupRequired else {
            errorMessage = "当前状态不能初始化密码库。"
            return false
        }
        guard masterPassword.count >= Self.minimumMasterPasswordLength else {
            errorMessage = "主密码至少需要 \(Self.minimumMasterPasswordLength) 个字符。"
            return false
        }
        guard masterPassword == confirmation else {
            errorMessage = "两次输入的主密码不一致。"
            return false
        }

        errorMessage = nil
        state = .initializing
        dek = nil
        activeFormatVersion = nil
        activeKeyVersion = nil

        var generatedDEK: SymmetricKey?
        defer {
            generatedDEK = nil
        }

        do {
            guard try database.loadVaultMetadata() == nil else {
                state = .locked
                errorMessage = "密码库已经初始化，请使用主密码解锁。"
                return false
            }

            let salt = try VaultCrypto.generateSalt()
            let dek = try VaultCrypto.generateDEK()
            let kek = try VaultCrypto.deriveKEK(
                masterPassword: masterPassword,
                salt: salt,
                iterations: VaultCrypto.defaultPBKDF2Iterations
            )
            generatedDEK = dek

            let keyVersion = 1
            let context = VaultKeyWrapContext(
                formatVersion: VaultCrypto.currentFormatVersion,
                kdfAlgorithm: VaultCrypto.pbkdf2HMACSHA256,
                kdfIterations: VaultCrypto.defaultPBKDF2Iterations,
                salt: salt,
                keyVersion: keyVersion
            )
            let wrapped = try VaultCrypto.wrapDEK(
                dek,
                usingKEK: kek,
                context: context
            )
            let now = Date()
            let metadata = VaultMetadataRecord(
                formatVersion: VaultCrypto.currentFormatVersion,
                kdfAlgorithm: VaultCrypto.pbkdf2HMACSHA256,
                kdfIterations: VaultCrypto.defaultPBKDF2Iterations,
                salt: salt,
                keyVersion: keyVersion,
                wrappedKeyNonce: wrapped.nonce,
                wrappedKeyCiphertext: wrapped.ciphertext,
                wrappedKeyTag: wrapped.tag,
                createdAt: now,
                updatedAt: now
            )

            // Persist first. The session holds no usable DEK if this fails.
            try database.createVaultMetadata(metadata)
            self.dek = generatedDEK
            activeFormatVersion = metadata.formatVersion
            activeKeyVersion = metadata.keyVersion
            state = .unlocked
            errorMessage = nil
            return true
        } catch {
            self.dek = nil
            activeFormatVersion = nil
            activeKeyVersion = nil
            errorMessage = "无法初始化密码库，当前仍处于锁定状态，请稍后重试。"

            do {
                state = try database.loadVaultMetadata() == nil
                    ? .setupRequired
                    : .locked
                if state == .locked {
                    errorMessage = "密码库已经存在，请使用主密码解锁。"
                }
            } catch {
                state = .error
                errorMessage = "无法读取本地密码库信息，请确认数据文件可访问后重试。"
            }
            return false
        }
    }

    @discardableResult
    func unlock(masterPassword: String) -> Bool {
        guard state == .locked else {
            errorMessage = "当前状态不能解锁密码库。"
            return false
        }
        guard !masterPassword.isEmpty else {
            errorMessage = "请输入 PORTIX 主密码。"
            return false
        }

        errorMessage = nil
        dek = nil
        activeFormatVersion = nil
        activeKeyVersion = nil

        let metadata: VaultMetadataRecord
        do {
            guard let loaded = try database.loadVaultMetadata() else {
                state = .error
                errorMessage = "密码库元数据不存在，无法解锁。"
                return false
            }
            metadata = loaded
        } catch {
            state = .error
            errorMessage = "无法读取本地密码库信息，请确认数据文件可访问后重试。"
            return false
        }

        guard metadata.formatVersion == VaultCrypto.currentFormatVersion,
              metadata.kdfAlgorithm == VaultCrypto.pbkdf2HMACSHA256,
              metadata.keyVersion > 0 else {
            state = .locked
            errorMessage = "密码库格式或加密参数不受支持，或数据已经损坏。"
            return false
        }

        state = .unlocking
        var unwrappedDEK: SymmetricKey?
        defer {
            unwrappedDEK = nil
        }

        do {
            try VaultCrypto.validateKDFParameters(
                salt: metadata.salt,
                iterations: metadata.kdfIterations
            )
            let kek = try VaultCrypto.deriveKEK(
                masterPassword: masterPassword,
                salt: metadata.salt,
                iterations: metadata.kdfIterations
            )
            let context = VaultKeyWrapContext(
                formatVersion: metadata.formatVersion,
                kdfAlgorithm: metadata.kdfAlgorithm,
                kdfIterations: metadata.kdfIterations,
                salt: metadata.salt,
                keyVersion: metadata.keyVersion
            )
            let unwrapped = try VaultCrypto.unwrapDEK(
                from: VaultSealedBox(
                    nonce: metadata.wrappedKeyNonce,
                    ciphertext: metadata.wrappedKeyCiphertext,
                    tag: metadata.wrappedKeyTag
                ),
                usingKEK: kek,
                context: context
            )
            unwrappedDEK = unwrapped
            self.dek = unwrappedDEK
            activeFormatVersion = metadata.formatVersion
            activeKeyVersion = metadata.keyVersion
            state = .unlocked
            errorMessage = nil
            return true
        } catch {
            self.dek = nil
            activeFormatVersion = nil
            activeKeyVersion = nil
            state = .locked
            errorMessage = "主密码不正确，或密码库数据已经损坏。"
            return false
        }
    }

    func lock() {
        dek = nil
        activeFormatVersion = nil
        activeKeyVersion = nil
        errorMessage = nil
        if state == .unlocked || state == .unlocking || state == .initializing {
            state = .locked
        }
    }

    func encryptSSHCredential(
        password: String,
        credentialID: UUID = UUID(),
        sshHostID: UUID
    ) throws -> SSHCredentialRecord {
        guard state == .unlocked,
              let dek,
              let activeFormatVersion,
              let activeKeyVersion else {
            throw VaultSessionError.locked
        }
        let context = SSHCredentialAADContext(
            formatVersion: activeFormatVersion,
            credentialID: credentialID,
            sshHostID: sshHostID,
            keyVersion: activeKeyVersion
        )
        let sealed = try VaultCrypto.encryptSSHPassword(
            password,
            usingDEK: dek,
            context: context
        )
        let now = Date()
        return SSHCredentialRecord(
            id: credentialID,
            sshHostID: sshHostID,
            formatVersion: activeFormatVersion,
            keyVersion: activeKeyVersion,
            nonce: sealed.nonce,
            ciphertext: sealed.ciphertext,
            tag: sealed.tag,
            createdAt: now,
            updatedAt: now
        )
    }

    func decryptSSHCredential(_ credential: SSHCredentialRecord) throws -> String {
        guard state == .unlocked,
              let dek,
              let activeFormatVersion,
              let activeKeyVersion else {
            throw VaultSessionError.locked
        }
        guard credential.formatVersion == activeFormatVersion,
              credential.keyVersion == activeKeyVersion else {
            throw VaultCryptoError.authenticationFailed
        }
        let context = SSHCredentialAADContext(
            formatVersion: activeFormatVersion,
            credentialID: credential.id,
            sshHostID: credential.sshHostID,
            keyVersion: activeKeyVersion
        )
        return try VaultCrypto.decryptSSHPassword(
            from: VaultSealedBox(
                nonce: credential.nonce,
                ciphertext: credential.ciphertext,
                tag: credential.tag
            ),
            usingDEK: dek,
            context: context
        )
    }

    func decryptSSHCredential(for hostID: UUID) throws -> String? {
        try requireUnlocked()
        guard let credential = try database.loadSSHCredential(sshHostID: hostID) else {
            return nil
        }
        return try decryptSSHCredential(credential)
    }

    func hasSSHCredential(for hostID: UUID) throws -> Bool {
        try requireUnlocked()
        return try database.loadSSHCredential(sshHostID: hostID) != nil
    }

    func saveSSHCredential(
        password: String,
        for hostID: UUID
    ) throws {
        try requireUnlocked()
        guard !password.isEmpty else {
            throw VaultSessionError.emptySSHPassword
        }
        guard try database.loadSSHHost(id: hostID) != nil else {
            throw VaultSessionError.sshHostNotFound
        }

        let existingCredential = try database.loadSSHCredential(sshHostID: hostID)
        let credentialID = existingCredential?.id ?? UUID()
        let encrypted = try encryptSSHCredential(
            password: password,
            credentialID: credentialID,
            sshHostID: hostID
        )
        try database.saveSSHCredential(encrypted)
    }

    func deleteSSHCredential(for hostID: UUID) throws {
        try requireUnlocked()
        do {
            try database.deleteSSHCredential(sshHostID: hostID)
        } catch let error as DatabaseError {
            if case .notFound = error {
                return
            }
            throw error
        }
    }

    private func requireUnlocked() throws {
        guard state == .unlocked,
              dek != nil,
              activeFormatVersion != nil,
              activeKeyVersion != nil else {
            throw VaultSessionError.locked
        }
    }
}
