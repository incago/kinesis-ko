import CryptoKit
import Foundation
import Security
import Testing
@testable import KinesisCore

@Test func localBackupRestoresOnlyMissingIdentityAndNeverOverwrites() throws {
    let id = "snapshot-test-" + UUID().uuidString
    defer { BandIdentity.delete(for: id) }
    let key = P256.Signing.PrivateKey(), peer = P256.Signing.PrivateKey().publicKey
    #expect(BandIdentity.canEnrollNewIdentity(id))
    try BandIdentity.save(key, bandKey: peer, for: id)
    try BandIdentity.backup(id)
    #expect(BandIdentity.hasSnapshot(id))
    #expect(!BandIdentity.hasSnapshot(id + "-other"))
    for account in [id, id + ".band"] {
        let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "local.callbacked.kinesis.identity", kSecAttrAccount as String: account]
        try #require(SecItemDelete(query as CFDictionary) == errSecSuccess)
    }
    #expect(!BandIdentity.canEnrollNewIdentity(id))
    try BandIdentity.restoreMissing(id)
    #expect(BandIdentity.loadPrivateKey(for: id)?.publicKey.x963Representation == key.publicKey.x963Representation)
    #expect(BandIdentity.loadBandKey(for: id)?.x963Representation == peer.x963Representation)
    let replacement = try BandIdentity.generate(for: id)
    #expect(throws: BandProtocolError.self) { try BandIdentity.restoreMissing(id) }
    #expect(throws: BandProtocolError.self) { try BandIdentity.backup(id) }
    #expect(BandIdentity.loadPrivateKey(for: id)?.publicKey.x963Representation == replacement.publicKey.x963Representation)
    BandIdentity.delete(for: id)
    #expect(!BandIdentity.hasSnapshot(id))
}

private func rpc(_ data: Data) throws -> ProtoFields {
    try ProtoFields(BandWire.field(2, 1) + data)
}

private func report(_ state: UInt64, target: UInt64 = RecoveryFile.version,
                    key: UInt64 = 20, device: UInt64 = 0) throws -> ProtoFields {
    var body = BandWire.field(4, state) + BandWire.field(3, device) + BandWire.field(6, key)
    body += BandWire.field(5, BandWire.field(2, 770435744))
    body += BandWire.field(5, BandWire.field(1, 1) + BandWire.field(2, target))
    return try rpc(BandWire.field(8, BandWire.field(2, body)))
}

private func info(_ offset: UInt64) throws -> ProtoFields {
    let data = BandWire.field(1, 2) + BandWire.field(2, 950) + BandWire.field(3, offset)
    return try rpc(BandWire.field(10, BandWire.field(1, data)))
}

@Test func recoveryOnlyResumesConfirmedOffsetAndStopsAtVerification() throws {
    let status = try report(2)
    let data = Data(repeating: 123, count: 1000)
    var job = try TransferRecovery(previous: FirmwareStatus(response: status), item: .model, bytes: data)
    let queryResult = try job.next(status)
    let query = try #require(queryResult)
    #expect(try ProtoFields(query).contains(9))
    let chunkResult = try job.next(info(950))
    let chunk = try #require(chunkResult)
    let body = try ProtoFields(ProtoFields(ProtoFields(chunk).bytes(9)).bytes(2))
    #expect(try body.requiredInteger(2) == 950)
    #expect(try body.bytes(3) == Data(data.suffix(50)))
    let ack = try rpc(BandWire.field(10, BandWire.field(2, BandWire.field(2, 950))))
    let verifyResult = try job.next(ack)
    let verify = try #require(verifyResult)
    let item = BandWire.field(1, 2) + BandWire.field(2, RecoveryFile.version)
    #expect(verify == BandWire.field(7, BandWire.field(3, BandWire.field(1, item))))
    let verified = try rpc(BandWire.field(8, BandWire.field(3, BandWire.field(1, Data()))))
    #expect(try job.next(verified) == BandWire.field(7, BandWire.field(1, Data())))
    #expect(try job.next(report(3)) == nil)
    #expect(job.progress == .verified)
}

@Test func recoveryRejectsStaleWrongOrIdleStateAndInvalidPackage() throws {
    let before = try FirmwareStatus(response: report(2))
    for wrong in try [report(1), report(2, target: 123), report(2, key: 21), report(3), report(2, device: 2)] {
        var job = TransferRecovery(previous: before, item: .firmware, bytes: Data([1]))
        #expect(throws: BandProtocolError.self) { try job.next(wrong) }
    }
    for offset: UInt64 in [0, 1001] {
        var job = TransferRecovery(previous: before, item: .model, bytes: Data(repeating: 1, count: 1000))
        _ = try job.next(report(2))
        #expect(throws: BandProtocolError.self) { try job.next(info(offset)) }
    }
    #expect(throws: BandProtocolError.self) { try RecoveryFile(item: .model, bytes: Data([1])) }
}

@Test(arguments: [UInt64(2), 3])
func cancellationChecksBandBeforeAndAfterAbort(state: UInt64) throws {
    let status = try report(state)
    var job = try TransferRecovery(previous: FirmwareStatus(response: status), item: nil, bytes: Data())
    #expect(try job.next(status) == BandWire.field(7, BandWire.field(5, Data())))
    let accepted = try rpc(BandWire.field(8, BandWire.field(1, BandWire.field(1, Data()))))
    #expect(try job.next(accepted) == BandWire.field(7, BandWire.field(1, Data())))
    #expect(try job.next(report(1, target: 770435744)) == nil)
    #expect(job.progress == .cancelled)
}

@Test(arguments: [(UInt64(2), UInt64(0), UInt64(0)), (2, 0, 300), (3, 205, 205)])
func verificationOnlyNeverWritesOrCommits(state: UInt64, firmware: UInt64, model: UInt64) throws {
    var body = BandWire.field(4, state) + BandWire.field(6, 20)
    for kind: UInt64 in [0, 1, 2] {
        body += BandWire.field(5, BandWire.field(1, kind) + BandWire.field(2, kind == 0 ? 770435744 : RecoveryFile.version))
    }
    let report = try rpc(BandWire.field(8, BandWire.field(2, body)))
    var job = try TransferRecovery(verifyOnly: FirmwareStatus(response: report))
    var command = try job.next(report)
    for item: UInt64 in [0, 2] {
        let info = BandWire.field(1, item) + BandWire.field(2, RecoveryFile.version)
        #expect(command == BandWire.field(7, BandWire.field(3, BandWire.field(1, info))))
        let result = BandWire.field(1, item == 0 ? firmware : model)
        command = try job.next(rpc(BandWire.field(8, BandWire.field(3, BandWire.field(1, result)))))
    }
    #expect(command == BandWire.field(7, BandWire.field(1, Data())))
    #expect(try job.next(report) == nil)
    #expect(job.progress == .verification(firmware: firmware, model: model))
    #expect(throws: BandProtocolError.self) { try job.next(report) }
}

@Test(arguments: [UInt64(0), 202, 205])
func resumeDetailsTrackConfirmedBytesAndRefusal(code: UInt64) throws {
    let status = try report(2)
    let data = Data(repeating: 7, count: 1000)
    var job = try TransferRecovery(previous: FirmwareStatus(response: status), item: .model, bytes: data)
    _ = try job.next(status)
    _ = try job.next(info(950))
    #expect(job.details?.transferState == 2 && job.details?.reportedOffset == 950)
    #expect(job.details?.received == 950 && job.details?.phase == .chunk)
    _ = try job.next(rpc(BandWire.field(10, BandWire.field(2, BandWire.field(2, 950)))))
    #expect(job.details?.received == 1000 && job.details?.phase == .verify)
    let reply = try rpc(BandWire.field(8, BandWire.field(3, BandWire.field(1, BandWire.field(1, code)))))
    if code == 0 {
        #expect(try job.next(reply) == BandWire.field(7, BandWire.field(1, Data())))
        #expect(try job.next(report(3)) == nil)
        #expect(job.details?.phase == .complete)
    } else {
        #expect(throws: BandProtocolError.self) { try job.next(reply) }
        #expect(throws: BandProtocolError.self) { try job.next(status) }
    }
    #expect(job.details?.verifyCode == code)
}

@Test(arguments: [UInt64(0), 202, 205])
func stagedModelCheckOnlySendsVerifyAndStatus(code: UInt64) throws {
    var body = BandWire.field(4, 3) + BandWire.field(6, 20)
    for kind: UInt64 in [0, 1, 2] {
        body += BandWire.field(5, BandWire.field(1, kind) + BandWire.field(2, kind == 0 ? 770435744 : RecoveryFile.version))
    }
    let status = try rpc(BandWire.field(8, BandWire.field(2, body)))
    var job = try TransferRecovery(verifyOnly: FirmwareStatus(response: status), modelOnly: true)
    let item = BandWire.field(1, 2) + BandWire.field(2, RecoveryFile.version)
    #expect(try job.next(status) == BandWire.field(7, BandWire.field(3, BandWire.field(1, item))))
    let reply = try rpc(BandWire.field(8, BandWire.field(3, BandWire.field(1, BandWire.field(1, code)))))
    if code == 0 {
        #expect(try job.next(reply) == BandWire.field(7, BandWire.field(1, Data())))
        #expect(try job.next(status) == nil)
    } else {
        #expect(throws: BandProtocolError.self) { try job.next(reply) }
        #expect(throws: BandProtocolError.self) { try job.next(status) }
    }
    #expect(job.details?.total == nil && job.details?.verifyCode == code)
    #expect(job.checks[.firmware] == nil)
}

@Test(arguments: [UInt64(1), 2], [UInt64(202), 205])
func refusedTransferDiagnosticsAreTerminal(rpcCode: UInt64, code: UInt64) throws {
    let status = try report(2)
    let before = try FirmwareStatus(response: status)
    for tag in [1, 3] {
        var job = TransferRecovery(previous: before, item: .model, bytes: Data([1, 2]))
        _ = try job.next(status)
        let body = BandWire.field(1, 2) + BandWire.field(2, 950) + BandWire.field(3, 1)
        let ota = BandWire.field(tag, BandWire.field(1, BandWire.field(1, code)))
        let packet = BandWire.field(2, rpcCode) + BandWire.field(8, ota)
        let reply = try ProtoFields(packet + BandWire.field(10, BandWire.field(1, body)))
        #expect(throws: BandProtocolError.self) { try job.next(reply) }
        let d = try #require(job.details)
        #expect(d.replyStatus == rpcCode && d.transferID == 1)
        #expect(d.transferState == 2 && d.bufferBytes == 950 && d.reportedOffset == 1)
        #expect(d.received == nil && d.verifyCode == nil && job.checks.isEmpty)
        #expect((tag == 1 ? d.otaError : d.embeddedVerifyError) == code)
        #expect(d.responseFields.contains("10.1 [1, 2, 3]"))
        #expect(throws: BandProtocolError.self) { try job.next(info(1)) }
        #expect(job.details == d)
    }
}

@Test func rpcFailureWithoutUsableReasonCannotResume() throws {
    let status = try report(2)
    let before = try FirmwareStatus(response: status)
    for body in [Data(), BandWire.field(10, Data([255])),
                 BandWire.field(10, BandWire.field(3, BandWire.field(2, Data([0, 255]))))] {
        var job = TransferRecovery(previous: before, item: .model, bytes: Data([1]))
        _ = try job.next(status)
        let reply = try ProtoFields(BandWire.field(2, 2) + body)
        #expect(throws: BandProtocolError.self) { try job.next(reply) }
        #expect(job.details?.rpcError == 2 && job.details?.nackReason == nil)
        #expect(job.details?.received == nil && job.details?.transferState == nil)
        #expect(throws: BandProtocolError.self) { try job.next(info(1)) }
    }
}

@Test func refusedInfoKeepsOffsetAndMissingVerifyCode() throws {
    let status = try report(2)
    var job = try TransferRecovery(previous: FirmwareStatus(response: status), item: .model, bytes: Data([1]))
    _ = try job.next(status)
    #expect(throws: BandProtocolError.self) { try job.next(info(0)) }
    #expect(job.details?.transferState == 2 && job.details?.reportedOffset == 0)
    #expect(job.details?.phase == .info && job.details?.received == nil && job.details?.verifyCode == nil)
}
