import Foundation
import Testing
@testable import Kinesis
@testable import KinesisCore

private func response(_ body: Data, field: Int = 8) throws -> ProtoFields {
    try ProtoFields(BandWire.field(2, 1) + BandWire.field(field, body))
}

private func inventory(_ state: UInt64, key: UInt64 = 20, active: UInt64 = 770435744,
                       target: UInt64 = 1107599527, currentML: Bool = false) throws -> ProtoFields {
    var info = BandWire.field(4, state) + BandWire.field(6, key)
    info += BandWire.field(5, BandWire.field(2, active))
    info += BandWire.field(5, BandWire.field(1, 1) + BandWire.field(2, state == 1 ? active : target))
    if currentML { info += BandWire.field(5, BandWire.field(1, 2) + BandWire.field(2, target)) }
    return try response(BandWire.field(2, info))
}

private func result(_ tag: Int, code: UInt64 = 0) throws -> ProtoFields {
    try response(BandWire.field(tag, BandWire.field(1, BandWire.field(1, code))))
}

private func verifyCommand(_ index: Int) -> Data {
    let item = BandWire.field(1, index == 0 ? 0 : 2) + BandWire.field(2, RecoveryFile.version)
    return BandWire.field(7, BandWire.field(3, BandWire.field(1, item)))
}

@Test func completeStagingSendsExactBytesAndNeverCommits() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("local/firmware/1107599527.zip")
    let files: [Data]
    if FileManager.default.fileExists(atPath: url.path) {
        let package = try VerifiedUpdate(firmware: RecoveryArchive.read(url, item: .firmware),
                                         model: RecoveryArchive.read(url, item: .model))
        files = [package.firmware.data, package.model.data]
        #expect(files.map(\.count) == [5507720, 7151732])
    } else {
        files = [Data(repeating: 1, count: 1951), Data(repeating: 2, count: 2850)]
    }
    let first = try inventory(1, key: 1)
    let expected = try FirmwareStatus(response: first)
    let fake = Data(repeating: 1, count: 32)
    var job = try FirmwareInstall(expected: expected, action: .stage, firmware: files[0], model: files[1], wrapped: fake)
    let key = try job.next(first)
    #expect(key == BandWire.field(7, BandWire.field(6, BandWire.field(1, 20) + BandWire.field(2, 0) + BandWire.field(3, fake))))
    let query = BandWire.field(7, BandWire.field(1, Data()))
    #expect(try job.next(result(1)) == query)
    var command = try job.next(inventory(1))
    for index in 0...1 {
        let file = files[index], id = UInt64(index + 1)
        let start = try ProtoFields(ProtoFields(ProtoFields(#require(command)).bytes(7)).bytes(2))
        #expect(try start.requiredInteger(2) == UInt64(file.count))
        #expect(try ProtoFields(start.bytes(1)).integer(1) == (index == 0 ? 0 : 2))
        command = try job.next(result(1))
        let info = try ProtoFields(ProtoFields(ProtoFields(#require(command)).bytes(9)).bytes(1))
        #expect(try info.requiredInteger(4) == id)
        command = try job.next(response(BandWire.field(1, BandWire.field(1, 1) + BandWire.field(2, 3800)), field: 10))
        var received = Data()
        while received.count < file.count {
            guard let bytes = command else { throw BandProtocolError("Missing chunk") }
            let chunk = try ProtoFields(ProtoFields(ProtoFields(bytes).bytes(9)).bytes(2))
            let offset = UInt64(received.count)
            let part = try chunk.bytes(3)
            guard try chunk.requiredInteger(1) == id, try chunk.requiredInteger(2) == offset,
                  (1...950).contains(part.count) else { throw BandProtocolError("Wrong chunk") }
            received += part
            let ack = BandWire.field(1, id) + BandWire.field(2, offset)
            command = try job.next(response(BandWire.field(2, ack), field: 10))
        }
        #expect(received == file)
        #expect(command == verifyCommand(index))
        command = try job.next(result(3))
    }
    #expect(command == query)
    #expect(try job.next(inventory(3)) == nil)
    #expect(job.progress == .verified && !job.commitSent)
    #expect(throws: BandProtocolError.self) { try job.next(inventory(3)) }
}

@Test func separateCommitRequiresBothBandChecksAndCannotRepeat() throws {
    let ready = try inventory(3)
    let expected = try FirmwareStatus(response: ready)
    let data = Data([1])
    for failure in [0, 1, 2] {
        var job = try FirmwareInstall(expected: expected, action: .commit, firmware: data, model: data, wrapped: nil)
        #expect(try job.next(ready) == verifyCommand(0))
        if failure == 0 {
            #expect(throws: BandProtocolError.self) { try job.next(result(3, code: 300)) }
            #expect(!job.commitSent)
            continue
        }
        #expect(try job.next(result(3)) == verifyCommand(1))
        if failure == 1 {
            #expect(throws: BandProtocolError.self) { try job.next(result(3, code: 300)) }
            #expect(!job.commitSent)
            continue
        }
        #expect(try job.next(result(3)) == BandWire.field(7, BandWire.field(4, BandWire.field(1, 0))))
        #expect(job.commitSent)
        #expect(try job.next(result(4)) == nil)
        #expect(job.progress == .restarting)
        #expect(throws: BandProtocolError.self) { try job.next(result(4)) }
    }
}

@Test(arguments: [false, true])
func stagedInstallRequiresFileSpecificSuccessForBothItems(atModel: Bool) throws {
    let ready = try inventory(3, currentML: true)
    let status = try FirmwareStatus(response: ready)
    let data = Data([1])
    let success = BandWire.field(3, BandWire.field(1, BandWire.field(1, 0)))
    let refusal = BandWire.field(1, BandWire.field(1, BandWire.field(1, 205)))
    for reply in try [result(1), result(1, code: 205), result(3, code: 202), result(3, code: 205),
                      response(refusal + success), response(BandWire.field(3, Data())),
                      response(BandWire.field(3, BandWire.field(1, BandWire.field(2, 1))))] {
        var job = try FirmwareInstall(expected: status, action: .commit, firmware: data, model: data, wrapped: nil)
        var probe = TransferRecovery(verifyOnly: status)
        let first = try job.next(ready)
        #expect(try probe.next(ready) == first)
        if atModel {
            let second = try job.next(result(3))
            #expect(try probe.next(result(3)) == second)
        }
        #expect(throws: BandProtocolError.self) { try job.next(reply) }
        #expect(throws: BandProtocolError.self) { try job.next(result(3)) }
        #expect(!job.commitSent)
        _ = try? probe.next(reply)
        #expect(probe.checks[atModel ? .model : .firmware] != .verified)
    }
}

@Test func installRejectsStaleStatusInvalidTargetAndWrongAck() throws {
    for report in try [inventory(2), inventory(3, key: 1), inventory(3, target: 1003366292), inventory(1, active: 1107599527)] {
        #expect(try FirmwareStatus(response: report).installAction == nil)
    }
    let data = Data([1])
    let idle = try inventory(1)
    let status = try FirmwareStatus(response: idle)
    var job = try FirmwareInstall(expected: status, action: .stage, firmware: data, model: data, wrapped: nil)
    #expect(throws: BandProtocolError.self) { try job.next(inventory(3)) }
    _ = try job.next(idle)
    _ = try job.next(result(1))
    _ = try job.next(response(BandWire.field(1, BandWire.field(1, 1) + BandWire.field(2, 950)), field: 10))
    #expect(throws: BandProtocolError.self) {
        try job.next(response(BandWire.field(2, BandWire.field(1, 2)), field: 10))
    }
    #expect(!job.commitSent)
    #expect(throws: (any Error).self) { try FirmwareCheck.envelope(Data("{}".utf8)) }
}

@Test(arguments: [InstallAction.stage, .batch]) @MainActor func updateGateBindsPowerBackupAndLiveConnection(action: InstallAction) async throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("local/firmware/1107599527.zip")
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    let package = try VerifiedUpdate(firmware: RecoveryArchive.read(url, item: .firmware),
                                     model: RecoveryArchive.read(url, item: .model))
    let defaults = MemoryDefaults(), connection = RecordedConnection()
    let id = "mock-ota-" + UUID().uuidString
    defer { BandIdentity.delete(for: id) }
    try BandIdentity.generate(for: id)
    defaults.set(try JSONEncoder().encode(BandDevice(address: id, name: "Test Band")), forKey: "band")
    connection.firmwareDevice = FirmwareDevice(serial: "test", software: "770435744", revision: "mock", handwriting: nil)
    let model = BandModel(defaults: defaults, connection: connection, controls: RecordingControls(),
                          sessionStore: SavedSessionStore(), clock: { 100 })
    model.connect()
    connection.send(.connected)
    connection.send(.heartbeat)
    let status = try FirmwareStatus(response: inventory(1))
    connection.send(.firmwareStatus(status))
    connection.send(.batteryStatus(.init(level: 80, charging: true)))
    #expect(!model.updateReady)
    model.backupIdentity()
    #expect(model.updateReady)
    let original = model.connectionID
    connection.send(.batteryStatus(.init(level: 20, charging: true)))
    model.confirmUpdate(package: package, expected: status, session: original, action: action)
    #expect(!model.updateReady && connection.updateCalls.isEmpty)
    connection.send(.batteryStatus(.init(level: 80, charging: false)))
    #expect(!model.updateReady)
    connection.send(.batteryStatus(.init(level: 80, charging: true)))
    model.confirmUpdate(package: package, expected: status, session: UUID(), action: action)
    #expect(model.updateReady && connection.updateCalls.isEmpty)
    model.confirmUpdate(package: package, expected: status, session: original, action: action)
    model.confirmUpdate(package: package, expected: status, session: original, action: action)
    for _ in 0..<100 where connection.updateCalls.isEmpty { await Task.yield() }
    #expect(connection.updateCalls == [action])
    connection.send(.recovery(.verified))
    connection.send(.firmwareStatus(try FirmwareStatus(response: inventory(3))))
    #expect(connection.updateCalls == [action])
    await model.shutdown()
}

@Test(arguments: [(UInt64(0), UInt64(0), UInt64(2)), (0, 0, 3), (205, 0, 2), (0, 205, 2), (0, 300, 2)])
func currentModelRequiresBothChecksWithoutCommit(fw: UInt64, ml: UInt64, state: UInt64) throws {
    let idle = try inventory(1, currentML: true)
    var job = try FirmwareInstall(expected: FirmwareStatus(response: idle), action: .stage,
                                  firmware: Data([1]), model: Data([2]), wrapped: nil)
    var command = try job.next(idle)
    for (index, code) in [fw, ml].enumerated() {
        let start = try ProtoFields(ProtoFields(ProtoFields(#require(command)).bytes(7)).bytes(2))
        #expect(try ProtoFields(start.bytes(1)).integer(1) == (index == 0 ? 0 : 2))
        let request = try job.next(result(1))
        let info = try #require(request)
        #expect(try ProtoFields(ProtoFields(ProtoFields(info).bytes(9)).bytes(1)).integer(4) == UInt64(index + 1))
        let present = try response(BandWire.field(1, BandWire.field(1, 3)), field: 10)
        #expect(try job.next(present) == verifyCommand(index))
        if code != 0 {
            #expect(throws: BandProtocolError.self) { try job.next(result(3, code: code)) }
            #expect(job.report.last == (index == 0 ? "FW" : "ML") + " verify #\(code)")
            #expect(!job.commitSent)
            return
        }
        command = try job.next(result(3))
    }
    #expect(command == BandWire.field(7, BandWire.field(1, Data())))
    #expect(try job.next(inventory(state, currentML: true)) == nil)
    #expect(job.report.contains("FW verify #0") && job.report.contains("ML verify #0"))
    #expect(job.progress == (state == 3 ? .verified : .verification(firmware: 0, model: 0)))
    #expect(!job.commitSent)
}

@Test(arguments: [UInt64(1), 3])
func partialFileUsesOnlyValidBandOffset(position: UInt64) throws {
    let idle = try inventory(1, currentML: true)
    var job = try FirmwareInstall(expected: FirmwareStatus(response: idle), action: .stage,
                                  firmware: Data([1, 2]), model: Data([3]), wrapped: nil)
    _ = try job.next(idle)
    _ = try job.next(result(1))
    let info = BandWire.field(1, 2) + BandWire.field(2, 950) + BandWire.field(3, position)
    let reply = try response(BandWire.field(1, info), field: 10)
    if position == 1 {
        let part = BandWire.field(1, 1) + BandWire.field(2, 1) + BandWire.field(3, Data([2]))
        #expect(try job.next(reply) == BandWire.field(9, BandWire.field(2, part)))
    } else {
        #expect(throws: BandProtocolError.self) { try job.next(reply) }
    }
    #expect(!job.commitSent)
}

@Test(arguments: [true, false])
@MainActor func matchingMLRequiresVersionEvidence(current: Bool) throws {
    let idle = try inventory(1, currentML: current)
    var job = try FirmwareInstall(expected: FirmwareStatus(response: idle), action: .stage,
                                  firmware: Data([1]), model: Data([2]), wrapped: nil)
    _ = try job.next(idle)
    _ = try job.next(result(1))
    _ = try job.next(response(BandWire.field(1, BandWire.field(1, 3)), field: 10))
    #expect(job.checks.isEmpty)
    _ = try job.next(result(3))
    #expect(throws: BandProtocolError.self) { try job.next(result(1, code: 202)) }
    let view = VerificationSummary(status: nil, checks: job.checks)
    #expect(view.outcome(.firmware) == .verified)
    #expect(view.outcome(.model) == (current ? .matchingVersionRejected : .rejected(202)))
    #expect(!job.commitSent)
}

@Test func stagedStatusIsNotModelTransferCompletion() throws {
    let staged = try inventory(3, currentML: true)
    let status = try FirmwareStatus(response: staged)
    let sample = Data(repeating: 1, count: 1900)
    var unavailable = TransferRecovery(previous: status, item: .model, bytes: sample)
    #expect(throws: BandProtocolError.self) { try unavailable.next(staged) }
    #expect(unavailable.details?.received == nil && unavailable.checks.isEmpty)

    var probe = TransferRecovery(verifyOnly: status, modelOnly: true)
    #expect(try probe.next(staged) == verifyCommand(1))
    #expect(throws: BandProtocolError.self) { try probe.next(result(3, code: 205)) }
    #expect(probe.details?.received == nil && probe.checks[.model] == .unavailable)

    let pending = try inventory(2, currentML: true)
    var complete = try TransferRecovery(previous: FirmwareStatus(response: pending), item: .model, bytes: sample)
    _ = try complete.next(pending)
    var partial = complete
    let info = BandWire.field(1, 2) + BandWire.field(2, 950) + BandWire.field(3, 950)
    _ = try partial.next(response(BandWire.field(1, info), field: 10))
    #expect(partial.details?.received == 950 && partial.checks.isEmpty)
    let received = try response(BandWire.field(1, BandWire.field(1, 3)), field: 10)
    #expect(try complete.next(received) == verifyCommand(1))
    #expect(complete.details?.received == 1900 && complete.checks.isEmpty)
    #expect(throws: BandProtocolError.self) { try complete.next(result(3, code: 205)) }
    #expect(complete.details?.received == 1900 && complete.checks[.model] == .unavailable)
}

@Test @MainActor func stagedInventoryCannotProveVerification() throws {
    let reply = try inventory(3, currentML: true)
    let status = try FirmwareStatus(response: reply)
    let fresh = VerificationSummary(status: status, checks: [:])
    #expect(fresh.outcome(.firmware) == .matchingVersion)
    #expect(fresh.outcome(.model) == .matchingVersion)
    var job = TransferRecovery(verifyOnly: status)
    _ = try job.next(reply)
    _ = try job.next(result(3, code: 0))
    _ = try job.next(result(3, code: 205))
    #expect(try job.next(reply) == nil)
    let view = VerificationSummary(status: status, checks: job.checks)
    #expect(view.outcome(.firmware) == .verified)
    #expect(view.outcome(.model) == .unavailable)
    #expect(FileVerification(verifyCode: 300) == .rejected(300))
}

// Simulated RPC replies only. No connection, hardware or real key is used.
@Test(arguments: [UInt64(202), 205], [0, 1, 2, 3, 4, 5])
func batchStopsAtEveryRefusal(code: UInt64, step: Int) throws {
    try runBatchSimulation(refuse: step, code: code)
}

@Test(arguments: [true, false])
func batchCommitsOnceAfterBothVerifies(cached: Bool) throws {
    try runBatchSimulation(cached: cached)
}

private func runBatchSimulation(refuse: Int? = nil, code: UInt64 = 0, cached: Bool = true) throws {
    let ready = try inventory(3, currentML: true)
    let idle = try inventory(1, currentML: true)
    let data = Data([42])
    var job = try FirmwareInstall(expected: FirmwareStatus(response: ready), action: .batch,
                                  firmware: data, model: data, wrapped: nil)
    let discard = BandWire.field(7, BandWire.field(5, Data()))
    let query = BandWire.field(7, BandWire.field(1, Data()))
    let commit = BandWire.field(7, BandWire.field(4, BandWire.field(1, 0)))
    #expect(try job.next(ready) == discard)
    func rejected(_ tag: Int, _ job: inout FirmwareInstall) throws {
        #expect(throws: BandProtocolError.self) { try job.next(result(tag, code: code)) }
        #expect(job.report.last?.hasSuffix("#" + String(code)) == true)
        #expect(!job.commitSent)
        #expect(throws: BandProtocolError.self) { try job.next(result(tag)) }
    }
    if refuse == 0 { return try rejected(1, &job) }
    #expect(try job.next(result(1)) == query)
    var command = try job.next(idle)
    for index in 0...1 {
        let id = UInt64(index + 1)
        let start = try ProtoFields(ProtoFields(ProtoFields(#require(command)).bytes(7)).bytes(2))
        #expect(try ProtoFields(start.bytes(1)).integer(1) == (index == 0 ? 0 : 2))
        if refuse == 1 + index * 2 { return try rejected(1, &job) }
        command = try job.next(result(1))
        let info = try ProtoFields(ProtoFields(ProtoFields(#require(command)).bytes(9)).bytes(1))
        #expect(try info.requiredInteger(4) == id)
        if cached {
            command = try job.next(response(BandWire.field(1, BandWire.field(1, 3)), field: 10))
        } else {
            let begin = BandWire.field(1, 1) + BandWire.field(2, 950)
            command = try job.next(response(BandWire.field(1, begin), field: 10))
            let ack = BandWire.field(1, id) + BandWire.field(2, 0)
            #expect(command == BandWire.field(9, BandWire.field(2, ack + BandWire.field(3, data))))
            command = try job.next(response(BandWire.field(2, ack), field: 10))
        }
        #expect(command == verifyCommand(index))
        #expect(!job.commitSent)
        if refuse == 2 + index * 2 { return try rejected(3, &job) }
        command = try job.next(result(3))
    }
    #expect(job.checks == [.firmware: .verified, .model: .verified])
    #expect(command == commit && job.commitSent)
    // A rejected Commit itself must not lead to a retry.
    if refuse == 5 { return try rejected(4, &job) }
    #expect(try job.next(result(4)) == nil)
    #expect(job.progress == .restarting)
    #expect(throws: BandProtocolError.self) { try job.next(result(4)) }
}

@Test func batchRejectsChangedStateAndGenericVerification() throws {
    let data = Data([1])
    func make(_ state: UInt64) throws -> FirmwareInstall {
        try FirmwareInstall(expected: FirmwareStatus(response: inventory(state, currentML: true)),
                            action: .batch, firmware: data, model: data, wrapped: nil)
    }
    let ready = try inventory(3, currentML: true)
    let idle = try inventory(1, currentML: true)
    #expect(throws: BandProtocolError.self) { try make(2) }
    var stale = try make(3)
    #expect(throws: BandProtocolError.self) { try stale.next(idle) }
    var pending = try make(3)
    _ = try pending.next(ready)
    _ = try pending.next(result(1))
    #expect(throws: BandProtocolError.self) { try pending.next(ready) }
    var job = try make(1)
    _ = try job.next(idle)
    _ = try job.next(result(1))
    _ = try job.next(response(BandWire.field(1, BandWire.field(1, 3)), field: 10))
    #expect(throws: BandProtocolError.self) { try job.next(result(1)) }
    #expect(!job.commitSent && job.checks.isEmpty)
}

@Test(arguments: [UInt64(0), 202, 205], [true, false])
func immediateMLResumeNeverStartsMLOrCommits(code: UInt64, cached: Bool) throws {
    let staged = try inventory(3, currentML: true)
    let idle = try inventory(1, currentML: true)
    let pending = try inventory(2, currentML: true)
    let query = BandWire.field(7, BandWire.field(1, Data()))
    let complete = try response(BandWire.field(1, BandWire.field(1, 3)), field: 10)
    var job = try FirmwareInstall(expected: FirmwareStatus(response: staged), action: .resumeML,
                                  firmware: Data([1]), model: Data([2, 3]), wrapped: nil)
    #expect(try job.next(staged) == BandWire.field(7, BandWire.field(5, Data())))
    #expect(try job.next(result(1)) == query)
    let first = try job.next(idle)
    let start = try ProtoFields(ProtoFields(ProtoFields(#require(first)).bytes(7)).bytes(2))
    #expect(try ProtoFields(start.bytes(1)).integer(1) == 0)
    _ = try job.next(result(1))
    #expect(try job.next(complete) == verifyCommand(0))
    var refused = job
    if code != 0 {
        #expect(throws: BandProtocolError.self) { try refused.next(result(3, code: code)) }
        #expect(throws: BandProtocolError.self) { try refused.next(result(3)) }
        #expect(!refused.commitSent)
    }
    #expect(try job.next(result(3)) == query)
    var stale = job
    #expect(throws: BandProtocolError.self) { try stale.next(staged) }
    let next = try job.next(pending)
    let req = try ProtoFields(#require(next))
    #expect(!req.contains(7))
    let meta = try ProtoFields(ProtoFields(req.bytes(9)).bytes(1))
    #expect(try meta.requiredInteger(4) == 2)
    #expect(try meta.requiredInteger(2) == 2)
    var denied = job
    let nack = BandWire.field(3, BandWire.field(2, Data("busy".utf8)))
    let rejection = try ProtoFields(BandWire.field(2, 2) + BandWire.field(10, nack))
    #expect(throws: BandProtocolError.self) { try denied.next(rejection) }
    #expect(denied.details?.transferID == 2 && denied.details?.rpcError == 2)
    #expect(denied.details?.nackReason == "busy" && denied.details?.nack == true)
    #expect(denied.details?.responseFields == ["RPC [2, 10]", "10 [3]", "10.3 [2]"])
    #expect(throws: BandProtocolError.self) { try denied.next(complete) }
    #expect(!denied.commitSent && denied.details?.received == nil)
    var verify: Data?
    if cached {
        verify = try job.next(complete)
    } else {
        let partial = BandWire.field(1, 2) + BandWire.field(2, 950) + BandWire.field(3, 1)
        let ack = BandWire.field(1, 2) + BandWire.field(2, 1)
        let chunk = try job.next(response(BandWire.field(1, partial), field: 10))
        #expect(chunk == BandWire.field(9, BandWire.field(2, ack + BandWire.field(3, Data([3])))))
        verify = try job.next(response(BandWire.field(2, ack), field: 10))
    }
    #expect(verify == verifyCommand(1))
    if code != 0 {
        #expect(throws: BandProtocolError.self) { try job.next(result(3, code: code)) }
        #expect(throws: BandProtocolError.self) { try job.next(result(3)) }
    } else {
        #expect(try job.next(result(3)) == query)
        #expect(try job.next(staged) == nil)
        #expect(job.progress == .verified)
    }
    #expect(job.details?.verifyCode == code)
    #expect(job.checks[.firmware] == .verified && !job.commitSent)
}
