import Foundation
import Testing
@testable import Kinesis

@Test func reconnectRemembersOnlyAuthenticatedInput() throws {
    let defaults = MemoryDefaults(), account = UUID().uuidString, next = UUID()
    func launch() throws -> BandReconnect {
        try #require(BandReconnect(account: account, name: "Meta Band TEST", defaults: defaults, now: 0))
    }
    var route = try launch()
    #expect(route.advance(at: 4) == .wait)
    #expect(route.advance(at: 5) == .search)
    route.found(UUID(), name: "Meta Band OTHER")
    route.found(next, name: "meta band test")
    route.found(next, name: "Meta Band TEST")
    #expect(route.advance(at: 9) == .wait)
    #expect(route.advance(at: 10) == .replace(next))
    route.remember(next, trusted: false, inputReady: true)
    route.remember(next, trusted: true, inputReady: false)
    route.remember(UUID(), trusted: true, inputReady: true)
    #expect(defaults.contents.isEmpty)
    route.remember(next, trusted: true, inputReady: true)
    let restarted = try launch()
    #expect(restarted.target == next)
    #expect(restarted.account == account)
    #expect(defaults.contents.count == 1)
    #expect(BandReconnect(account: UUID().uuidString, name: route.name, defaults: defaults, now: 0)?.target != next)
}

@Test func reconnectRejectsAmbiguousOrMissingCandidates() throws {
    for count in [0, 2] {
        let defaults = MemoryDefaults(), original = UUID()
        var route = try #require(BandReconnect(account: original.uuidString, name: "Meta Band TEST", defaults: defaults, now: 0))
        #expect(route.advance(at: 1, failed: true) == .search)
        for _ in 0..<count { route.found(UUID(), name: "Meta Band TEST") }
        #expect(route.advance(at: 6) == (count == 0 ? .noMatch : .ambiguous))
        #expect(route.target == original)
        #expect(!route.canSearch)
        #expect(defaults.contents.isEmpty)
    }
}
