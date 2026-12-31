import CommonCrypto
import CryptoKit
import Foundation
import Security

/// v1: authenticated header, random 16-byte salt, AES-GCM combined box.
/// The version fixes the KDF cost so untrusted files cannot choose it.
public struct BandKeyArchive: Sendable {
    public enum Failure: Error { case invalid, password, unavailable, mismatch }
    public let name: String
    public let identity: BandEnrollmentIdentity
    private static let header = Data("KinesisKey\u{1}".utf8)
    public static let limit = 512

    public init(name: String, identity: BandEnrollmentIdentity) throws {
        guard name.lowercased().hasPrefix("meta band "), name.count > 10,
              name.utf8.count <= 128, !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
        else { throw Failure.invalid }
        self.name = name
        self.identity = identity
    }

    private static func derive(_ password: String, salt: Data) throws -> SymmetricKey {
        let normalized = password.precomposedStringWithCanonicalMapping
        guard normalized.count >= 12, normalized.utf8.count <= 1024,
              !normalized.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw Failure.password }
        var bytes = [UInt8](repeating: 0, count: 32)
        defer { _ = bytes.withUnsafeMutableBytes { $0.initializeMemory(as: UInt8.self, repeating: 0) } }
        let status = normalized.withCString { text in
            salt.withUnsafeBytes { buffer in
                CCKeyDerivationPBKDF(CCPBKDFAlgorithm(kCCPBKDF2), text, normalized.utf8.count,
                    buffer.bindMemory(to: UInt8.self).baseAddress, salt.count,
                    CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256), 600_000, &bytes, 32)
            }
        }
        guard status == kCCSuccess else { throw Failure.unavailable }
        return SymmetricKey(data: bytes)
    }

    public func seal(password: String) throws -> Data {
        var salt = [UInt8](repeating: 0, count: 16)
        guard SecRandomCopyBytes(kSecRandomDefault, 16, &salt) == errSecSuccess else { throw Failure.unavailable }
        let prefix = Self.header + Data(salt)
        let key = try Self.derive(password, salt: Data(salt))
        var payload = Data([UInt8(name.utf8.count)]) + Data(name.utf8)
        payload += identity.privateKey.rawRepresentation
        if let peer = identity.bandPublicKey { payload += peer.x963Representation }
        defer { payload.resetBytes(in: 0..<payload.count) }
        guard let box = try AES.GCM.seal(payload, using: key, authenticating: prefix).combined else {
            throw Failure.unavailable
        }
        return prefix + box
    }

    public static func open(_ file: Data, password: String) throws -> Self {
        let start = header.count + 16
        guard (start + 28 + 33 ... limit).contains(file.count), file.starts(with: header) else { throw Failure.invalid }
        let prefix = file.prefix(start)
        let key = try derive(password, salt: Data(prefix.suffix(16)))
        let box = try AES.GCM.SealedBox(combined: file.dropFirst(start))
        var payload = try AES.GCM.open(box, using: key, authenticating: prefix)
        defer { payload.resetBytes(in: 0..<payload.count) }
        guard let first = payload.first else { throw Failure.invalid }
        let n = Int(first)
        let keys = payload.dropFirst(n + 1)
        guard [32, 97].contains(keys.count),
              let name = String(data: payload.dropFirst().prefix(n), encoding: .utf8) else { throw Failure.invalid }
        let owner = try P256.Signing.PrivateKey(rawRepresentation: Data(keys.prefix(32)))
        let peer = keys.count == 97 ? try P256.Signing.PublicKey(x963Representation: Data(keys.suffix(65))) : nil
        return try Self(name: name, identity: BandEnrollmentIdentity(privateKey: owner, bandPublicKey: peer))
    }
}
