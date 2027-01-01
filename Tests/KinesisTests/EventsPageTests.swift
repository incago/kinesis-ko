import AppKit
import Combine
import SwiftUI
import Testing
import KinesisCore
@testable import Kinesis

private func packet(_ sequence: UInt64, finger: String = "index", action: String = "press",
                    derived: String = "unknown", synthetic: Bool = false, time: Double = 100) -> BandGesture {
    BandGesture(sequence: sequence, timestampUs: sequence, finger: finger, action: action,
                derivedAction: derived, synthetic: synthetic, receivedAt: time)
}

@Test @MainActor func eventPageReceivesPacketsBeforeGestureFiltering() async {
    let defaults = MemoryDefaults(), connection = RecordedConnection(), controls = RecordingControls()
    defaults.set(true, forKey: "setupCompleted")
    let model = BandModel(defaults: defaults, connection: connection, controls: controls,
                          sessionStore: SavedSessionStore(), clock: { 100 })
    model.selectedAddress = "test-band"
    model.connect()
    connection.send(.connected)
    connection.send(.heartbeat)
    connection.send(.handedness(.right))
    connection.send(.gesture(packet(0)))
    var feed = GestureFeed()
    let subscription = model.incomingGestures.sink { feed.receive($0) }
    #expect(feed.entries.isEmpty)
    let keys = Set(defaults.contents.keys)
    let tap = packet(1, action: "tap", derived: "singleTap")
    connection.send(.gesture(tap))
    connection.send(.gesture(tap))
    connection.send(.gesture(packet(2, action: "partialClick")))
    connection.send(.gesture(packet(3, finger: "unrecognized:7", action: "unrecognized:23", synthetic: true)))
    connection.send(.gesture(packet(4, finger: "middle", action: "doubletap", time: 97)))
    #expect(feed.entries.map(\.message.sequence) == [4, 3, 2, 1, 1])
    #expect(feed.entries.map(\.message.action) == ["doubletap", "unrecognized:23", "partialClick", "tap", "tap"])
    #expect(feed.entries[1].message.synthetic)
    #expect(feed.entries.last?.message.derivedAction == "singleTap")
    #expect(model.gestureCount == 1 && !connection.rawEMGMode && !model.controlsEnabled)
    #expect(controls.actions.isEmpty)
    #expect(Set(defaults.contents.keys).subtracting(keys).isSubset(of: ["totalGestureCount"]))
    subscription.cancel()
    connection.send(.gesture(packet(5)))
    #expect(feed.count == 5)
    await model.shutdown()
}

@Test func eventListFiltersStoredPacketsAndSkipsPausedInput() {
    var feed = GestureFeed()
    for sequence in 0...100 { feed.receive(packet(UInt64(sequence))) }
    #expect(feed.count == 101 && feed.entries.count == 100)
    #expect(feed.entries.last?.message.sequence == 1)
    feed.filter = .other
    #expect(feed.visible.isEmpty)
    feed.receive(packet(101, finger: "notApplicable"))
    feed.receive(packet(102, finger: "thumb"))
    feed.receive(packet(103, finger: "middle"))
    feed.receive(packet(104, finger: "unrecognized:12"))
    #expect(feed.visible.map(\.message.sequence) == [104, 101])
    feed.filter = .middle
    #expect(feed.visible.map(\.message.sequence) == [103])
    feed.paused = true
    feed.receive(packet(105, finger: "middle"))
    #expect(feed.count == 105 && feed.visible.count == 1)
    feed.clear()
    #expect(feed.entries.isEmpty && feed.count == 0 && feed.paused)
    feed.paused = false
    feed.receive(packet(106, finger: "middle"))
    #expect(feed.visible.first?.message.sequence == 106)
}

@Test @MainActor func eventControlsFitMinimumWidthInBothLanguages() throws {
    #expect(!AppPage.events.developer)
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let width = WorkspaceSize.minimum.width - WorkspaceSize.sidebar - 1 - 64
    for language in AppLanguage.allCases {
        let url = root.appendingPathComponent("Packaging/\(language.rawValue).lproj/Localizable.strings")
        let data = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let strings = try #require(data as? [String: String])
        func measure(_ key: String, size: CGFloat = 13) throws -> CGFloat {
            let title = try #require(strings[key])
            return (title as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: size, weight: .semibold)]).width
        }
        let tray = try GestureFeed.Filter.allCases.map { try measure($0.rawValue) + 34 }.reduce(16, +)
        let buttons = try max(measure("pause list"), measure("resume list")) + measure("clear") + 72 + 24 + 24
        #expect(tray + buttons <= width)
        let status = try max(measure("display paused"), measure("waiting for band"), measure("listening"))
        let header = try measure("live band events", size: 26)
        #expect(header + status + 120 < width)
        for key in ["received", "finger", "action", "derived action", "synthetic"] {
            let label = try measure(key)
            #expect(label <= 98)
        }
    }

    var feed = GestureFeed()
    feed.receive(packet(1, finger: "notApplicable", action: "partialRelease", derived: "buttonHoldRelease"))
    let view = NSHostingView(rootView: EventColumns(entry: feed.entries.first, newest: true).frame(width: width))
    #expect(view.fittingSize.height < 42)
}
