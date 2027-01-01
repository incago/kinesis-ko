import AppKit
import Metal
import SceneKit
import SwiftUI
import Testing
import KinesisCore
@testable import Kinesis

@MainActor private final class StagedConnection: BandConnection {
    private var onEvent: ((BandEvent) -> Void)?
    private var onEnd: ((Error?) -> Void)?
    var rawEMGMode = false
    func setRawEMGEnabled(_ enabled: Bool) throws { rawEMGMode = enabled }
    func start(_ operation: BandOperation, onEvent: @escaping (BandEvent) -> Void,
               onEnd: @escaping (Error?) -> Void) throws {
        self.onEvent = onEvent
        self.onEnd = onEnd
    }
    func stop() {
        let end = onEnd
        onEnd = nil
        onEvent = nil
        end?(nil)
    }
    func setHandedness(_ hand: BandHand) throws {}
    func resumeCeremony(_ completion: CeremonyCompletion) throws {}
    func send(_ payload: BandEvent.Payload) { onEvent?(BandEvent(payload, at: 100)) }
}

private struct AllowedControls: MacControls {
    var trusted = true
    func requestAccess() {}
    func post(_ action: MacAction) throws {}
    var cursorLocation: CGPoint? { .zero }
    var displaySize: CGSize { CGSize(width: 1600, height: 1000) }
    func moveCursor(to point: CGPoint, dragging button: CGMouseButton?) throws -> CGPoint { point }
    func mouseButton(_ button: CGMouseButton, down: Bool, clicks: Int, at point: CGPoint?) throws {}
}

@MainActor private final class NoSession: MetaSessionStoring {
    var saved: MetaSession?
    func hasSavedSession() -> Bool { saved != nil }
    func saveSession(_ session: MetaSession) { saved = session }
    func restoreSession() -> MetaSession? { saved }
    func deleteSession() { saved = nil }
}

@Test @MainActor func workspaceHeadersShareOneHeight() {
    let width = WorkspaceSize.minimum.width - WorkspaceSize.sidebar - 1 - 64
    let headers = [
        AnyView(PageHeader("just you and your band.")),
        AnyView(PageHeader("a closer look.") { SectionLabel(text: "developer") }),
        AnyView(PageHeader("한글 자모 필기") {
            PillTray(options: [Choice(false, "English"), Choice(true, "한글")],
                     selection: true, select: { _ in }, label: "Language")
        })
    ]
    for header in headers {
        let size = NSHostingView(rootView: header.frame(width: width)).fittingSize
        #expect(size.height == WorkspaceSize.headerHeight)
    }
    #expect(WorkspaceSize.headerInset + WorkspaceSize.headerHeight / 2 == 23)
}

@Test @MainActor func pageSymbolsAreAvailable() {
    for page in AppPage.allCases {
        #expect(NSImage(systemSymbolName: page.symbol, accessibilityDescription: nil) != nil)
    }
}

@Test @MainActor func overviewKeepsAllTwelveGesturesWhenAssignmentsChange() async {
    let model = BandModel(defaults: MemoryDefaults(), connection: StagedConnection(),
                          controls: AllowedControls(), sessionStore: NoSession())
    let map = GestureMap(model: model)
    let original = map.entries.map(\.id)
    #expect(original.count == 12)
    #expect(Set(original) == Set(["left", "right", "up", "down", "indexTap", "middleTap",
                                  "indexDoubleTap", "middleDoubleTap", "indexHold", "middleHold",
                                  "index", "middle"]))

    model.mappings = [:]
    model.tapMappings = [:]
    model.indexDial.target = .none
    model.middleDial.target = .none
    #expect(map.entries.map(\.id) == original)
    #expect(map.entries.allSatisfy { $0.action == nil })

    model.mappings[.up] = .missionControl
    model.tapMappings[.indexHold] = .mute
    model.middleDial.target = .scroll
    #expect(map.entries.map(\.id) == original)
    #expect(map.entries.compactMap(\.action) == ["mission control", "mute / unmute", "scroll"])
    let size = WorkspaceSize.minimum
    let viewport = CGSize(width: size.width - WorkspaceSize.sidebar - 1, height: size.height)
    for language in AppLanguage.allCases {
        let page = OverviewPage(model: model, viewport: viewport)
            .frame(width: viewport.width - 64)
            .environment(\.locale, language.locale)
            .environment(\.handStandIn, NSImage(size: CGSize(width: 10, height: 10)))
            .environment(\.motionless, true)
        let height = NSHostingView(rootView: page).fittingSize.height
        #expect(height + WorkspaceSize.headerInset <= size.height)
    }
    await model.shutdown()
}

@Test @MainActor func hangulControlsFitSmallestWindow() {
    let lab = JamoLab()
    let width = WorkspaceSize.minimum.width - WorkspaceSize.sidebar - 1 - 64
    for mode in JamoLab.Mode.allCases {
        lab.mode = mode
        let view = NSHostingView(rootView: JamoPanel(lab: lab, ready: true, offline: false)
            .fixedSize(horizontal: true, vertical: true))
        #expect(view.fittingSize.width <= width)
    }
}

/// Draws the whole window in its main states, light and dark. It runs only
/// when KINESIS_RENDER_DIR names a directory. SceneKit and menus draw as
/// placeholders offscreen; everything else is what the app shows.
@Test @MainActor func windowStatesRenderForReview() throws {
    guard let directory = ProcessInfo.processInfo.environment["KINESIS_RENDER_DIR"] else { return }
    let band = "render-\(UUID().uuidString)"
    defer { BandIdentity.delete(for: band) }

    func model(paired: Bool, live: Bool, trusted: Bool = true, turning: Bool = false, emg: Bool = false) throws -> BandModel {
        let defaults = MemoryDefaults()
        defaults.set(true, forKey: "setupCompleted")
        defaults.set(1284, forKey: "totalGestureCount")
        if paired {
            defaults.set(try JSONEncoder().encode(BandDevice(address: band, name: "Meta Band 00BC")), forKey: "band")
            if !BandIdentity.exists(for: band) { try BandIdentity.generate(for: band) }
        }
        let connection = StagedConnection()
        let model = BandModel(defaults: defaults, connection: connection, controls: AllowedControls(trusted: trusted),
                              sessionStore: NoSession(), clock: { 100 })
        if live {
            model.connect()
            connection.send(.connected)
            connection.send(.heartbeat)
            connection.send(.battery(86))
            connection.send(.handedness(.right))
            model.toggleControls()
            // A held pinch lights the accent everywhere it lives: the hand, the electrodes, the row.
            if turning { connection.send(.dialState(.index)) }
            if emg {
                model.developerMode = true
                model.rawEMGEnabled = true
                connection.send(.rawEMGState(true))
                connection.send(.rawEMGConfiguration(try readingsConfiguration()))
                for sequence in 0..<128 { connection.send(.rawEMGFrame(readingsPayload(sequence: UInt64(sequence)))) }
            }
        }
        return model
    }

    // The hard cases: a long name, a low battery, a big count, a long error, and the
    // wait for macOS, all at the smallest size the window allows.
    func strained() throws -> BandModel {
        let defaults = MemoryDefaults()
        defaults.set(true, forKey: "setupCompleted")
        defaults.set(1_284_302, forKey: "totalGestureCount")
        defaults.set(try JSONEncoder().encode(BandDevice(address: band, name: "Alexander’s Meta Neural Band 00BC-7F3A")), forKey: "band")
        if !BandIdentity.exists(for: band) { try BandIdentity.generate(for: band) }
        let connection = StagedConnection()
        let model = BandModel(defaults: defaults, connection: connection, controls: AllowedControls(trusted: false),
                              sessionStore: NoSession(), clock: { 100 })
        model.connect()
        connection.send(.connected)
        connection.send(.heartbeat)
        connection.send(.battery(9))
        model.error = "the band stopped answering (CBErrorDomain 7, peripheral disconnected). kinesis will try again in a moment. if this keeps happening, restart the band."
        return model
    }
    func waitingForMacOS() throws -> BandModel {
        let defaults = MemoryDefaults()
        defaults.set(true, forKey: "setupCompleted")
        let unclaimed = "render-unclaimed-\(UUID().uuidString)"
        defaults.set(try JSONEncoder().encode(BandDevice(address: unclaimed, name: "Meta Band 00BC")), forKey: "band")
        let connection = StagedConnection()
        let store = NoSession()
        store.saved = MetaSession(accessToken: "token", userID: "1")
        let model = BandModel(defaults: defaults, connection: connection, controls: AllowedControls(),
                              sessionStore: store, clock: { 100 })
        model.pairBand()
        connection.send(.systemPairingPending)
        return model
    }

    func setup(_ model: BandModel, step: Int) -> some View {
        SetupView(model: model, step: step).background(Field()).foregroundStyle(KinesisStyle.ink)
    }

    func readings(active: Bool) throws -> BandModel {
        let result = try model(paired: true, live: true, emg: active)
        result.developerMode = true
        return result
    }

    let smallest = WorkspaceSize.minimum
    var edges: [(String, AnyView)] = [
        ("cursor-ready", AnyView(MainView(model: try readings(active: false), page: .cursor, scrolls: false))),
        ("readings-empty", AnyView(MainView(model: try readings(active: false), page: .readings, scrolls: false))),
        ("readings-synthetic-live", AnyView(MainView(model: try readings(active: true), page: .readings, scrolls: false))),
        ("edge-strained-overview", AnyView(MainView(model: try strained(), scrolls: false))),
        ("edge-strained-band", AnyView(MainView(model: try strained(), page: .band, scrolls: false))),
        ("edge-waiting-for-macos", AnyView(MainView(model: try waitingForMacOS(), page: .band, scrolls: false))),
    ]
    edges.append(("write-ready", AnyView(MainView(model: try readings(active: false), page: .write, scrolls: false))))
    edges.append(("wide-overview", AnyView(MainView(model: try readings(active: false), scrolls: false))))
    edges.append(("edge-write", AnyView(MainView(model: try readings(active: false), page: .write, scrolls: false))))
    let windows: [(String, AnyView)] = [
        ("overview-live", AnyView(MainView(model: try model(paired: true, live: true), scrolls: false))),
        ("overview-turning", AnyView(MainView(model: try model(paired: true, live: true, turning: true), scrolls: false))),
        ("overview-offline", AnyView(MainView(model: try model(paired: true, live: false), scrolls: false))),
        ("gestures", AnyView(MainView(model: try model(paired: true, live: true), page: .gestures, scrolls: false))),
        ("band-paired", AnyView(MainView(model: try model(paired: true, live: true), page: .band, scrolls: false))),
        ("band-unpaired", AnyView(MainView(model: try model(paired: false, live: false, trusted: false), page: .band, scrolls: false))),
        ("setup-0-fresh", AnyView(setup(try model(paired: false, live: false, trusted: false), step: 0))),
        ("setup-0-connected", AnyView(setup(try model(paired: true, live: true), step: 0))),
        ("setup-1-swipe", AnyView(setup(try model(paired: true, live: true), step: 1))),
        ("setup-2-turn", AnyView(setup(try model(paired: true, live: true), step: 2))),
        ("setup-3-ready", AnyView(setup(try model(paired: true, live: true, trusted: false), step: 3))),
    ]
    // SceneKit does not draw inside ImageRenderer, so the hand is drawn on its own and handed in.
    func hand(dark: Bool, teaching: Bool, pinching: Bool) throws -> NSImage {
        let coordinator = HandSceneView.Coordinator(viewpoint: teaching ? .teaching : .overview)
        coordinator.setBackground(dark: dark)
        if pinching {
            coordinator.rig?.snap(to: .pinchIndex)
            coordinator.setIllumination(SIMD3(1, 1, 0))
        }
        let device = try #require(MTLCreateSystemDefaultDevice())
        let renderer = SCNRenderer(device: device, options: nil)
        renderer.scene = coordinator.scene
        renderer.pointOfView = coordinator.camera
        return renderer.snapshot(atTime: 0, with: CGSize(width: 1050, height: 1050), antialiasingMode: .multisampling4X)
    }
    for (name, window) in windows + edges {
        let size = name.hasPrefix("edge") ? smallest : (name.hasPrefix("wide") ? WorkspaceSize.maximum : WorkspaceSize.standard)
        for (mode, appearance, scheme) in [("light", NSAppearance.Name.aqua, ColorScheme.light), ("dark", .darkAqua, .dark)] {
            var png: Data?
            let standIn = try hand(dark: scheme == .dark, teaching: name.hasPrefix("setup"), pinching: name.hasSuffix("turning"))
            NSAppearance(named: appearance)?.performAsCurrentDrawingAppearance {
                let renderer = ImageRenderer(content: window.frame(width: size.width, height: size.height).environment(\.colorScheme, scheme)
                    .environment(\.handStandIn, standIn).environment(\.motionless, true))
                renderer.scale = 1.5
                if let image = renderer.cgImage {
                    png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
                }
            }
            try #require(png).write(to: URL(fileURLWithPath: directory).appendingPathComponent("window-\(name)-\(mode).png"))
        }
    }
}
