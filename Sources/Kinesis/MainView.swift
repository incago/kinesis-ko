import AppKit
import SwiftUI
import KinesisCore

enum WorkspaceSize {
    static let minimum = CGSize(width: 890, height: 630)
    static let standard = CGSize(width: 970, height: 690)
    static let maximum = CGSize(width: 1080, height: 790)
    static let sidebar: CGFloat = 230
    // One centerline, 23 pt below the title bar, including pages with a language picker.
    static let headerHeight: CGFloat = 40
    static let headerInset: CGFloat = 3
    static let sectionGap: CGFloat = 18
}

enum AppPage: String, CaseIterable, Identifiable {
    case overview, gestures, events, band, readings, cursor, write
    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .overview: "house"
        case .gestures: "hand.tap"
        case .events: "list.bullet.rectangle"
        case .band: "applewatch.side.right"
        case .readings: "waveform.path.ecg"
        case .cursor: "cursorarrow.motionlines"
        case .write: "pencil.and.scribble"
        }
    }

    /// Pages only developer mode shows.
    var developer: Bool { self == .readings || self == .cursor || self == .write }
}

extension Notification.Name {
    /// Asks the main window to show a page. The object is the page's raw value.
    static let kinesisOpenPage = Notification.Name("kinesis.openPage")
}

/// The window is one field. The band's column sits on the left of it. The rest is
/// what you do with the band, one page at a time.
struct MainView: View {
    @ObservedObject var model: BandModel
    @State private var page: AppPage
    @AppStorage("appearance") private var appearance = AppAppearance.system
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Scroll views do not draw offscreen, so the render gallery turns this off.
    private let scrolls: Bool

    init(model: BandModel, page: AppPage = .overview, scrolls: Bool = true) {
        self.model = model
        self.scrolls = scrolls
        _page = State(initialValue: page)
    }

    var body: some View {
        Group {
            if model.showingSetup {
                SetupView(model: model)
            } else {
                HStack(spacing: 0) {
                    BandPane(model: model, page: $page)
                    Divider()
                    GeometryReader { viewport in
                        if scrolls {
                            ScrollView { content(in: viewport.size) }.scrollBounceBehavior(.basedOnSize).id(page)
                        } else {
                            content(in: viewport.size).fixedSize(horizontal: false, vertical: true).clipped()
                        }
                    }
                }
            }
        }
        .onChange(of: model.developerMode) { _, enabled in
            if !enabled, page.developer { open(.band) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .kinesisOpenPage)) { note in
            if let raw = note.object as? String, let next = AppPage(rawValue: raw) { open(next) }
        }
        .frame(minWidth: WorkspaceSize.minimum.width, maxWidth: WorkspaceSize.maximum.width,
               minHeight: WorkspaceSize.minimum.height, maxHeight: WorkspaceSize.maximum.height)
        .background(Field())
        .foregroundStyle(KinesisStyle.ink)
        .tint(KinesisStyle.ink)
        .preferredColorScheme(appearance.colorScheme)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: model.showingSetup)
        // At the root, so a pair run can ask for the sign-in from setup or from any page.
        .sheet(isPresented: Binding(get: { model.enrollmentStage == .login },
                                    set: { if !$0 { model.cancelEnrollment() } })) {
            MetaLoginView(onSession: { model.enroll(session: $0) },
                          onCancel: { model.cancelEnrollment() })
        }
    }

    private func content(in size: CGSize) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            // First, where it is seen without scrolling, even in the smallest window.
            if let error = model.error { ErrorNote(text: error).transition(.opacity.combined(with: .offset(y: -6))) }
            Group {
                switch page {
                case .overview: OverviewPage(model: model, viewport: size)
                case .gestures: GesturesPage(model: model)
                case .events: EventsPage(model: model, viewportHeight: size.height)
                case .band: BandPage(model: model)
                case .readings: ReadingsPage(model: model)
                case .cursor: CursorPage(model: model)
                case .write: WritePage(model: model, viewportHeight: size.height)
                }
            // The old page leaves at once. The new one arrives part by part, from the top.
            }.id(page).transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.1))))
        }
        .animation(reduceMotion ? nil : KinesisMotion.settle, value: model.error)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 32).padding(.top, WorkspaceSize.headerInset).padding(.bottom, 24)
    }

    private func open(_ next: AppPage) {
        withAnimation(reduceMotion ? nil : KinesisMotion.select) { page = next }
    }
}

struct ErrorNote: View {
    let text: String
    var body: some View {
        Label(LocalizedStringKey(text), systemImage: "exclamationmark.circle")
            .font(KinesisType.caption).foregroundStyle(KinesisStyle.warning)
            .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
    }
}
