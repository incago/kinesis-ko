// Recovery subset of 896kb band-core ota.rs (MIT, Packaging/LICENSE-band-core).
import Foundation
import CryptoKit

public enum RecoveryItem: UInt64, Sendable {
    case firmware = 0, model = 2
    public var path: String { self == .firmware ? "FW/fw_blob.bin" : "ML/ml_blob.bin" }
    var digest: String {
        self == .firmware ? "9b1d4eb8ee88e7ac414397cbf1b3144214d57e8423692d8e6b861c91164e7e6b"
            : "65ecc45f8e63337de7b9a80137c2be9b1e1ec53a6dbfbe2cfe245f91e22b7974"
    }
}

public struct RecoveryFile: Sendable {
    public static let version: UInt64 = 1107599527
    let item: RecoveryItem
    let data: Data
    public init(item: RecoveryItem, bytes: Data) throws {
        guard SHA256.hash(data: bytes).map({ String(format: "%02x", $0) }).joined() == item.digest else {
            throw BandProtocolError("Package mismatch")
        }
        self.item = item
        data = bytes
    }
}

// A generic rejection carries useful diagnostics, but only a dedicated
// verification response with a result can establish success.
func fileVerificationCode(_ response: ProtoFields) throws -> UInt64 {
    let dedicated = response.contains(3)
    guard response.fieldNumbers == [dedicated ? 3 : 1] else {
        throw BandProtocolError("Ambiguous file verification reply")
    }
    let message = try ProtoFields(response.bytes(dedicated ? 3 : 1))
    let result = try ProtoFields(message.bytes(1))
    // Protobuf omits the default zero in an empty Result inside VerifyResponse.
    // Missing Result or unknown fields without a code are not equivalent.
    let code = try dedicated && result.fieldNumbers.isEmpty ? UInt64(0) : result.requiredInteger(1)
    guard dedicated || code != 0 else { throw BandProtocolError("Missing file verification reply") }
    return code
}

public enum FileVerification: Sendable, Equatable {
    case verified, matchingVersion, matchingVersionRejected, unavailable, unknown
    case rejected(UInt64)

    public init(verifyCode: UInt64) {
        switch verifyCode {
        case 0: self = .verified
        case 205: self = .unavailable
        default: self = .rejected(verifyCode)
        }
    }
}

public enum RecoveryProgress: Sendable, Equatable {
    case verification(firmware: UInt64, model: UInt64)
    case checking, sending(Int), verified, cancelled, stopped, committing, restarting, unconfirmed, installed
    public var busy: Bool {
        switch self { case .checking, .sending, .committing, .restarting: true; default: false }
    }
}

extension FirmwareStatus {
    public var canVerifyPair: Bool {
        device == 0 && (state == 2 || state == 3) && active == 770435744 &&
            staged == RecoveryFile.version && model == RecoveryFile.version && keyVersion == 20
    }
    public var canCancel: Bool { device == 0 && (state == 2 || state == 3) }
    public var canResume: Bool {
        state == 2 && device == 0 && staged == RecoveryFile.version && keyVersion == 20
            && active != nil && active != staged
    }
}

// Session-local transfer metadata. No payload, device ID or sensor samples.
public struct RecoveryDetails: Sendable, Equatable {
    public enum Phase: Sendable { case status, info, chunk, verify, confirm, complete }
    public let item: RecoveryItem
    public let total: Int?
    public let transferID: UInt64?
    public private(set) var responseFields: [String] = []
    public internal(set) var bufferBytes: UInt64?
    public private(set) var nackReason: String?
    public private(set) var embeddedVerifyError: UInt64?
    public private(set) var replyStatus: UInt64?
    public internal(set) var phase = Phase.status
    public internal(set) var transferState: UInt64?
    public internal(set) var reportedOffset: UInt64?
    public internal(set) var received: Int?
    public internal(set) var verifyCode: UInt64?
    public internal(set) var rpcError: UInt64?
    public internal(set) var otaError: UInt64?
    public internal(set) var timeout = false
    public internal(set) var nack = false

    // Best effort only. Rejected replies never advance the confirmed offset.
    fileprivate mutating func inspect(_ reply: ProtoFields) {
        replyStatus = try? reply.requiredInteger(2)
        responseFields = ["RPC \(reply.fieldNumbers)"]
        func child(_ parent: ProtoFields, _ tag: Int, _ path: String) -> ProtoFields? {
            guard parent.contains(tag) else { return nil }
            let body = try? ProtoFields(parent.bytes(tag))
            responseFields.append(path + " " + (body.map { String(describing: $0.fieldNumbers) } ?? "?"))
            return body
        }
        if let bulk = child(reply, 10, "10") {
            if phase == .info, let info = child(bulk, 1, "10.1") {
                transferState = try? info.requiredInteger(1)
                bufferBytes = try? info.requiredInteger(2)
                reportedOffset = try? info.requiredInteger(3)
            }
            nack = bulk.contains(3)
            if let refusal = child(bulk, 3, "10.3"), let data = try? refusal.bytes(2),
               data.count <= 512, let text = String(data: data, encoding: .utf8),
               text.rangeOfCharacter(from: .controlCharacters) == nil, !text.isEmpty {
                nackReason = String(text.prefix(160))
            }
        }
        if let ota = child(reply, 8, "8") {
            for tag in [1, 3] {
                guard let body = child(ota, tag, "8.\(tag)"),
                      let result = child(body, 1, "8.\(tag).1"),
                      let code = try? result.requiredInteger(1), code != 0 else { continue }
                if tag == 1 { otaError = code } else { embeddedVerifyError = code }
            }
        }
    }
}

// Single outstanding request, with the session handling request IDs and deadlines.
// No Start, key installation, Commit or automatic Abort on errors.
struct TransferRecovery {
    enum Step { case status, info, chunk, verify, abort, confirm, inspectStatus, inspectFirmware, inspectModel, inspectResult, finished }
    private var step = Step.status
    private(set) var checks: [RecoveryItem: FileVerification] = [:]
    private(set) var details: RecoveryDetails?
    private var firmwareCode: UInt64?
    private var modelCode: UInt64?
    init(verifyOnly status: FirmwareStatus, modelOnly: Bool = false) {
        self.init(previous: status, item: modelOnly ? .model : nil, bytes: Data())
        step = .inspectStatus
    }
    private func check(_ item: RecoveryItem) -> Data {
        let target = BandWire.field(1, item.rawValue) + BandWire.field(2, RecoveryFile.version)
        return BandWire.field(7, BandWire.field(3, BandWire.field(1, target)))
    }
    private func verificationCode(_ reply: ProtoFields) throws -> UInt64 {
        try fileVerificationCode(ProtoFields(reply.bytes(8)))
    }
    private let previous: FirmwareStatus
    private let item: RecoveryItem?
    private let bytes: Data
    private let transferID: UInt64
    private var offset = 0
    private(set) var progress = RecoveryProgress.checking
    init(previous: FirmwareStatus, item: RecoveryItem?, bytes: Data, transferID: UInt64 = 1) {
        self.transferID = transferID
        self.previous = previous
        self.item = item
        self.bytes = bytes
        if let item {
            details = RecoveryDetails(item: item, total: bytes.isEmpty ? nil : bytes.count,
                                      transferID: bytes.isEmpty ? nil : transferID)
        }
    }

    mutating func next(_ reply: ProtoFields) throws -> Data? {
        do { return try advance(reply) }
        catch {
            if details != nil, step != .finished {
                details?.inspect(reply)
                step = .finished
            }
            throw error
        }
    }

    private mutating func advance(_ reply: ProtoFields) throws -> Data? {
        let error = BandProtocolError("Recovery stopped. Check the band status.")
        guard step != .finished else { throw error }
        let rpc = try reply.requiredInteger(2)
        guard rpc == 1 else {
            details?.rpcError = rpc
            throw error
        }
        if details != nil, reply.contains(8) {
            let ota = try ProtoFields(reply.bytes(8))
            if ota.contains(3), step != .verify || ota.contains(1) { throw error }
            if ota.contains(1) {
                let result = try ProtoFields(ProtoFields(ota.bytes(1)).bytes(1))
                let code = try result.integer(1)
                if code != 0 {
                    details?.otaError = code
                    if step == .verify, let item {
                        details?.verifyCode = code
                        checks[item] = FileVerification(verifyCode: code)
                    }
                    throw error
                }
            }
        }
        switch step {
        case .inspectStatus:
            guard previous.canVerifyPair, try FirmwareStatus(response: reply) == previous else { throw error }
            if item == .model {
                guard previous.state == 3, previous.reason == 0 else { throw error }
                step = .verify
                details?.phase = .verify
                return check(.model)
            }
            step = .inspectFirmware
            return check(.firmware)
        case .inspectFirmware:
            let code = try verificationCode(reply)
            firmwareCode = code
            checks[.firmware] = FileVerification(verifyCode: code)
            step = .inspectModel
            return check(.model)
        case .inspectModel:
            let code = try verificationCode(reply)
            modelCode = code
            checks[.model] = FileVerification(verifyCode: code)
            step = .inspectResult
            return BandWire.field(7, BandWire.field(1, Data()))
        case .inspectResult:
            guard let firmwareCode, let modelCode, try FirmwareStatus(response: reply).active == previous.active else { throw error }
            progress = .verification(firmware: firmwareCode, model: modelCode)
            step = .finished
            return nil
        case .finished: throw error
        case .status:
            let status = try FirmwareStatus(response: reply)
            guard status == previous, status.canCancel else { throw error }
            guard item != nil else {
                step = .abort
                return BandWire.field(7, BandWire.field(5, Data()))
            }
            guard status.canResume, !bytes.isEmpty else { throw error }
            step = .info
            details?.phase = .info
            // Protocol file identifier only. Package integrity is checked with SHA-256.
            let info = BandWire.field(1, Data(Insecure.MD5.hash(data: bytes)))
                + BandWire.field(2, UInt64(bytes.count)) + BandWire.field(3, 1) + BandWire.field(4, transferID)
            return BandWire.field(9, BandWire.field(1, info))
        case .info:
            let bulk = try ProtoFields(reply.bytes(10))
            if bulk.contains(3) { details?.nack = true; throw error }
            let info = try ProtoFields(bulk.bytes(1))
            let state = try info.requiredInteger(1)
            details?.transferState = state
            details?.bufferBytes = try? info.requiredInteger(2)
            if info.contains(3) { details?.reportedOffset = try info.requiredInteger(3) }
            if state == 3 {
                offset = bytes.count
            } else {
                guard state == 2, try info.requiredInteger(2) >= 950,
                      let start = try Int(exactly: info.requiredInteger(3)), start > 0, start <= bytes.count else { throw error }
                offset = start
            }
        case .chunk:
            let response = try ProtoFields(reply.bytes(10))
            if response.contains(3) { details?.nack = true; throw error }
            let ack = try ProtoFields(response.bytes(2))
            if ack.contains(1), try ack.requiredInteger(1) != transferID { throw error }
            guard try ack.requiredInteger(2) == UInt64(offset) else { throw error }
            offset = min(offset + 950, bytes.count)
        case .verify, .abort:
            let response = try ProtoFields(reply.bytes(8))
            let code = try step == .verify ? fileVerificationCode(response)
                : ProtoFields(ProtoFields(response.bytes(1)).bytes(1)).integer(1)
            if step == .verify, let item {
                details?.verifyCode = code
                checks[item] = FileVerification(verifyCode: code)
            }
            guard code == 0 else { throw error }
            step = .confirm
            details?.phase = .confirm
            return BandWire.field(7, BandWire.field(1, Data()))
        case .confirm:
            let status = try FirmwareStatus(response: reply)
            guard status.device == 0, status.active == previous.active else { throw error }
            if item == nil {
                guard status.state == 1 else { throw error }
                progress = .cancelled
            } else {
                guard status.state == 3, status.staged == RecoveryFile.version else { throw error }
                details?.phase = .complete
                progress = .verified
            }
            step = .finished
            return nil
        }
        guard let item else { throw error }
        details?.received = offset
        progress = .sending(offset * 100 / bytes.count)
        if offset == bytes.count {
            step = .verify
            details?.phase = .verify
            let info = BandWire.field(1, item.rawValue) + BandWire.field(2, RecoveryFile.version)
            return BandWire.field(7, BandWire.field(3, BandWire.field(1, info)))
        }
        step = .chunk
        details?.phase = .chunk
        let chunk = BandWire.field(1, transferID) + BandWire.field(2, UInt64(offset))
            + BandWire.field(3, bytes.subdata(in: offset..<min(bytes.count, offset + 950)))
        return BandWire.field(9, BandWire.field(2, chunk))
    }
}
