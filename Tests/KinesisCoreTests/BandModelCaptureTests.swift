import Foundation
import Testing
@testable import KinesisCore

private func sample(sequence: UInt64 = 0, count: Int = 100, value: Float = -log(100)) throws -> BandInferenceSample {
    var data = Data()
    for _ in 0..<count {
        var bits = value.bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }
    return try BandInferenceSample(payload: BandWire.field(1, sequence) + BandWire.field(2, 1_000_000 + sequence * 156_250)
        + BandWire.field(3, data) + BandWire.field(7, 84_000) + BandWire.field(10, 3))
}

/// Response layouts match the observed RPC/Uniband schema, including omitted zero defaults.
private func reply(_ request: BandModelCapture.Request, readback: UInt64? = nil, code: UInt64 = 0, count: UInt64 = 38, collection: Int = 27, model: Int = 28, modelField: Int = 11) -> Data {
    let payload: Data
    switch request.operation {
    case .deviceState(let state): payload = BandWire.field(6, BandWire.field(6, readback ?? state))
    case .streams(let enabled):
        payload = BandWire.field(5, [3, 4, 6, 22, 23].reduce(into: Data()) { $0 += BandWire.field($1, ($1 == 3 || $1 == 6 || enabled) ? 1 : 0) })
    case .claim: payload = BandWire.field(14, BandWire.field(1, BandWire.field(1, count)))
    case .info(let id):
        let name = id == collection ? "data-collection" : id == model ? "data-collection-model" : "unrelated"
        payload = BandWire.field(14, BandWire.field(2, BandWire.field(4, UInt64(id)) + BandWire.field(3, Data(name.utf8))))
    case .write(let id, _):
        payload = BandWire.field(14, BandWire.field(3, BandWire.field(1, UInt64(id)) + BandWire.field(2, 1) + BandWire.field(3, code)))
    case .snapshot(let id):
        // A band in its normal mode, unless the test says otherwise.
        let v = readback ?? (id == collection ? 0 : 2)
        let scalar = v == 0 ? Data() : BandWire.field(1, v)
        payload = BandWire.field(14, BandWire.field(3, BandWire.field(1, UInt64(id)) + BandWire.field(3, code)
            + BandWire.field(id == collection ? 8 : modelField, scalar)))
    case .read(let id, let value):
        let v = readback ?? value
        let scalar = v == 0 ? Data() : BandWire.field(1, v)
        payload = BandWire.field(14, BandWire.field(3, BandWire.field(1, UInt64(id)) + BandWire.field(3, code)
            + BandWire.field(id == collection ? 8 : modelField, scalar)))
    case .config: payload = BandWire.field(6, BandWire.field(46, BandWire.field(3, 2) + BandWire.field(5, 9)))
    }
    return BandWire.field(1, request.id) + BandWire.field(2, 1) + payload
}

private func prepare(_ capture: BandModelCapture, model: UInt64? = nil) throws {
    try capture.start(at: 0)
    var now = 0.0
    while let request = capture.next(at: now) {
        let readback: UInt64? = request.operation == .snapshot(28) ? model : nil
        #expect(capture.receive(channel: request.channel & 0x7fff, payload: reply(request, readback: readback), at: now + 0.01))
        now += 0.02
    }
}

/// Runs a restore to its end and returns the operations it sent.
private func restored(_ capture: BandModelCapture, from start: Double, dropping dropped: BandModelCapture.Operation? = nil) -> [BandModelCapture.Operation] {
    capture.restore(at: start)
    var seen: [BandModelCapture.Operation] = []
    var now = start
    var dropOnce = dropped
    while let request = capture.next(at: now) {
        seen.append(request.operation)
        if request.operation == dropOnce {
            dropOnce = nil
            now += 6       // no answer: the request times out
            continue
        }
        capture.receive(channel: request.channel & 0x7fff, payload: reply(request), at: now + 0.01)
        now += 0.02
    }
    return seen
}

@Test func restorationWritesBackTheBandsOwnModel() throws {
    let capture = BandModelCapture()
    try prepare(capture, model: 3)
    for i in 0..<5 { capture.receive(try sample(sequence: UInt64(i)), at: 1) }
    _ = capture.next(at: 1)
    #expect(restored(capture, from: 2) == [.write(28, 3), .write(27, 0), .read(28, 3), .read(27, 0), .config, .streams(false)])
    #expect(capture.status.restorationVerified)
}

@Test func aBandLeftInTheRecordingModelGoesBackToTheNormalOne() throws {
    let capture = BandModelCapture()
    try prepare(capture, model: 5)
    #expect(restored(capture, from: 2).prefix(2) == [.write(28, 2), .write(27, 0)])
}

@Test func oneLostRestoreAnswerIsTriedAgain() throws {
    let capture = BandModelCapture()
    try prepare(capture)
    let seen = restored(capture, from: 2, dropping: .write(28, 2))
    #expect(seen.prefix(2) == [.write(28, 2), .write(28, 2)])
    #expect(capture.status.phase == .finished && capture.status.restorationVerified)
}

@Test func inferenceDecodesItsOwnPipelineAndPreservesPayload() throws {
    let value = try sample(sequence: 12)
    #expect(value.pipeline == 3 && value.sequence == 12 && value.timestampUs == 2_875_000)
    #expect(value.latencyUs == 84_000)
    #expect(value.values.count == 100 && abs(value.values[17] + log(100)) < 0.00001)
    #expect(value.isTextDistribution)
    #expect(try BandInferenceSample(payload: value.payload).values == value.values)
    #expect(try !sample(count: 9).isTextDistribution)
    #expect(throws: BandProtocolError.self) { try sample(value: .nan) }
}

@Test func modelReadinessRequiresConfirmedConfigurationAndActualSamples() throws {
    let capture = BandModelCapture()
    try prepare(capture)
    #expect(capture.status.phase == .preparing)
    for i in 0..<5 { capture.receive(try sample(sequence: UInt64(i)), at: 1) }
    #expect(capture.next(at: 1) == nil)
    #expect(capture.status.phase == .ready)
    capture.restore(at: 2)
    var seen: [BandModelCapture.Operation] = []
    var now = 2.0
    while let request = capture.next(at: now) {
        seen.append(request.operation)
        capture.receive(channel: request.channel & 0x7fff, payload: reply(request), at: now + 0.01)
        now += 0.02
    }
    #expect(seen == [.write(28, 2), .write(27, 0), .read(28, 2), .read(27, 0), .config, .streams(false)])
    #expect(capture.status.phase == .finished && capture.status.restorationVerified)
    #expect(!capture.streamWanted && !capture.status.active)
}

@Test func restorationContinuesAfterBadReadbackButDoesNotClaimSuccess() throws {
    let capture = BandModelCapture()
    try prepare(capture)
    capture.restore(at: 1)
    var now = 1.0
    var off = false
    while let request = capture.next(at: now) {
        let wrong = request.operation == .read(28, 2) ? UInt64(5) : nil
        capture.receive(channel: request.channel & 0x7fff, payload: reply(request, readback: wrong), at: now + 0.01)
        if request.operation == .streams(false) { off = true }
        now += 0.02
    }
    #expect(off && capture.status.phase == .finished)
    #expect(!capture.status.restorationVerified)
    #expect(capture.status.problem?.contains("readback") == true)
}

@Test func cancellationBeforeMutationStillStopsSubscriptionAndIgnoresStaleReplies() throws {
    let capture = BandModelCapture()
    try capture.start(at: 0)
    let old = try #require(capture.next(at: 0))
    capture.restore(at: 0.1)
    let stop = try #require(capture.next(at: 0.1))
    #expect(stop.operation == .streams(false))
    #expect(!capture.receive(channel: old.channel, payload: reply(old), at: 0.11))
    #expect(capture.pending?.id == stop.id)
    capture.receive(channel: stop.channel, payload: reply(stop), at: 0.12)
    _ = capture.next(at: 0.13)
    #expect(capture.status.restorationVerified)
}

@Test func timeoutAfterModelWriteAttemptsRestorationWithBoundedFailure() throws {
    let capture = BandModelCapture()
    try capture.start(at: 0)
    var time = 0.0
    while let request = capture.next(at: time) {
        if request.operation == .write(28, 5) { break }
        capture.receive(channel: request.channel, payload: reply(request), at: time + 0.01)
        time += 0.02
    }
    let restoring = try #require(capture.next(at: time + 6))
    #expect(restoring.operation == .write(28, 2))
    #expect(capture.status.phase == .restoring)
    _ = capture.next(at: time + 50)
    #expect(capture.status.phase == .finished && !capture.status.restorationVerified)
}

@Test func recoveryOnANewConnectionChecksSchemaThenWritesAndReadsNormalSettings() throws {
    let capture = BandModelCapture()
    try capture.recoverNormalMode(at: 0)
    var seen: [BandModelCapture.Operation] = [], now = 0.0
    while let request = capture.next(at: now) {
        seen.append(request.operation)
        capture.receive(channel: request.channel, payload: reply(request), at: now + 0.01)
        now += 0.02
    }
    #expect(seen == [.claim, .info(27), .info(28), .snapshot(27), .snapshot(28), .write(28, 2), .write(27, 0),
                     .read(28, 2), .read(27, 0), .config, .streams(false)])
    #expect(capture.status.restorationVerified && !capture.status.active)
    #expect(!capture.streamWanted)
}

@Test(arguments: [true, false]) func recoveryNeverWritesAfterRejectedOrTimedOutSchemaCheck(rejected: Bool) throws {
    let capture = BandModelCapture()
    try capture.recoverNormalMode(at: 0)
    let claim = try #require(capture.next(at: 0))
    capture.receive(channel: claim.channel, payload: reply(claim), at: 0.01)
    let info = try #require(capture.next(at: 0.02))
    if rejected {
        capture.receive(channel: info.channel, payload: BandWire.field(1, info.id) + BandWire.field(2, 2), at: 0.03)
    }
    var now = 6.0
    while let request = capture.next(at: now) {
        guard case .info = request.operation else { Issue.record("Unexpected setting access"); return }
        capture.receive(channel: request.channel, payload: reply(request), at: now)
        now += 0.1
    }
    #expect(capture.status.phase == .finished && !capture.status.restorationVerified)
}

@Test(arguments: [(19, 20), (8, 4)]) func discoversControlsByNameAndRestoresThem(ids: (Int, Int)) throws {
    let (c, m) = ids
    let field = c == 19 ? 4 : 11
    let capture = BandModelCapture()
    var now = 0.0
    func drain() throws -> [BandModelCapture.Operation] {
        var seen: [BandModelCapture.Operation] = []
        while let r = capture.next(at: now) {
            seen.append(r.operation)
            if case .write(let id, let value) = r.operation {
                let body = try ProtoFields(ProtoFields(r.payload(streams: Data())).bytes(14))
                let write = try ProtoFields(body.bytes(3))
                #expect(try write.requiredInteger(1) == UInt64(id))
                #expect(try ProtoFields(write.bytes(id == c ? 7 : field - 1)).integer(1) == value)
            }
            capture.receive(channel: r.channel, payload: reply(r, count: 27, collection: c, model: m, modelField: field), at: now)
            now += 0.01
        }
        return seen
    }
    try capture.start(at: now)
    let setup = try drain()
    #expect(setup.suffix(7) == [.snapshot(c), .snapshot(m), .write(c, 1), .write(m, 5), .read(c, 1), .read(m, 5), .config])
    for i in 0..<5 { capture.receive(try sample(sequence: UInt64(i)), at: now) }
    _ = capture.next(at: now)
    #expect(capture.status.phase == .ready)
    capture.restore(at: now)
    let expected: [BandModelCapture.Operation] = [.write(m, 2), .write(c, 0), .read(m, 2), .read(c, 0), .config, .streams(false)]
    #expect(try drain() == expected)
    #expect(capture.status.restorationVerified)
    try capture.recoverNormalMode(at: now)
    #expect(try drain().suffix(6) == expected[...])
    #expect(capture.status.restorationVerified)
}

@Test(arguments: [false, true]) func unknownModelFormatNeverWrites(recovery: Bool) throws {
    let capture = BandModelCapture()
    if recovery { try capture.recoverNormalMode(at: 0) } else { try capture.start(at: 0) }
    var now = 0.0
    while let r = capture.next(at: now) {
        if case .write = r.operation { Issue.record("Unexpected write"); return }
        capture.receive(channel: r.channel, payload: reply(r, modelField: 12), at: now)
        now += 0.01
    }
    #expect(capture.status.problem?.contains("Unknown handwriting") == true)
    #expect(capture.status.phase == .finished)
}

@Test func waitingStatusReportsOnlyFormatAndCount() throws {
    let capture = BandModelCapture()
    try prepare(capture)
    capture.noteInput(kind: 0x0200020c, payload: try sample(sequence: 123456).payload)
    _ = capture.next(at: 3)
    #expect(capture.status.message.contains("P3·400B"))
    #expect(!capture.status.message.contains("123456"))
    #expect(capture.status.phase == .preparing)
    #expect(restored(capture, from: 4).last == .streams(false))
    #expect(capture.status.restorationVerified)
}

@Test func nativeWritingAndRestoration() throws {
    let capture = BandModelCapture()
    try capture.start(at: 0, native: true)
    #expect(capture.streamFields == [4])
    for op in [BandModelCapture.Operation.deviceState(4), .streams(true)] {
        let req = try #require(capture.next(at: 0.1))
        #expect(req.operation == op)
        #expect(capture.receive(channel: req.channel, payload: reply(req), at: 0.2))
    }
    for i in 0..<5 { capture.receive(try sample(sequence: UInt64(i)), at: 1) }
    _ = capture.next(at: 1.1)
    #expect(capture.status.phase == .ready)
    capture.restore(at: 2)
    #expect(restored(capture, from: 2) == [.deviceState(2), .streams(false)])
    #expect(capture.status.restorationVerified)
    try capture.recoverNormalMode(at: 4, native: true)
    #expect(restored(capture, from: 4) == [.deviceState(2), .streams(false)])
    #expect(capture.status.restorationVerified)
}
