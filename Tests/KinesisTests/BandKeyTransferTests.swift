import Foundation
import Testing
import KinesisCore
@testable import Kinesis

@Test @MainActor func importedKeyKeepsLocalRouteAndPreviousRegistration() throws {
    let defaults = MemoryDefaults(), connection = RecordedConnection()
    let old = BandDevice(address: UUID().uuidString, name: "Meta Band TEST")
    let verified = UUID(), imported = UUID().uuidString
    defaults.set(try JSONEncoder().encode(old), forKey: "band")
    defaults.set(verified.uuidString, forKey: BandReconnect.key(old.address))
    let model = BandModel(defaults: defaults, connection: connection, controls: RecordingControls(),
                          sessionStore: SavedSessionStore(), clock: { 100 })
    let archive = try BandKeyArchive(name: old.name, identity: .init(privateKey: .init()))
    let other = try BandKeyArchive(name: "Meta Band OTHER", identity: archive.identity)
    #expect(throws: Error.self) { try model.importKey(other, expected: old.address) { _, _ in imported } }
    #expect(throws: Error.self) { try model.importKey(archive, expected: old.address) { _, _ in
        throw BandKeyArchive.Failure.unavailable
    } }
    #expect(model.selectedAddress == old.address)
    try model.importKey(archive, expected: old.address) { _, _ in imported }
    #expect(model.usingImportedKey && model.protectedPairing)
    #expect(model.previousPeripheral == old)
    #expect(model.selectedAddress == imported)
    #expect(defaults.string(forKey: BandReconnect.key(imported)) == nil)
    let route = try #require(BandReconnect(account: imported, name: old.name, defaults: defaults, now: 0))
    #expect(route.target == verified)
    #expect(connection.starts == 0)
    model.returnToPreviousPeripheral()
    #expect(model.selectedAddress == old.address)
    #expect(!model.usingImportedKey)
    #expect(defaults.string(forKey: BandReconnect.key(old.address)) == verified.uuidString)
}

@Test @MainActor func importedBandConnectsWithoutEnrollmentAfterRestart() throws {
    let defaults = MemoryDefaults(), connection = RecordedConnection()
    func launch() -> BandModel {
        BandModel(defaults: defaults, connection: connection, controls: RecordingControls(),
                  sessionStore: SavedSessionStore(), clock: { 100 })
    }
    let model = launch()
    let target = BandDevice(address: UUID().uuidString, name: "Meta Band TEST")
    let archive = try BandKeyArchive(name: target.name, identity: .init(privateKey: .init()))
    model.scan()
    connection.send(.devices([target]))
    #expect(throws: Error.self) { try model.importKey(archive, expected: target.address) }
    connection.finish()
    try model.importKey(archive, expected: target.address)
    let imported = model.selectedAddress
    defer { if imported != target.address { BandIdentity.delete(for: imported) } }
    let restarted = launch()
    #expect(restarted.usingImportedKey && restarted.hasBandIdentity)
    let route = try #require(BandReconnect(account: restarted.selectedAddress, name: restarted.bandName,
                                          defaults: defaults, now: 0))
    #expect(route.target.uuidString == target.address)
    restarted.connect()
    #expect(connection.requests == ["scan", "connect " + imported])
    connection.send(.connected)
    connection.send(.heartbeat)
    #expect(restarted.canExportKey)
    restarted.disconnect()
}
