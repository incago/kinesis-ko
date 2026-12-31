import CryptoKit
import Foundation
import Testing
@testable import KinesisCore

@Test(arguments: [true, false])
func encryptedBandKeyRoundTrip(withPeer: Bool) throws {
    let identity = BandEnrollmentIdentity(privateKey: .init(), bandPublicKey: withPeer ? P256.Signing.PrivateKey().publicKey : nil)
    let original = try BandKeyArchive(name: "Meta Band TEST", identity: identity)
    let password = "테스트용 암호 예시입니다 123"
    let file = try original.seal(password: password)
    #expect(file.count <= BandKeyArchive.limit)
    #expect(file.range(of: identity.privateKey.rawRepresentation) == nil)
    #expect(file.range(of: Data(original.name.utf8)) == nil)
    let second = try original.seal(password: password)
    #expect(file != second)
    let decoded = try BandKeyArchive.open(file, password: password.decomposedStringWithCanonicalMapping)
    #expect(decoded.name == original.name)
    let sameOwner = decoded.identity.privateKey.publicKey.rawRepresentation == identity.privateKey.publicKey.rawRepresentation
    let sameBand = decoded.identity.bandPublicKey?.rawRepresentation == identity.bandPublicKey?.rawRepresentation
    #expect(sameOwner && sameBand)
}

@Test func encryptedBandKeyRejectsInvalidInput() throws {
    let archive = try BandKeyArchive(name: "Meta Band TEST", identity: .init(privateKey: .init()))
    let password = "synthetic test password"
    #expect(throws: Error.self) { try archive.seal(password: "short") }
    #expect(throws: Error.self) { try archive.seal(password: String(repeating: " ", count: 16)) }
    let file = try archive.seal(password: password)
    #expect(throws: Error.self) { try BandKeyArchive.open(file, password: "different password") }
    for index in [0, 15, file.count / 2, file.count - 1] {
        var damaged = file
        damaged[index] ^= 1
        #expect(throws: Error.self) { try BandKeyArchive.open(damaged, password: password) }
    }
    for invalid in [Data(), Data(file.dropLast()), file + Data(count: BandKeyArchive.limit)] {
        #expect(throws: Error.self) { try BandKeyArchive.open(invalid, password: password) }
    }
}

@Test func importedAccountPreservesOriginalAndRejectsPeerMismatch() throws {
    let old = "transfer-test-" + UUID().uuidString
    defer { BandIdentity.delete(for: old) }
    let peer = P256.Signing.PrivateKey().publicKey
    try BandIdentity.save(.init(), bandKey: peer, for: old)
    try BandIdentity.backup(old)
    let name = "Meta Band TEST"
    for other in [nil, P256.Signing.PrivateKey().publicKey] {
        let bad = try BandKeyArchive(name: name, identity: .init(privateKey: .init(), bandPublicKey: other))
        #expect(throws: BandKeyArchive.Failure.self) { try BandIdentity.storeImport(bad, alongside: old) }
    }
    let new = try BandKeyArchive(name: name, identity: .init(privateKey: .init(), bandPublicKey: peer))
    let account = try BandIdentity.storeImport(new, alongside: old)
    defer { BandIdentity.delete(for: account) }
    #expect(account != old)
    let saved = try BandIdentity.exportArchive(for: account, name: name)
    let ownerMatches = saved.identity.privateKey.publicKey.rawRepresentation == new.identity.privateKey.publicKey.rawRepresentation
    let peerMatches = saved.identity.bandPublicKey?.rawRepresentation == peer.rawRepresentation
    #expect(ownerMatches && peerMatches)
    let reused = try BandIdentity.storeImport(new, alongside: account)
    #expect(reused == account)
    #expect(BandIdentity.matchesBackup(old))
}
