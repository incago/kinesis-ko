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

    init?(account: String, name: String, defaults: UserDefaults, now: TimeInterval, manual: UUID? = nil) {
        guard let original = UUID(uuidString: account) else { return nil }
        self.account = account
        self.name = name
        self.defaults = defaults
        target = manual ?? defaults.string(forKey: Self.key(account)).flatMap(UUID.init(uuidString:)) ?? original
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
