import SwiftUI
import KinesisCore

/// A short-lived view of decoded packets, independent of Mac action routing.
struct GestureFeed {
    enum Filter: String, CaseIterable {
        case all, thumb, index, middle, other

        func includes(_ finger: String) -> Bool {
            switch self {
            case .all: true
            case .other: !["thumb", "index", "middle"].contains(finger)
            default: rawValue == finger
            }
        }
    }

    struct Entry: Identifiable {
        let id: Int
        let message: BandGesture
        let time: Date
    }

    static let capacity = 100
    private(set) var entries: [Entry] = []
    private(set) var count = 0
    var paused = false
    var filter = Filter.all
    var visible: [Entry] { entries.filter { filter.includes($0.message.finger) } }

    mutating func receive(_ message: BandGesture) {
        guard !paused else { return }
        count += 1
        let time = Date(timeIntervalSinceNow: message.receivedAt - ProcessInfo.processInfo.systemUptime)
        entries.insert(Entry(id: count, message: message, time: time), at: 0)
        if entries.count > Self.capacity { entries.removeLast() }
    }

    mutating func clear() {
        entries.removeAll()
        count = 0
    }
}

struct EventsPage: View {
    @ObservedObject var model: BandModel
    let viewportHeight: CGFloat
    @State private var feed = GestureFeed()

    var body: some View {
        VStack(alignment: .leading, spacing: WorkspaceSize.sectionGap) {
            PageHeader("live band events") {
                HStack(spacing: 8) {
                    PulseDot(color: model.live && !feed.paused ? KinesisStyle.green : KinesisStyle.secondary,
                             pulsing: false)
                    Text(LocalizedStringKey(!model.live ? "waiting for band" : feed.paused ? "display paused" : "listening"))
                    Text(verbatim: feed.count.formatted()).monospacedDigit().foregroundStyle(KinesisStyle.ink)
                }.font(KinesisType.label).foregroundStyle(KinesisStyle.secondary)
            }.reveal(0)

            HStack(spacing: 8) {
                PillTray(options: GestureFeed.Filter.allCases.map { Choice($0, $0.rawValue) },
                         selection: feed.filter, select: { feed.filter = $0 }, label: "filter by finger")
                Spacer(minLength: 0)
                Button { feed.paused.toggle() } label: {
                    Label(LocalizedStringKey(feed.paused ? "resume list" : "pause list"),
                          systemImage: feed.paused ? "play.fill" : "pause.fill")
                }.disabled(!model.live)
                Button("clear") { feed.clear() }.disabled(feed.entries.isEmpty)
            }.buttonStyle(KinesisButtonStyle()).reveal(1)

            VStack(spacing: 0) {
                EventColumns()
                Divider()
                let rows = feed.visible
                Group {
                    if rows.isEmpty {
                        VStack(spacing: 12) {
                            Image(systemName: model.live ? "hand.tap" : "antenna.radiowaves.left.and.right")
                                .font(.system(size: 26))
                            Text(LocalizedStringKey(emptyMessage)).font(KinesisType.body)
                                .multilineTextAlignment(.center)
                        }.foregroundStyle(KinesisStyle.secondary)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        ScrollView {
                            LazyVStack(spacing: 0) {
                                ForEach(rows) { row in
                                    EventColumns(entry: row, newest: row.id == rows.first?.id)
                                    Divider()
                                }
                            }
                        }.id(feed.filter)
                    }
                }.frame(height: max(220, viewportHeight - 260))
                Divider()
            }.reveal(2)

            VStack(alignment: .leading, spacing: 6) {
                Text("latest 100 gesture packets, newest first. leaving this page clears the list.")
                if model.controlsEnabled {
                    Label("Mac controls are on. pausing the list does not pause shortcuts.", systemImage: "keyboard")
                        .foregroundStyle(KinesisStyle.accent)
                } else {
                    Text("Mac controls are paused. you can still see incoming events.")
                }
            }.font(KinesisType.caption).foregroundStyle(KinesisStyle.secondary)
                .fixedSize(horizontal: false, vertical: true).reveal(3)
        }
        .onReceive(model.incomingGestures) { feed.receive($0) }
        .onChange(of: model.live) { _, connected in
            if !connected { feed = GestureFeed() }
        }
        .onDisappear { feed = GestureFeed() }
    }

    private var emptyMessage: String {
        if !model.live { return "connect your band to see gesture events." }
        if feed.paused { return "resume the list to see new events." }
        if feed.filter != .all { return "no events match this finger yet." }
        return "tap your index finger and thumb together to see the first event."
    }
}

/// The header and packet rows use identical column widths. Protocol names are
/// verbatim so partial and unrecognized values stay distinguishable in both locales.
struct EventColumns: View {
    var entry: GestureFeed.Entry?
    var newest = false

    private static let clock: DateFormatter = {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "HH:mm:ss.SSS"
        return format
    }()

    var body: some View {
        let message = entry?.message
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            column("received", entry.map { Self.clock.string(from: $0.time) })
                .frame(width: 98, alignment: .leading)
            VStack(alignment: .leading, spacing: 3) {
                column("finger", message?.finger)
                if message?.synthetic == true {
                    Text("synthetic").font(KinesisType.micro).foregroundStyle(KinesisStyle.secondary)
                }
            }.frame(width: 108, alignment: .leading)
            column("action", message?.action).frame(maxWidth: .infinity, alignment: .leading)
            column("derived action", message?.derivedAction).frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
        .foregroundStyle(newest ? KinesisStyle.accent : entry == nil ? KinesisStyle.secondary : KinesisStyle.ink)
        .background(newest ? KinesisStyle.accent.opacity(0.09) : Color.clear)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func column(_ label: LocalizedStringKey, _ value: String?) -> some View {
        if let value {
            Text(verbatim: value).font(.system(size: 12, weight: newest ? .semibold : .regular, design: .monospaced))
                .fixedSize(horizontal: false, vertical: true)
        } else {
            Text(label).font(KinesisType.label)
        }
    }
}
