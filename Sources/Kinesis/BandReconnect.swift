import Foundation
import KinesisCore

/// The Keychain account stays fixed even when CoreBluetooth changes its identifier.
struct BandReconnect {
    let account: String
    let name: String
    private let defaults: UserDefaults
    private(set) var target: UUID
    private var searchAt: TimeInterval?
    private var finishAt: TimeInterval?
    private var matches: Set<UUID> = []
    static func key(_ account: String) -> String { "verifiedPeripheral." + account }

    // Imported accounts have no native peripheral UUID. Keep their initial local
    // route distinct from the route verified by an authenticated input stream.
    static func hint(_ account: String) -> String { "importRoute." + account }
    static func localTarget(_ account: String, defaults: UserDefaults) -> UUID? {
        defaults.string(forKey: key(account)).flatMap(UUID.init(uuidString:))
            ?? defaults.string(forKey: hint(account)).flatMap(UUID.init(uuidString:))
            ?? UUID(uuidString: account)
    }

    init?(account: String, name: String, defaults: UserDefaults, now: TimeInterval, manual: UUID? = nil) {
        guard UUID(uuidString: account) != nil, let original = Self.localTarget(account, defaults: defaults) else { return nil }
        self.account = account
        self.name = name
        self.defaults = defaults
        target = manual ?? original
        if manual == nil, name.lowercased().hasPrefix("meta band "), name.count > 10 {
            searchAt = now + 5
        }
    }

    var canSearch: Bool { searchAt != nil || finishAt != nil }
    enum Step: Equatable { case wait, search, replace(UUID), noMatch, ambiguous }
    mutating func advance(at now: TimeInterval, failed: Bool = false) -> Step {
        if let searchAt, failed || now >= searchAt {
            self.searchAt = nil
            finishAt = now + 5
            return .search
        }
        guard let finishAt, now >= finishAt else { return .wait }
        self.finishAt = nil
        guard matches.count <= 1 else { return .ambiguous }
        guard let candidate = matches.first, candidate != target else { return .noMatch }
        target = candidate
        return .replace(candidate)
    }

    mutating func found(_ id: UUID, name: String) {
        if finishAt != nil, self.name.caseInsensitiveCompare(name) == .orderedSame { matches.insert(id) }
    }

    func remember(_ id: UUID, trusted: Bool, inputReady: Bool) {
        guard id == target, trusted, inputReady else { return }
        defaults.set(id.uuidString, forKey: Self.key(account))
    }
}
