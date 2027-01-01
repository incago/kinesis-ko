import SwiftUI
import KinesisCore

struct GesturesPage: View {
    @ObservedObject var model: BandModel
    @State private var family = "swipe"
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Kinesis's own switches only show in developer mode, and the air cursor one only in dev builds.
    private var actions: [Choice<MacAction>] {
        MacAction.allCases.filter { action in
            guard action.isKinesisSwitch else { return true }
            #if KINESIS_DEV
            return model.developerMode
            #else
            return model.developerMode && action != .toggleAirCursor
            #endif
        }.map { Choice($0, $0.title.lowercased()) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: WorkspaceSize.sectionGap) {
            PageHeader("little moves. your rules.").reveal(0)
            PillTray(options: ["swipe", "tap", "turn"].map { Choice($0, $0) }, selection: family,
                     select: { family = $0 }, label: "Gesture family").reveal(1)
            VStack(alignment: .leading, spacing: 7) {
                Text(LocalizedStringKey(heading)).font(KinesisType.headline).tracking(-0.4)
                Text(LocalizedStringKey(instruction))
                    .font(KinesisType.caption).foregroundStyle(KinesisStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }.reveal(2)
            GestureLight(model: model) { fires in
                VStack(spacing: 2) {
                    if family == "swipe" {
                        ForEach(SwipeDirection.allCases) { direction in
                            assignment(direction.label, symbol: direction.symbol,
                                       trigger: fires[.swipe(direction)] ?? 0,
                                       selection: model.mappings[direction] ?? .none) { model.mappings[direction] = $0 }
                        }
                    } else if family == "tap" {
                        ForEach(TapGesture.allCases) { tap in
                            assignment(tap.label, symbol: tap.symbol,
                                       trigger: fires[.tap(tap)] ?? 0,
                                       selection: model.tapMappings[tap] ?? .none) { model.tapMappings[tap] = $0 }
                        }
                    } else {
                        dial(.index, settings: $model.indexDial)
                        Divider().padding(.vertical, 10)
                        dial(.middle, settings: $model.middleDial)
                    }
                }
            }
            // A new family's rows arrive the same way a page does.
            .reveal(3).id(family).transition(.asymmetric(insertion: .identity, removal: .opacity.animation(.easeOut(duration: 0.1))))
            Text(LocalizedStringKey(footnote))
                .font(KinesisType.caption).foregroundStyle(KinesisStyle.secondary).lineSpacing(4)
                .fixedSize(horizontal: false, vertical: true).reveal(4)
        }
        .animation(reduceMotion ? nil : KinesisMotion.settle, value: family)
    }

    private var heading: String {
        switch family {
        case "swipe": "a shortcut at your fingertips."
        case "tap": "taps and holds"
        default: "turn it just a little."
        }
    }

    private var instruction: String {
        switch family {
        case "swipe": "slide your thumb across your index finger in any direction."
        case "tap": "tap, double tap or hold your thumb against your index or middle finger."
        default: "pinch your index or middle finger, then turn your wrist. release to stop."
        }
    }

    private var footnote: String {
        switch family {
        case "swipe": "desktop actions use the Mac’s Control + arrow shortcuts. window and tab actions stay in the current app."
        case "tap": "when turn is assigned, a stationary hold fires on release. turning cancels the hold."
        default: "pinch again after changing settings. zoom uses app shortcuts. external displays may not support brightness."
        }
    }

    private func dial(_ finger: DialFinger, settings: Binding<DialSettings>) -> some View {
        let title = finger.rawValue + " turn"
        return VStack(spacing: 8) {
            row(symbol: "dial.low", title: title, held: model.dialFinger == finger && model.live) {
                PillMenu(options: DialTarget.allCases.map { Choice($0, $0.title.lowercased()) },
                         selection: settings.target.wrappedValue, select: { settings.target.wrappedValue = $0 }, label: title)
            }
            if settings.wrappedValue.target != .none {
                HStack(spacing: 12) {
                    Text("sensitivity")
                    PillSlider(value: settings.sensitivity, range: 0.5...4, step: 0.25, label: title + " sensitivity")
                    Text(settings.wrappedValue.sensitivity.formatted(.number.precision(.fractionLength(2))) + "×")
                        .monospacedDigit().frame(width: 54)
                    Text("reverse")
                    Toggle("reverse", isOn: settings.reversed).toggleStyle(KinesisToggleStyle())
                }.font(KinesisType.label).padding(.bottom, 8)
            }
        }
    }

    private func assignment(_ label: String, symbol: String, trigger: Int, selection: MacAction,
                            select: @escaping (MacAction) -> Void) -> some View {
        row(symbol: symbol, title: label.lowercased(), trigger: trigger) {
            PillMenu(options: actions, selection: selection, select: select, label: label)
        }
    }

    private func row<Control: View>(symbol: String, title: String, trigger: Int = 0, held: Bool = false,
                                    @ViewBuilder control: @escaping () -> Control) -> some View {
        Flash(trigger: trigger, held: held) { glow in
            OpenRow(symbol: symbol, title: title, glow: glow) { control() }
        }
    }
}
