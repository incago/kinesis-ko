import Foundation
import Testing
import KinesisCore
@testable import Kinesis

@MainActor private struct RegistrationFixture {
    let old = BandDevice(address: UUID().uuidString, name: "Meta Band TEST")
    let found = BandDevice(address: UUID().uuidString, name: "meta band test")
    let defaults = MemoryDefaults()
    let store = SavedSessionStore()
    let connection = RecordedConnection()
    let model: BandModel

    init() throws {
        defaults.set(try JSONEncoder().encode(old), forKey: "band")
        store.saved = MetaSession(accessToken: "synthetic", userID: "test")
        model = BandModel(defaults: defaults, connection: connection, controls: RecordingControls(),
                          sessionStore: store, clock: { 100 })
    }
}

@Test @MainActor func registrationRescanAfterCancelUsesFreshTargetAndSavedSession() throws {
    let f = try RegistrationFixture()
    f.model.pairBand()
    #expect(f.connection.requests == ["enroll " + f.old.address])
    f.model.cancelPairing()
    f.model.rescanForRegistration()
    f.connection.send(.devices([f.found]))
    #expect(!f.model.registerScannedBand(f.found))
    f.connection.finish()
    #expect(f.model.selectedAddress == f.old.address)
    #expect(!f.model.registerScannedBand(f.old))
    #expect(f.connection.requests.count == 2)
    #expect(f.model.registerScannedBand(f.found))
    f.model.cancelRegistrationScan() // sheet dismissal must not cancel enrollment
    #expect(f.model.enrollmentStage == .pairing)
    #expect(f.connection.requests == ["enroll " + f.old.address, "scan", "enroll " + f.found.address])
    #expect(f.store.saved != nil && f.store.deletions == 0 && f.store.saves == 0)
    f.model.cancelPairing()
}

@Test @MainActor func registrationRescanNeverFallsBackToCachedOrAmbiguousBand() throws {
    let f = try RegistrationFixture()
    let other = BandDevice(address: UUID().uuidString, name: "Meta Band OTHER")
    for devices in [[], [other], [f.old, f.found]] {
        f.model.rescanForRegistration()
        f.connection.send(.devices(devices))
        f.connection.finish()
        #expect(!f.model.registerScannedBand(f.old))
        #expect(!f.model.registerScannedBand(f.found))
        #expect(!f.model.registerScannedBand(other))
    }
    f.model.rescanForRegistration()
    f.connection.send(.devices([f.found]))
    f.connection.finish(error: KinesisError(message: "scan failed"))
    #expect(!f.model.registerScannedBand(f.found))
    f.model.rescanForRegistration()
    f.model.cancelRegistrationScan()
    #expect(!f.model.busy && f.model.selectedAddress == f.old.address)
    #expect(f.connection.requests.allSatisfy { $0 == "scan" })
    #expect(f.store.deletions == 0)
}

@Test @MainActor func registrationRescanProtectsExistingRegistrationAndBackup() throws {
    let f = try RegistrationFixture()
    f.model.rescanForRegistration()
    f.connection.send(.devices([f.found]))
    f.connection.finish()
    f.defaults.set(true, forKey: "protectedBand." + f.found.address)
    #expect(!f.model.registerScannedBand(f.found))
    f.defaults.removeObject(forKey: "protectedBand." + f.found.address)
    defer { BandIdentity.delete(for: f.found.address) }
    _ = try BandIdentity.generate(for: f.found.address)
    try BandIdentity.backup(f.found.address)
    #expect(!f.model.registerScannedBand(f.found))
    #expect(BandIdentity.matchesBackup(f.found.address))
    #expect(f.model.selectedAddress == f.old.address)
    #expect(f.connection.requests == ["scan"])
    #expect(f.store.deletions == 0)
}

@Test(arguments: [false, true]) @MainActor
func registrationRescanInterruptsAutomaticConnectionOrRetry(waitingForRetry: Bool) throws {
    let f = try RegistrationFixture()
    f.connection.finishesOnStop = false
    f.model.connect()
    if waitingForRetry { f.connection.finish(error: KinesisError(message: "timeout")) }
    #expect(f.model.wantsConnection && f.model.canRescanForRegistration)
    f.model.rescanForRegistration()
    #expect(!f.model.wantsConnection)
    if !waitingForRetry {
        #expect(f.connection.starts == 1)
        f.connection.finish()
    }
    #expect(f.connection.requests == ["connect " + f.old.address, "scan"])
    f.connection.send(.devices([f.found]))
    f.connection.finish()
    #expect(f.model.registrationMatches == [f.found])
    #expect(f.model.registerScannedBand(f.found))
    #expect(f.connection.requests.last == "enroll " + f.found.address)
    #expect(!f.model.canRescanForRegistration && f.store.deletions == 0)
    f.model.cancelPairing()
    f.connection.finish()
}

@Test @MainActor func registrationRescanCancellationDuringDisconnectStopsPendingSearch() throws {
    let f = try RegistrationFixture()
    f.connection.finishesOnStop = false
    f.model.connect()
    f.model.rescanForRegistration()
    f.model.cancelRegistrationScan()
    f.connection.finish()
    #expect(f.connection.starts == 1 && f.model.registrationMatches.isEmpty)
    #expect(f.model.canRescanForRegistration && !f.model.wantsConnection)
}
