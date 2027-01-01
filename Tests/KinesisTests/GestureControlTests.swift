import Foundation
import Testing
@testable import KinesisCore
@testable import Kinesis

@Test @MainActor func independentDialsKeepOldMappingsAndSeparateReleaseFromHold() async {
    let defaults = MemoryDefaults(), connection = RecordedConnection(), controls = RecordingControls()
    defaults.set("brightness", forKey: "dialTarget")
    defaults.set(["middleHold": "playPause"], forKey: "tapMappings")
    defaults.set(true, forKey: "setupCompleted")
    var now = 100.0
    let model = BandModel(defaults: defaults, connection: connection, controls: controls,
                          sessionStore: SavedSessionStore(), clock: { now })
    #expect(model.indexDial.target == .brightness && model.middleDial.target == .none)
    model.middleDial.target = .scroll
    model.middleDial.sensitivity = 2
    model.middleDial.reversed = true
    model.selectedAddress = "test-band"
    model.connect()
    connection.send(.connected)
    connection.send(.heartbeat)
    connection.send(.handedness(.right))
    model.toggleControls()
    func send(_ event: BandEvent.Payload) { connection.send(event, at: now) }
    func gesture(_ seq: UInt64, _ action: String, _ derived: String = "unknown") {
        send(.gesture(BandGesture(sequence: seq, timestampUs: seq, finger: "middle", action: action,
                                  derivedAction: derived, receivedAt: now)))
    }
    send(.dialState(.middle))
    gesture(1, "press", "buttonHold")
    #expect(controls.actions.isEmpty)
    send(.dialTurn(1))
    gesture(2, "release")
    send(.dialState(nil))
    gesture(3, "tap")
    #expect(controls.actions == [.scrollUp])
    now += 1
    send(.dialState(.middle))
    gesture(4, "press", "buttonHold")
    gesture(5, "release", "buttonHoldRelease")
    send(.dialState(nil))
    #expect(controls.actions == [.scrollUp, .playPause])
    now += 1
    send(.dialState(.middle))
    gesture(6, "press", "buttonHold")
    send(.dialState(nil)) // lost gyro
    gesture(7, "release")
    send(.dialState(.index))
    send(.dialTurn(2))
    #expect(controls.actions == [.scrollUp, .playPause, .brightnessUp])
    await model.shutdown()
    let restored = BandModel(defaults: defaults, connection: RecordedConnection(), controls: controls,
                             sessionStore: SavedSessionStore())
    #expect(restored.indexDial.target == .brightness && !restored.indexDial.reversed)
    #expect(restored.middleDial.target == .scroll && restored.middleDial.reversed)
    #expect(restored.middleDial.sensitivity == 2 && restored.indexDial.sensitivity == 1)
    await restored.shutdown()
}
