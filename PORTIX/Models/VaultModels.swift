import Foundation

struct VaultMetadataRecord: Equatable, Hashable {
    let id: Int64
    var formatVersion: Int
    var kdfAlgorithm: String
    var kdfIterations: Int
    var salt: Data
    var keyVersion: Int
    var wrappedKeyNonce: Data
    var wrappedKeyCiphertext: Data
    var wrappedKeyTag: Data
    let createdAt: Date
    var updatedAt: Date

    init(
        id: Int64 = 1,
        formatVersion: Int,
        kdfAlgorithm: String,
        kdfIterations: Int,
        salt: Data,
        keyVersion: Int,
        wrappedKeyNonce: Data,
        wrappedKeyCiphertext: Data,
        wrappedKeyTag: Data,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.formatVersion = formatVersion
        self.kdfAlgorithm = kdfAlgorithm
        self.kdfIterations = kdfIterations
        self.salt = salt
        self.keyVersion = keyVersion
        self.wrappedKeyNonce = wrappedKeyNonce
        self.wrappedKeyCiphertext = wrappedKeyCiphertext
        self.wrappedKeyTag = wrappedKeyTag
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

struct SSHCredentialRecord: Equatable, Hashable {
    let id: UUID
    let sshHostID: UUID
    var formatVersion: Int
    var keyVersion: Int
    var nonce: Data
    var ciphertext: Data
    var tag: Data
    let createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        sshHostID: UUID,
        formatVersion: Int,
        keyVersion: Int,
        nonce: Data,
        ciphertext: Data,
        tag: Data,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.sshHostID = sshHostID
        self.formatVersion = formatVersion
        self.keyVersion = keyVersion
        self.nonce = nonce
        self.ciphertext = ciphertext
        self.tag = tag
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}
