import SwiftUI
import KinesisCore

/// The band's own page. The band's column already shows what the band is and how it is,
/// so this page holds only what you decide about it, as rows on open ground.
struct BandPage: View {
    @ObservedObject var model: BandModel
    @AppStorage(AppLanguage.key) private var language = AppLanguage.korean
    @State private var confirmingForget = false
    @State private var remindingToReset = false
    @State private var rescanning = false

    private var activeDetail: String {
        switch model.activeMode {
        case .waiting: "waiting for active mode"
        case .confirmed: "active mode confirmed by your band"
        case .acknowledged: "request accepted · state not reported"
        case .rejected: "active mode not confirmed"
        case .unanswered: "no active mode response"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: WorkspaceSize.sectionGap) {
            PageHeader("just you and your band.").reveal(0)
            if model.showsPairAction && !model.protectedPairing {
                PairBandControl(model: model).reveal(1)
            }
            if model.canRescanForRegistration {
                OpenRow(symbol: "antenna.radiowaves.left.and.right", title: "Find your band again",
                        detail: "Stops retries and searches nearby. Your Meta sign-in stays saved.") {
                    Button("Scan again for registration…") {
                        model.rescanForRegistration()
                        rescanning = true
                    }.buttonStyle(KinesisButtonStyle(prominent: true))
                }
            }
            if !model.pairInProgress {
                BandKeyTransfer(model: model)
            }
            if model.protectedPairing || model.live {
                ProtectionPanel(model: model)
            }
            if !model.selectedAddress.isEmpty && (!model.showsPairAction || model.protectedPairing) {
                VStack(alignment: .leading, spacing: 4) {
                    SectionLabel(text: "band").padding(.bottom, 6)
                    if model.live {
                        OpenRow(title: "active mode", detail: activeDetail) {
                            Image(systemName: model.activeMode == .confirmed ? "checkmark.circle.fill" : "info.circle")
                                .foregroundStyle(model.activeMode == .confirmed ? KinesisStyle.green : KinesisStyle.secondary)
                        }
                    }
                    if model.live { FirmwarePanel(model: model) }
                    OpenRow(title: "wrist", detail: model.handSettingStatus) {
                        PillTray(options: BandHand.allCases.map { Choice($0, $0.rawValue) },
                                 selection: model.pendingHand ?? model.bandHand,
                                 select: { model.selectHand($0) }, label: "Band hand")
                            .disabled(!model.canChangeHand)
                    }
                }.reveal(1)
            }
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(text: "this Mac").padding(.bottom, 6)
                OpenRow(title: "display language", detail: "does not change handwriting mode.") {
                    PillTray(options: AppLanguage.allCases.map { Choice($0, $0.title) },
                             selection: language, select: { language = $0 }, label: "display language")
                }
                if !model.showsPairAction && !model.selectedAddress.isEmpty {
                    OpenRow(title: "start automatically",
                            detail: "connect your band and enable controls when kinesis opens.") {
                        Toggle("Start automatically", isOn: $model.startsAutomatically).toggleStyle(KinesisToggleStyle())
                    }
                }
                PermissionRow(model: model)
            }.reveal(2)
            if !model.selectedAddress.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    OpenRow(title: "forget this band",
                            detail: "clears the band, its key, local backup, and your meta sign-in from this Mac.") {
                        Button("forget…") { confirmingForget = true }.buttonStyle(KinesisButtonStyle())
                    }
                }.reveal(3)
            }
            OpenRow(title: "developer mode",
                    detail: "shows readings, the air cursor and handwriting.") {
                Toggle("Developer mode", isOn: $model.developerMode).toggleStyle(KinesisToggleStyle())
            }.reveal(4)
            Text("the connection stays on this Mac. no glasses or phone needed.")
                .font(KinesisType.micro).foregroundStyle(KinesisStyle.secondary.opacity(0.85)).reveal(5)
        }
        .confirmationDialog("forget this band?", isPresented: $confirmingForget, titleVisibility: .visible) {
            Button("forget band", role: .destructive) {
                model.forgetEverything()
                // Kinesis has let go. The band and macOS have not. Say so while it is the next thing to do.
                remindingToReset = true
            }
            Button("cancel", role: .cancel) {}
        } message: {
            Text("this clears the band, its key, local backup, and your meta sign-in from this Mac.")
        }
        .sheet(isPresented: $rescanning, onDismiss: { model.cancelRegistrationScan() }) {
            RegistrationScanSheet(model: model)
        }
        .sheet(isPresented: $remindingToReset) {
            FactoryResetReminder { remindingToReset = false }
        }
    }
}

/// Accessibility access as one row: allowed, or what to do about it.
struct PermissionRow: View {
    @ObservedObject var model: BandModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        OpenRow(title: "Mac controls",
                detail: model.accessibilityAllowed ? "kinesis can send your assigned shortcuts."
                    : "allow Accessibility access so kinesis can send your shortcuts.") {
            if model.accessibilityAllowed {
                Label("allowed", systemImage: "checkmark.circle.fill").font(KinesisType.label)
                    .foregroundStyle(KinesisStyle.green).transition(.opacity)
            } else {
                HStack(spacing: 12) {
                    Button("open settings") { MacShortcuts.openAccessSettings() }.buttonStyle(.plain)
                        .font(KinesisType.caption).foregroundStyle(KinesisStyle.secondary)
                    Button("allow access") { model.requestAccessibility() }.buttonStyle(KinesisButtonStyle(prominent: true))
                }
            }
        }.animation(reduceMotion ? nil : KinesisMotion.settle, value: model.accessibilityAllowed)
    }
}

/// Shown right after a band is forgotten. Forgetting clears the Mac's side only;
/// the band stays claimed until its own button wipes it.
struct FactoryResetReminder: View {
    var done: () -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            BandArtwork().frame(width: 190, height: 150)
                .frame(maxWidth: .infinity).padding(.bottom, 26)
            Text("two quick things").font(.system(size: 26)).tracking(-0.9)
            VStack(alignment: .leading, spacing: 16) {
                step(1, "factory reset the band",
                     "\(OwnershipCeremony.factoryResetHint). it gives the band a fresh start, so setup goes smoothly next time.",
                     GuideLink(title: "how to factory reset", url: PairingPresentation.factoryResetGuide))
                step(2, "forget it in bluetooth settings",
                     "an old entry there can cause pairing issues later.",
                     GuideLink(title: "open bluetooth settings", url: NativeBandConnection.bluetoothSettings))
            }.padding(.top, 14)
            Spacer(minLength: 24)
            HStack(spacing: 14) {
                Spacer()
                Button("not now", action: done).buttonStyle(.plain)
                    .font(KinesisType.caption).foregroundStyle(KinesisStyle.secondary)
                Button("done", action: done).buttonStyle(KinesisButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, 40).padding(.top, 30).padding(.bottom, 28)
        .frame(width: 520, height: 520)
        .background(KinesisStyle.paper).foregroundStyle(KinesisStyle.ink)
    }

    private func step(_ number: Int, _ title: String, _ detail: String, _ link: GuideLink) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(number)").font(KinesisType.label).monospacedDigit().foregroundStyle(KinesisStyle.secondary)
            VStack(alignment: .leading, spacing: 5) {
                Text(LocalizedStringKey(title)).font(KinesisType.lead)
                Text(LocalizedStringKey(detail)).font(KinesisType.body).foregroundStyle(KinesisStyle.secondary).lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                link.padding(.top, 3)
            }
        }
    }
}

private struct FirmwarePanel: View {
    @ObservedObject var model: BandModel
    @Environment(\.locale) private var locale
    private func tr(_ ko: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ko" ? ko : en
    }
    private var busy: Bool { model.queryingOTA || model.recoveryProgress?.busy == true || model.firmwareCheck == .checking }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(tr("밴드 펌웨어", "Band firmware")).fontWeight(.medium)
                Spacer()
                Button(busy ? tr("조회 중…", "Checking…") : tr("업데이트 조회", "Check for updates")) {
                    model.checkFirmware()
                }.buttonStyle(KinesisButtonStyle()).disabled(busy || model.modelControlsUnavailable || model.pendingHand != nil)
            }
            if let device = model.firmwareDevice {
                Text(verbatim: tr("현재 버전 ", "Installed ") + device.software + " · " + device.revision)
                    .monospacedDigit()
            }
            Text(tr("조회 시 밴드 일련번호와 현재 버전을 Meta에 전송합니다. 다운로드나 설치는 하지 않습니다.",
                    "Checks send the band serial number and current version to Meta. No download or installation."))
                .foregroundStyle(KinesisStyle.secondary)
            if model.localStatusFailed || model.firmwareStatus != nil || model.queryingOTA || model.recoveryProgress?.busy == true || model.firmwareCheck != .idle { Text(verbatim: otaLine) }
            if model.firmwareCheck != .idle {
                Text(verbatim: serverLine).fontWeight(.medium)
            }
        }.font(KinesisType.caption).fixedSize(horizontal: false, vertical: true).padding(.vertical, 10)
    }

    private var otaLine: String {
        if model.queryingOTA { return tr("밴드 응답 대기 중", "Waiting for band") }
        if model.recoveryProgress?.busy == true { return tr("OTA 작업 중", "OTA operation in progress") }
        guard let status = model.firmwareStatus else { return tr("OTA 상태 확인 실패", "OTA status unavailable") }
        let states = [tr("사용 불가", "Unavailable"), tr("대기 중", "Idle"), tr("진행 중", "In progress"), tr("설치 대기", "Staged")]
        let modes = [tr("정상", "Stable"), tr("시험", "Trial"), tr("복구", "Recovery")]
        func label(_ list: [String], _ value: UInt64) -> String { value < list.count ? list[Int(value)] : "#\(value)" }
        var rows = ["OTA " + label(states, status.state), label(modes, status.device)]
        if status.state == 0 {
            rows.append(label([tr("원인 미상","Unknown"), "BLE", tr("비활성화","Disabled"),
                               tr("충전 필요","Charge required"), tr("시험 펌웨어","Trial firmware")], status.reason))
        }
        if let v = status.active { rows.append(tr("실행 ", "Active ") + String(v)) }
        if let v = status.staged { rows.append(tr("준비 ", "Staged ") + String(v)) }
        if let v = status.model { rows.append("ML " + String(v)) }
        return rows.joined(separator: " · ")
    }
    private var serverLine: String {
        switch model.firmwareCheck {
        case .idle: ""
        case .checking: tr("Meta 조회 중…","Checking Meta…")
        case .unavailable: tr("밴드 버전 정보 없음","Missing band version")
        case .noSession: tr("Meta 로그인 정보에 접근할 수 없습니다.","Meta session unavailable.")
        case .failure(let code): tr("Meta 조회 실패 · ","Meta check failed · ") + code
        case .offers(let versions, let partial):
            versions.isEmpty ? tr("Meta에서 제공하는 업데이트 없음","No update offered by Meta") :
                tr("Meta 제공 버전 · ","Offered by Meta · ") + versions.joined(separator: ", ") +
                (partial ? tr(" (일부 조회 실패)", " (partial results)") : "")
        }
    }
}

private struct RegistrationScanSheet: View {
    @ObservedObject var model: BandModel
    @Environment(\.dismiss) private var dismiss
    @State private var blocked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label("Find your band again", systemImage: "antenna.radiowaves.left.and.right").font(.title2.bold())
            Text(verbatim: model.bandName).fontWeight(.medium)
            if model.hasSavedMetaSession {
                Text("Your saved Meta sign-in will be reused if valid.")
            }
            if model.busy {
                ProgressView("Keep the band nearby with its white light flashing rapidly.")
                    .controlSize(.small)
            } else if blocked {
                Text("Registration is protected or Keychain is unavailable. No keys were changed.")
            } else if model.registrationScanSource == nil {
                Text("Scan failed. Check Bluetooth and try again.")
            } else if model.registrationMatches.isEmpty {
                Text("No matching band found. Hold the button for 3 seconds until the white light flashes rapidly.")
            } else if model.registrationMatches.count > 1 {
                Text("Multiple bands have this name. Keep only yours nearby and scan again.")
            } else {
                Text("One matching band found. Confirm it is yours. Registering may disconnect another Mac.")
            }
            HStack {
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if !model.busy {
                    Button("Scan again") {
                        blocked = false
                        model.rescanForRegistration()
                    }.disabled(!model.canRescanForRegistration)
                    if !blocked, model.registrationMatches.count == 1, let band = model.registrationMatches.first {
                        Button("Register this band") {
                            if model.registerScannedBand(band) { dismiss() }
                            else { blocked = true }
                        }.buttonStyle(.borderedProminent)
                    }
                }
            }
        }
        .padding(24).frame(width: 460).fixedSize(horizontal: false, vertical: true)
    }
}
