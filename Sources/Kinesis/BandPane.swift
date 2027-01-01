import SwiftUI

/// What the band column's one button does next. It always offers the step that
/// moves the band toward useful: pair it, connect it, then hand it the Mac.
enum BandAction: Equatable {
    case pair, pairing, connect, connecting, disconnecting, enableControls, pauseControls

    var title: String {
        switch self {
        case .pair: "pair band"
        case .pairing: "pairing…"
        case .connect: "connect"
        case .connecting: "connecting…"
        case .disconnecting: "disconnecting…"
        case .enableControls: "enable controls"
        case .pauseControls: "pause controls"
        }
    }

    var symbol: String? {
        switch self {
        case .pair: "dot.radiowaves.left.and.right"
        case .connect: "arrow.right"
        case .enableControls: "play.fill"
        case .pauseControls: "pause.fill"
        case .pairing, .connecting, .disconnecting: nil
        }
    }

    var waits: Bool { self == .pairing || self == .connecting || self == .disconnecting }
}

extension BandModel {
    // The band cannot be worn on the charger. Keep stream diagnostics intact.
    var visibleStreamHint: String? { chargeState.isCharging ? nil : streamHint }

    var nextAction: BandAction {
        if pairInProgress || enrollmentStage != .idle { return .pairing }
        if showsPairAction { return .pair }
        if live { return controlsEnabled ? .pauseControls : .enableControls }
        // Winding down after a disconnect is not connecting.
        if busy && !wantsConnection { return .disconnecting }
        if wantsConnection || busy { return .connecting }
        return .connect
    }

    /// True while the band is on its way somewhere: finding, connecting, claiming.
    var inTransit: Bool { !live && (busy || wantsConnection || pairInProgress) }
}

struct BandPane: View {
    @ObservedObject var model: BandModel
    @Binding var page: AppPage
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    private var unpaired: Bool { model.showsPairAction && !model.pairInProgress }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 1) {
                KinesisMark(size: CGSize(width: 21, height: 19))
                Text("kinesis").font(.system(size: 17, weight: .semibold, design: .rounded))
                    .tracking(-0.4).lineLimit(1).minimumScaleFactor(0.8).padding(.leading, 6)
                if Bundle.kinesisName == "Kinesis Dev" {
                    Text("Dev").font(.system(size: 9, weight: .bold)).foregroundStyle(KinesisStyle.accent)
                }
                Spacer(minLength: 2)
                LanguageMenu()
                AppearanceMenu(compact: true)
                Button { model.beginSetup() } label: {
                    Image(systemName: "arrow.counterclockwise").font(.system(size: 13))
                }.buttonStyle(KinesisIconStyle(winds: true))
                    .help("run quick setup again").accessibilityLabel("Quick setup")
            }.foregroundStyle(KinesisStyle.secondary)
                .frame(height: WorkspaceSize.headerHeight)
                .padding(.leading, 8).padding(.top, WorkspaceSize.headerInset).padding(.bottom, 9)
            PageNavigation(page: $page, developer: model.developerMode)
            Spacer(minLength: 8)
            VStack(spacing: 8) {
                BandArtwork().aspectRatio(196 / 150, contentMode: .fit)
                    .frame(maxWidth: 152, minHeight: 56, idealHeight: 104, maxHeight: 124)
                    .saturation(unpaired ? 0 : 1)
                    .opacity(unpaired ? 0.45 : model.live ? 1 : 0.8)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.3 : 0.12), radius: 9, y: 7)
                    .layoutPriority(-1)
                Text(model.bandName).font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle).minimumScaleFactor(0.82)
                state
                notice
            }
            .padding(.horizontal, 4)
            .animation(reduceMotion ? nil : KinesisMotion.calm, value: model.live)
            Spacer(minLength: 12)
            actions.padding(.horizontal, 4)
            Divider().padding(.vertical, 13)
            HStack(alignment: .top) {
                batteryReadout
                Spacer(minLength: 4)
                Readout(symbol: "hand.draw", value: model.totalGestureCount.formatted(), label: "gestures",
                        alignment: .trailing)
            }.padding(.horizontal, 6).padding(.bottom, 18)
        }
        .padding(.horizontal, 14)
        .frame(width: WorkspaceSize.sidebar)
        .background(KinesisStyle.tray.opacity(scheme == .dark ? 0.5 : 0.56).ignoresSafeArea())
    }

    private var state: some View {
        HStack(spacing: 7) {
            PulseDot(color: model.live ? KinesisStyle.green
                        : model.inTransit ? KinesisStyle.accent : KinesisStyle.secondary.opacity(0.55),
                     pulsing: model.inTransit)
            Text(LocalizedStringKey(stateText)).font(KinesisType.micro)
                .foregroundStyle(model.inTransit ? KinesisStyle.accent : KinesisStyle.secondary)
                .contentTransition(.opacity)
        }
        .animation(reduceMotion ? nil : KinesisMotion.settle, value: stateText)
        .accessibilityElement(children: .combine)
    }

    private var stateText: String {
        if model.justPaired { return "paired. you’re all set." }
        if unpaired { return model.selectedAddress.isEmpty ? "no band yet" : "setup incomplete" }
        // The notice under this line already says what to do. The state only says who we wait for.
        if model.awaitingSystemPairing { return "waiting for macOS" }
        return model.phase.lowercased()
    }

    private var notice: some View {
        let lowBattery = model.live && (model.battery ?? 100) <= 15
        return noticeContent
            .animation(reduceMotion ? nil : KinesisMotion.enter, value: model.awaitingSystemPairing)
            .animation(reduceMotion ? nil : KinesisMotion.enter, value: lowBattery)
            .animation(reduceMotion ? nil : KinesisMotion.enter, value: model.linkCongested)
    }

    @ViewBuilder private var noticeContent: some View {
        if model.awaitingSystemPairing {
            PaneNotice(symbol: "hand.tap", text: "accept the bluetooth request", tint: KinesisStyle.accent)
        } else if let hint = model.visibleStreamHint {
            PaneNotice(symbol: "questionmark.circle", text: hint, tint: KinesisStyle.warning)
        } else if model.live && model.linkCongested {
            PaneNotice(symbol: "antenna.radiowaves.left.and.right.slash", text: "weak signal · data arrives late", tint: KinesisStyle.warning)
        } else if model.live, let battery = model.battery, battery <= 15 {
            PaneNotice(symbol: "bolt.fill", text: "low battery", tint: KinesisStyle.warning)
        } else {
            EmptyView()
        }
    }

    private var actions: some View {
        let action = model.nextAction
        return VStack(spacing: 8) {
            Button { perform(action) } label: {
                HStack(spacing: 9) {
                    if action.waits {
                        ProgressView().controlSize(.mini).tint(KinesisStyle.accent)
                    } else if let symbol = action.symbol {
                        Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
                    }
                    Text(LocalizedStringKey(action == .pair && model.protectedPairing ? "connect" : (action == .pair && model.pairFailure != nil ? "try again" : action.title)))
                        .contentTransition(.opacity)
                }
            }
            // Pausing is the quiet choice. Every other step moves the band toward live, so it takes the accent.
            .buttonStyle(KinesisButtonStyle(prominent: action != .pauseControls, wide: true)).disabled(action.waits)
            .keyboardShortcut("p", modifiers: [.command, .shift])
            .animation(reduceMotion ? nil : KinesisMotion.settle, value: action)
            Button(LocalizedStringKey(model.live ? "disconnect" : "cancel")) {
                if model.pairInProgress { model.cancelPairing() } else { model.disconnect() }
            }
            .buttonStyle(.plain).font(KinesisType.caption).foregroundStyle(KinesisStyle.secondary)
            // Nothing to cancel while the band is already letting go.
            .opacity(model.live || (action.waits && action != .disconnecting) ? 1 : 0)
            .disabled(!(model.live || (action.waits && action != .disconnecting)))
            .accessibilityHidden(!(model.live || (action.waits && action != .disconnecting)))
        }
    }

    private func perform(_ action: BandAction) {
        switch action {
        case .pair:
            page = .band
            model.pairBand()
        case .connect: model.connect()
        case .enableControls, .pauseControls: model.toggleControls()
        case .pairing, .connecting, .disconnecting: break
        }
    }

    /// Charger state comes from the band, independently of percentage changes.
    @ViewBuilder private var batteryReadout: some View {
        let readout = Readout(symbol: batterySymbol,
                              statusSymbol: model.chargeState.isCharging ? "bolt.fill" : nil,
                              value: model.battery.map { "\($0) %" } ?? "–",
                              label: model.chargeState.isCharging ? "charging" : "battery")
        if model.battery != nil { readout.help(LocalizedStringKey(batteryHelp)) } else { readout }
    }

    private var batteryHelp: String {
        switch model.chargeState {
        case .unknown: "charger status unavailable"
        case .charging: "charging"
        case .full: "charged"
        case .onBattery: "on battery"
        }
    }

    private var batterySymbol: String {
        switch model.battery ?? -1 {
        case 88...: "battery.100percent"
        case 63..<88: "battery.75percent"
        case 38..<63: "battery.50percent"
        case 13..<38: "battery.25percent"
        default: "battery.0percent"
        }
    }
}

/// A short alert in the band's column, such as a pending pairing request.
private struct PaneNotice: View {
    let symbol: String
    let text: String
    let tint: Color
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 11, weight: .medium)).foregroundStyle(tint)
            Text(LocalizedStringKey(text)).font(KinesisType.micro).foregroundStyle(KinesisStyle.ink.opacity(0.9))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 13).padding(.vertical, 6).frame(minHeight: 30, alignment: .center)
        .background(tint.opacity(0.1), in: Capsule())
        .overlay(Capsule().strokeBorder(tint.opacity(0.35)))
        .transition(.opacity.combined(with: .offset(y: -4)))
        .accessibilityElement(children: .combine)
    }
}

/// A state dot that breathes while something is in progress, on the shared heartbeat.
struct PulseDot: View {
    let color: Color
    let pulsing: Bool
    var body: some View {
        Pulse(active: pulsing) { beat in
            ZStack {
                Circle().fill(color.opacity(0.35)).scaleEffect(1 + 1.6 * beat).opacity(1 - beat)
                Circle().fill(color)
            }
        }
        .frame(width: 6, height: 6)
        .accessibilityHidden(true)
    }
}
