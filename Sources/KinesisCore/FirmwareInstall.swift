// OTA wire format from 896kb band-core (MIT, Packaging/LICENSE-band-core).
import CryptoKit
import Foundation

public struct VerifiedUpdate: Sendable {
    public let firmware, model: RecoveryFile
    public init(firmware: RecoveryFile, model: RecoveryFile) throws {
        guard firmware.item == .firmware, model.item == .model else { throw BandProtocolError("Wrong package") }
        self.firmware = firmware
        self.model = model
    }
}

public enum InstallAction: Sendable { case stage, commit, batch, resumeML }

extension FirmwareStatus {
    // Replacement actions require separate approval for this exact target.
    public func permits(_ action: InstallAction) -> Bool {
        if action == .resumeML { return installAction == .commit && model == RecoveryFile.version }
        if action != .batch { return installAction == action }
        return installAction == .stage || (installAction == .commit && model == RecoveryFile.version)
    }

    public var needsUpdateKey: Bool { keyVersion != 20 }
    public var installAction: InstallAction? {
        guard active == 770435744, device == 0, reason == 0 else { return nil }
        if state == 1, staged == active || staged == nil || staged == 0 { return .stage }
        if state == 3, staged == RecoveryFile.version, !needsUpdateKey { return .commit }
        return nil
    }
}

/// Each job requires separate user confirmation. Transfer cannot fall through to Commit.
struct FirmwareInstall {
    enum Step { case status, discard, checkIdle, key, checkKey, start, info, chunk, verify, checkStage, checkResume, resume, commit, done }
    private var step = Step.status
    private var mlRecovery: TransferRecovery?
    var details: RecoveryDetails? { mlRecovery?.details }
    private let expected: FirmwareStatus
    private let action: InstallAction
    private(set) var checks: [RecoveryItem: FileVerification] = [:]
    private(set) var report: [String] = []
    var phase: String {
        let item = index == 0 ? "FW" : "ML"
        switch step {
        case .start, .info, .chunk, .verify: return "\(item) \(step)"
        default: return String(describing: step)
        }
    }
    private let items: [Data]
    private var wrapped: Data?
    private var index = 0
    private var offset = 0
    private var transferID: UInt64 { UInt64(index + 1) }
    private var itemInfo: Data {
        BandWire.field(1, index == 0 ? 0 : 2) + BandWire.field(2, RecoveryFile.version)
    }
    private(set) var progress = RecoveryProgress.checking
    var commitSent: Bool { step == .commit }

    init(expected: FirmwareStatus, action: InstallAction, firmware: Data, model: Data, wrapped: Data?) throws {
        guard expected.permits(action), !firmware.isEmpty, !model.isEmpty,
              !expected.needsUpdateKey || (16...512).contains(wrapped?.count ?? 0) else {
            throw BandProtocolError("Update prerequisites not met")
        }
        self.expected = expected
        self.action = action
        // An aborted update may leave its ML version visible. Verify both package items.
        self.items = [firmware, model]
        self.wrapped = wrapped
    }

    private mutating func ota(_ next: Step, _ tag: Int, _ data: Data = Data()) -> Data {
        step = next
        return BandWire.field(7, BandWire.field(tag, data))
    }
    private mutating func start() -> Data {
        offset = 0
        let body = BandWire.field(1, itemInfo) + BandWire.field(2, UInt64(items[index].count))
            + BandWire.field(3, 0) + BandWire.field(4, 0)
        return ota(.start, 2, body)
    }
    private mutating func verify() -> Data {
        ota(.verify, 3, BandWire.field(1, itemInfo))
    }
    private mutating func accepted(_ reply: ProtoFields, _ tag: Int) throws {
        let response = try ProtoFields(reply.bytes(8))
        if (action == .batch || action == .resumeML) && tag != 1 && response.contains(tag) && response.contains(1) {
            throw BandProtocolError("Ambiguous OTA result")
        }
        let code: UInt64
        if step == .verify {
            code = try fileVerificationCode(response)
        } else {
            let message = try ProtoFields(response.bytes(response.contains(tag) ? tag : 1))
            code = try ProtoFields(message.bytes(1)).integer(1)
        }
        report.append("\(phase) #\(code)")
        let item: RecoveryItem = index == 0 ? .firmware : .model
        if step == .verify {
            checks[item] = FileVerification(verifyCode: code)
        } else if step == .start && code != 0 {
            if code == 202 && item == .model && expected.model == RecoveryFile.version {
                checks[item] = .matchingVersionRejected
            } else {
                checks[item] = code == 205 ? .unavailable : .rejected(code)
            }
        }
        guard code == 0 else { throw BandProtocolError("Band refused OTA step") }
    }

    mutating func next(_ reply: ProtoFields) throws -> Data? {
        do {
            return try advance(reply)
        } catch {
            // Even a late success cannot restart a refused batch.
            if action == .batch || action == .resumeML || action == .commit { step = .done }
            throw error
        }
    }

    // TransferRecovery has no path to Start or Commit for a non-nil item.
    private mutating func resumeModel(_ reply: ProtoFields) throws -> Data? {
        guard var job = mlRecovery else { throw BandProtocolError("Missing ML recovery") }
        defer {
            mlRecovery = job
            checks[.model] = job.checks[.model]
        }
        let command = try job.next(reply)
        progress = job.progress
        if command == nil { step = .done }
        return command
    }

    private mutating func advance(_ reply: ProtoFields) throws -> Data? {
        let failed = BandProtocolError("Unexpected update response")
        if step == .resume { return try resumeModel(reply) }
        let rpc = try reply.requiredInteger(2)
        guard rpc == 1 else {
            report.append("\(phase) RPC #\(rpc)")
            throw failed
        }
        switch step {
        case .status:
            guard try FirmwareStatus(response: reply) == expected else { throw failed }
            report.append("status S\(expected.state)")
            if action == .commit { return verify() }
            if (action == .batch || action == .resumeML) && expected.state == 3 {
                return ota(.discard, 5)
            }
            if expected.needsUpdateKey {
                guard let key = wrapped else { throw failed }
                wrapped = nil
                return ota(.key, 6, BandWire.field(1, 20) + BandWire.field(2, 0) + BandWire.field(3, key))
            }
            return start()
        case .discard:
            try accepted(reply, 1)
            return ota(.checkIdle, 1)
        case .checkIdle:
            let idle = try FirmwareStatus(response: reply)
            report.append("checkIdle S\(idle.state)")
            guard idle.installAction == .stage, !idle.needsUpdateKey else { throw failed }
            return start()
        case .key:
            try accepted(reply, 1)
            return ota(.checkKey, 1)
        case .checkKey:
            let status = try FirmwareStatus(response: reply)
            report.append("checkKey S\(status.state)")
            guard status.model == expected.model, status.installAction == .stage, !status.needsUpdateKey else { throw failed }
            return start()
        case .start:
            try accepted(reply, 1)
            // The transport uses MD5 as its file ID. SHA-256 pins both images before this job.
            let data = items[index]
            let info = BandWire.field(1, Data(Insecure.MD5.hash(data: data)))
                + BandWire.field(2, UInt64(data.count)) + BandWire.field(3, 1) + BandWire.field(4, transferID)
            step = .info
            return BandWire.field(9, BandWire.field(1, info))
        case .info:
            let info = try ProtoFields(ProtoFields(reply.bytes(10)).bytes(1))
            let state = try info.requiredInteger(1)
            report.append("\(phase) S\(state)")
            // TransferInfo state 3 means all bytes are present, not that verification succeeded.
            if state == 3 {
                offset = items[index].count
                return verify()
            }
            guard state == 1 || state == 2, try info.requiredInteger(2) >= 950,
                  let position = try Int(exactly: info.integer(3)), position <= items[index].count,
                  state == 2 || position == 0 else { throw failed }
            offset = position
        case .chunk:
            let bulk = try ProtoFields(reply.bytes(10))
            if bulk.contains(3) {
                report.append("\(phase) NACK")
                throw failed
            }
            let ack = try ProtoFields(bulk.bytes(2))
            guard try ack.requiredInteger(1) == transferID, try ack.integer(2) == UInt64(offset) else { throw failed }
            offset = min(offset + 950, items[index].count)
        case .verify:
            try accepted(reply, 3)
            if action == .resumeML {
                guard index == 0, checks[.firmware] == .verified else { throw failed }
                return ota(.checkResume, 1)
            }
            if index + 1 < items.count {
                index = 1
                return action == .commit ? verify() : start()
            }
            if action == .stage { return ota(.checkStage, 1) }
            guard checks[.firmware] == .verified, checks[.model] == .verified else { throw failed }
            progress = .committing
            return ota(.commit, 4, BandWire.field(1, 0))
        case .checkResume:
            let status = try FirmwareStatus(response: reply)
            report.append("checkResume S\(status.state)")
            guard action == .resumeML, status.canResume, status.reason == 0,
                  status.active == expected.active, status.model == RecoveryFile.version else { throw failed }
            // Consume the fresh status immediately. Transfer ID 1 belonged to firmware.
            mlRecovery = TransferRecovery(previous: status, item: .model, bytes: items[1], transferID: 2)
            step = .resume
            return try resumeModel(reply)
        case .resume: throw failed
        case .checkStage:
            let status = try FirmwareStatus(response: reply)
            report.append("checkStage S\(status.state)")
            guard status.canVerifyPair || status.installAction == .commit else { throw failed }
            progress = status.state == 3 ? .verified : .verification(firmware: 0, model: 0)
            step = .done
            return nil
        case .commit:
            try accepted(reply, 4)
            progress = .restarting
            step = .done
            return nil
        case .done: throw failed
        }
        let data = items[index]
        let completed = (index == 0 ? 0 : items[0].count) + offset
        progress = .sending(100 * completed / (items.reduce(0) { $0 + $1.count }))
        if offset == data.count {
            report.append("\(phase) ACK")
            return verify()
        }
        let part = data.subdata(in: offset..<min(offset + 950, data.count))
        step = .chunk
        return BandWire.field(9, BandWire.field(2, BandWire.field(1, transferID)
            + BandWire.field(2, UInt64(offset)) + BandWire.field(3, part)))
    }
}
