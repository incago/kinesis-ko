// Wire format references: 896kb band-core (MIT, Packaging/LICENSE-band-core).
import Foundation

/// For the current connection only. Never include the serial in a UI or log message.
public struct FirmwareDevice: Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let serial: String
    public let software: String
    public let revision: String
    public let handwriting: Bool?
    // Connection snapshot, before the ACTIVE request. Never persisted or logged.
    public private(set) var startupModelID: String?
    public private(set) var modelIDs: [String] = []
    public private(set) var incompleteInventory = false
    public var description: String { "FirmwareDevice(software: \(software))" }
    public var debugDescription: String { description }

    static func find(_ fields: ProtoFields, depth: Int = 0) -> Self? {
        func string(_ tag: Int) -> String? {
            guard let b = try? fields.bytes(tag), (1...96).contains(b.count),
                  b.allSatisfy({ (33...126).contains($0) }) else { return nil }
            return String(data: b, encoding: .ascii)
        }
        if let serial = string(6), (4...64).contains(serial.count), serial.allSatisfy({ $0.isLetter || $0.isNumber }),
           let revision = string(2), let software = string(3), UInt64(software) != nil {
            func modelID(_ bytes: Data) -> String? {
                guard (1...192).contains(bytes.count), bytes.allSatisfy({ (33...126).contains($0) }),
                      let value = String(data: bytes, encoding: .ascii), !value.contains(serial) else { return nil }
                return value
            }
            let active = (try? fields.bytes(5)).flatMap(modelID)
            let models = fields.byteValues(10).compactMap(modelID)
            let partial = models.count != fields.count(10)
            let hasHW = active?.hasPrefix("hw_") == true || models.contains { $0.hasPrefix("hw_") }
            var device = Self(serial: serial, software: software, revision: revision,
                              handwriting: hasHW ? true : (partial || models.isEmpty ? nil : false))
            device.startupModelID = active
            device.modelIDs = models
            device.incompleteInventory = partial
            return device
        }
        guard depth < 3 else { return nil }
        for bytes in fields.byteValues() {
            if let child = try? ProtoFields(bytes), let device = find(child, depth: depth + 1) { return device }
        }
        return nil
    }
}

public struct FirmwareStatus: Sendable, Equatable {
    let keyVersion: UInt64
    public let state, device, reason: UInt64
    public let active, staged, model: UInt64?

    init(response: ProtoFields) throws {
        let body = try ProtoFields(ProtoFields(response.bytes(8)).bytes(2))
        guard body.contains(4) || body.contains(5) || body.contains(7) else {
            throw BandProtocolError("Missing OTA status")
        }
        keyVersion = try body.integer(6)
        state = try body.integer(4)
        device = try body.integer(3)
        reason = try body.integer(7)
        var versions = [UInt64: UInt64]()
        for bytes in body.byteValues(5) {
            let item = try ProtoFields(bytes)
            versions[try item.integer(1)] = try item.integer(2)
        }
        active = versions[0]
        staged = versions[1]
        model = versions[2]
    }
}
