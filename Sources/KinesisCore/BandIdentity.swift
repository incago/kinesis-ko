import CryptoKit
import Foundation
import Security

/// The identity kinesis uses to prove band ownership on an enrolled band.
/// The private key signs the host `EnableTrust` proof. The optional band key
/// is the band's own identity public key from a recovered record; when it is
/// present, the band's `EnableTrustEC` proof is verified before it is
/// acknowledged.
public struct BandEnrollmentIdentity: Sendable {
    public let privateKey: P256.Signing.PrivateKey
    public let bandPublicKey: P256.Signing.PublicKey?

    public init(privateKey: P256.Signing.PrivateKey, bandPublicKey: P256.Signing.PublicKey? = nil) {
        self.privateKey = privateKey
        self.bandPublicKey = bandPublicKey
    }
}

/// The band answered an identity result that rejects our stored key. The
/// connection surfaces the message and falls back to the legacy startup
/// without an identity on its next attempt.
public struct BandIdentityMismatchError: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// One keychain item per band: a P-256 signing key stored as its raw 32-byte
/// representation, plus the optional band identity public key. Key bytes never
/// appear in logs.
public enum BandIdentity {
    private static let service = "local.callbacked.kinesis.identity"
    private static let bandKeySuffix = ".band"

    public struct Record: Sendable {
        public let privateKey: P256.Signing.PrivateKey
        public let bandPublicKey: P256.Signing.PublicKey
    }

    public static func enrollment(for band: String) -> BandEnrollmentIdentity? {
        guard let privateKey = loadPrivateKey(for: band) else { return nil }
        return BandEnrollmentIdentity(privateKey: privateKey, bandPublicKey: loadBandKey(for: band))
    }

    public static func exists(for band: String) -> Bool {
        loadPrivateKey(for: band) != nil
    }

    public static func loadPrivateKey(for band: String) -> P256.Signing.PrivateKey? {
        guard let data = read(account: band), data.count == 32 else { return nil }
        return try? P256.Signing.PrivateKey(rawRepresentation: data)
    }

    public static func loadBandKey(for band: String) -> P256.Signing.PublicKey? {
        guard let data = read(account: band + bandKeySuffix), data.count == 65 else { return nil }
        return try? P256.Signing.PublicKey(x963Representation: data)
    }

    public static func save(_ privateKey: P256.Signing.PrivateKey,
                            bandKey: P256.Signing.PublicKey? = nil, for band: String) throws {
        try write(privateKey.rawRepresentation, account: band)
        if let bandKey { try write(bandKey.x963Representation, account: band + bandKeySuffix) }
    }

    @discardableResult
    public static func generate(for band: String) throws -> P256.Signing.PrivateKey {
        let key = P256.Signing.PrivateKey()
        try save(key, for: band)
        return key
    }

    public static func delete(for band: String) {
        remove(account: band)
        remove(account: band + bandKeySuffix)
        deleteSnapshot(band)
    }

    /// Parse a recovered `band-identity-record.json`. Mirrors the reference
    /// extraction workflow: the record's private and public fields must both
    /// match the imported key, and the record must carry the band's public key.
    public static func record(_ json: Data) throws -> Record {
        struct Fields: Decodable {
            let AppPrivateKey: String
            let AppPublicKey: String
            let AppECPubicKey: String?
            let AppECPublicKey: String?
        }
        let fields: Fields
        do { fields = try JSONDecoder().decode(Fields.self, from: json) }
        catch { throw BandProtocolError("the identity record is not valid json") }
        guard let raw = Data(base64Encoded: fields.AppPrivateKey), raw.count == 32,
              let privateKey = try? P256.Signing.PrivateKey(rawRepresentation: raw) else {
            throw BandProtocolError("the identity record holds no usable private key")
        }
        guard let publicKey = Data(base64Encoded: fields.AppPublicKey), publicKey.count == 64,
              privateKey.publicKey.x963Representation.dropFirst() == publicKey[...] else {
            throw BandProtocolError("the identity record public key does not match its private key")
        }
        guard let point = (fields.AppECPubicKey ?? fields.AppECPublicKey).flatMap({ Data(base64Encoded: $0) }),
              point.count == 64,
              let bandKey = try? P256.Signing.PublicKey(x963Representation: Data([4]) + point) else {
            throw BandProtocolError("the identity record has no band public key")
        }
        return Record(privateKey: privateKey, bandPublicKey: bandKey)
    }

    private static func read(account: String) -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        var item: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess else { return nil }
        return item as? Data
    }

    private static func write(_ data: Data, account: String) throws {
        remove(account: account)
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
        ]
        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess else {
            throw BandProtocolError("could not store the band identity in the keychain")
        }
    }

    private static func remove(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
        SecItemDelete(query as CFDictionary)
    }
}

// A local, write-once recovery copy. Never replace a different live key.
extension BandIdentity {
    private static func snapshotAccount(_ id: String) -> String { id + ".recovery.v1" }

    private static func lookup(_ account: String) throws -> Data? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: CFTypeRef?
        let code = SecItemCopyMatching(query as CFDictionary, &result)
        if code == errSecItemNotFound { return nil }
        guard code == errSecSuccess, let data = result as? Data else {
            throw BandProtocolError("Keychain unavailable")
        }
        return data
    }

    private static func insertMissing(_ data: Data, _ account: String) throws {
        if let current = try lookup(account) {
            guard current == data else { throw BandProtocolError("Identity conflict") }
            return
        }
        let attributes: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleWhenUnlockedThisDeviceOnly,
            kSecValueData as String: data
        ]
        guard SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess,
              try lookup(account) == data else { throw BandProtocolError("Keychain write failed") }
    }

    public static func hasSnapshot(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service, kSecAttrAccount as String: snapshotAccount(id)
        ]
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    // Missing and inaccessible Keychain records must not be treated alike.
    public static func canEnrollNewIdentity(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        do {
            return try lookup(id) == nil && lookup(id + bandKeySuffix) == nil && lookup(snapshotAccount(id)) == nil
        } catch { return false }
    }

    public static func matchesBackup(_ id: String) -> Bool {
        guard !id.isEmpty else { return false }
        do {
            guard let key = try lookup(id), key.count == 32, let copy = try lookup(snapshotAccount(id)) else { return false }
            let peer = try lookup(id + bandKeySuffix) ?? Data()
            return (peer.isEmpty || peer.count == 65) && copy == key + peer
        } catch { return false }
    }

    public static func backup(_ id: String) throws {
        guard !id.isEmpty, let key = try lookup(id) else { throw BandProtocolError("Missing identity") }
        _ = try P256.Signing.PrivateKey(rawRepresentation: key)
        let band = try lookup(id + bandKeySuffix) ?? Data()
        if !band.isEmpty { _ = try P256.Signing.PublicKey(x963Representation: band) }
        try insertMissing(key + band, snapshotAccount(id))
    }

    public static func restoreMissing(_ id: String) throws {
        guard !id.isEmpty, let data = try lookup(snapshotAccount(id)), [32, 97].contains(data.count) else {
            throw BandProtocolError("Missing or invalid backup")
        }
        let key = Data(data.prefix(32)), band = Data(data.dropFirst(32))
        _ = try P256.Signing.PrivateKey(rawRepresentation: key)
        if !band.isEmpty { _ = try P256.Signing.PublicKey(x963Representation: band) }
        let current = try lookup(id), peer = try lookup(id + bandKeySuffix)
        guard current == nil || current == key, peer == nil || peer == band else {
            throw BandProtocolError("Identity conflict")
        }
        if !band.isEmpty { try insertMissing(band, id + bandKeySuffix) }
        try insertMissing(key, id)
    }

    static func deleteSnapshot(_ id: String) { remove(account: snapshotAccount(id)) }
}

extension BandIdentity {
    // Unlike the optional connection lookup, an inaccessible peer must never
    // silently downgrade a transferred identity to one without verification.
    public static func exportArchive(for account: String, name: String) throws -> BandKeyArchive {
        guard !account.isEmpty, let raw = try lookup(account) else { throw BandKeyArchive.Failure.unavailable }
        let owner = try P256.Signing.PrivateKey(rawRepresentation: raw)
        let peer = try lookup(account + bandKeySuffix).map { try P256.Signing.PublicKey(x963Representation: $0) }
        return try BandKeyArchive(name: name, identity: .init(privateKey: owner, bandPublicKey: peer))
    }

    /// Create an independent account. Neither the old identity nor its recovery slot is modified.
    public static func storeImport(_ archive: BandKeyArchive, alongside old: String) throws -> String {
        let known = try lookup(old + bandKeySuffix)
        if let known, known != archive.identity.bandPublicKey?.x963Representation {
            throw BandKeyArchive.Failure.mismatch
        }
        if try lookup(old) == archive.identity.privateKey.rawRepresentation,
           known == archive.identity.bandPublicKey?.x963Representation { return old }
        let account = UUID().uuidString
        guard canEnrollNewIdentity(account) else { throw BandKeyArchive.Failure.unavailable }
        do {
            if let peer = archive.identity.bandPublicKey {
                try insertMissing(peer.x963Representation, account + bandKeySuffix)
            }
            try insertMissing(archive.identity.privateKey.rawRepresentation, account)
            return account
        } catch {
            remove(account: account + bandKeySuffix)
            remove(account: account)
            throw error
        }
    }
}
