import SwiftUI
import KinesisCore

struct UpdatePanel: View {
    @ObservedObject var model: BandModel
    @Environment(\.locale) private var locale
    @State private var package: VerifiedUpdate?
    @State private var checking = false
    @State private var failed = false
    @State private var review: Review?
    @State private var confirmation = ""

    private struct Review: Identifiable {
        let id = UUID()
        let action: InstallAction
        let status: FirmwareStatus
        let session: UUID
        let package: VerifiedUpdate
    }

    private func tr(_ ko: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ko" ? ko : en
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Text(tr("펌웨어 설치 · 1107599527", "Firmware installation · 1107599527")).fontWeight(.semibold)
            HStack {
                Button(tr("ZIP 검사", "Check ZIP")) { inspect() }
                    .disabled(checking || model.recoveryProgress?.busy == true)
                if checking { ProgressView().controlSize(.small) }
                if let package, let status = model.firmwareStatus, let action = status.installAction {
                    Button(action == .stage ? tr("전송 검토…", "Review transfer…") : tr("설치 검토…", "Review installation…")) {
                        confirmation = ""
                        review = Review(action: action, status: status, session: model.connectionID, package: package)
                    }.disabled(!model.updateReady || checking)
                }
            }.buttonStyle(KinesisButtonStyle())
            if let package, let status = model.firmwareStatus, status.permits(.resumeML) {
                Button(tr("펌웨어 검증 후 ML 이어받기…", "Verify firmware and resume ML…")) {
                    confirmation = ""
                    review = Review(action: .resumeML, status: status, session: model.connectionID, package: package)
                }.buttonStyle(KinesisButtonStyle()).disabled(!model.updateReady || checking)
            }
            if let package, let status = model.firmwareStatus, status.permits(.batch) {
                Button(tr("일괄 업데이트 검토…", "Review full update…")) {
                    confirmation = ""
                    review = Review(action: .batch, status: status, session: model.connectionID, package: package)
                }.buttonStyle(KinesisButtonStyle()).disabled(!model.updateReady || checking)
                Text(tr("일괄 업데이트는 두 파일 검증 직후 설치와 재부팅까지 진행합니다.",
                        "A full update installs and restarts immediately after both checks pass."))
                    .foregroundStyle(KinesisStyle.secondary)
            }
            if failed {
                Text(tr("ZIP 검증 실패 · 원본 1107599527.zip을 선택하세요.", "Verification failed. Select the original 1107599527.zip."))
            } else if package != nil {
                Text(tr("ZIP · 펌웨어 · ML 파일의 SHA-256 일치", "ZIP, firmware and ML SHA-256 verified"))
            } else {
                Text(tr("Mac에서 파일만 검사합니다. 이후 전송, 설치 또는 일괄 업데이트를 선택할 수 있습니다.",
                        "Local check only. Then choose transfer, installation or a full update."))
            }
            if package != nil {
                Text(hint).foregroundStyle(KinesisStyle.secondary)
            }
        }
        .sheet(item: $review) { request in
            FirmwareReviewSheet(action: request.action, replacesPending: request.status.state == 3, needsKey: request.status.needsUpdateKey,
                                ready: model.updateReady && request.session == model.connectionID && request.status == model.firmwareStatus,
                                confirmation: $confirmation, close: { review = nil }) {
                review = nil
                model.confirmUpdate(package: request.package, expected: request.status, session: request.session, action: request.action)
            }
        }
    }

    private var hint: String {
        if !model.backedUp { return tr("먼저 키체인에 백업하세요.", "Back up to Keychain first.") }
        if model.recoveryProgress?.busy == true { return tr("충전 및 연결을 유지하세요.", "Keep charging and stay connected.") }
        guard let status = model.firmwareStatus else { return tr("OTA 상태 확인을 누르세요.", "Read OTA status first.") }
        if status.installAction == nil { return tr("현재 OTA 상태에서는 새 전송이나 설치를 시작할 수 없습니다.", "Current OTA state prevents transfer or installation.") }
        if !model.updatePowerOK { return tr("충전기에 올려놓고 50% 이상 충전하세요.", "Place the band on its charger and charge to at least 50%.") }
        if !model.updateReady { return tr("연결 상태를 확인하고 필기 및 EMG를 종료하세요.", "Check the connection and stop handwriting and EMG.") }
        return tr("충전기를 연결한 상태에서만 진행하세요.", "Keep the band on its charger.")
    }

    private func inspect() {
        let local = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("local/firmware/1107599527.zip")
        let url: URL
        if !failed, FileManager.default.fileExists(atPath: local.path) {
            url = local
        } else {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.zip]
            guard panel.runModal() == .OK, let selected = panel.url else { return }
            url = selected
        }
        checking = true
        failed = false
        package = nil
        Task {
            package = await Task.detached {
                try? VerifiedUpdate(firmware: RecoveryArchive.read(url, item: .firmware),
                                    model: RecoveryArchive.read(url, item: .model))
            }.value
            failed = package == nil
            checking = false
        }
    }
}

struct FirmwareReviewSheet: View {
    let action: InstallAction
    let replacesPending: Bool
    private var stage: Bool { action == .stage || action == .resumeML }
    private var batch: Bool { action == .batch }
    let needsKey: Bool
    let ready: Bool
    @Binding var confirmation: String
    let close: () -> Void
    let proceed: () -> Void
    @Environment(\.locale) private var locale
    @FocusState private var focused: Bool
    private var target: String { String(RecoveryFile.version) }
    private var matched: Bool { confirmation == target }
    private func tr(_ ko: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ko" ? ko : en
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(action == .resumeML ? tr("설치 없이 검증만", "Verification only") : batch ? tr("일괄 업데이트", "Full update") : stage ? tr("1단계  /  2    전송 및 검증", "1  /  2    Transfer and verify")
                               : tr("2단계  /  2    설치 및 재부팅", "2  /  2    Install and restart"))
                        .font(KinesisType.micro).foregroundStyle(KinesisStyle.accent)
                    Text(action == .resumeML ? tr("ML 이어받기", "Resume ML") : batch ? tr("전송부터 재부팅까지", "Transfer to restart") : stage ? tr("밴드로 전송", "Transfer to band") : tr("설치 및 재부팅", "Install and restart"))
                        .font(KinesisType.title).tracking(-1)
                    HStack(spacing: 9) {
                        Text("770435744").foregroundStyle(KinesisStyle.secondary)
                        Image(systemName: "arrow.right").font(KinesisType.micro).foregroundStyle(KinesisStyle.secondary)
                        Text(verbatim: target).fontWeight(.semibold)
                    }.font(KinesisType.label).monospacedDigit()
                }
                Spacer(minLength: 0)
                BandArtwork().frame(width: 122, height: 96).accessibilityHidden(true)
            }
            Divider()
            if action == .resumeML {
                note("arrow.up.circle", tr("기존 설치 대기를 취소합니다", "Discard the staged update"),
                     tr("펌웨어를 전송하고 검증한 뒤 S2에서 ML만 이어받습니다. ML 새 전송은 요청하지 않습니다.",
                        "Transfer and verify firmware, then resume ML only in S2 without starting a new ML transfer."))
                note("checkmark.shield", tr("설치와 재부팅 없이 종료합니다", "No installation or restart"),
                     tr("ML 검증 후 종료합니다. 202·205 등 오류가 발생하면 즉시 멈춥니다.",
                        "Stop after ML verification or immediately on errors including 202 and 205."))
            } else if batch {
                note("arrow.clockwise.circle", tr("검증 후 즉시 설치하고 재부팅합니다", "Install and restart after verification"),
                     tr("같은 연결에서 펌웨어와 ML을 모두 검증합니다. 202·205 등 오류가 발생하면 설치를 중단합니다.",
                        "Both files must verify on this connection. Errors including 202 and 205 stop installation."))
                if replacesPending {
                    note("exclamationmark.triangle", tr("기존 설치 대기 작업을 먼저 취소합니다", "Discard the staged update first"),
                         tr("시작하면 기존 대기 상태를 유지할 수 없습니다.", "Starting replaces the current staged update."), warning: true)
                }
            } else {
                note(stage ? "arrow.up.circle" : "arrow.clockwise.circle",
                     stage ? tr("검증이 끝나면 멈춥니다", "Stops after verification") : tr("밴드가 재부팅됩니다", "The band will restart"),
                     stage ? tr("밴드에 없는 데이터만 전송하고 펌웨어와 ML을 모두 검증합니다. 설치와 재부팅은 따로 승인해야 합니다.",
                                "Transfer only missing data and verify both firmware and ML. Installation and restart require separate approval.")
                           : tr("두 파일을 다시 검증한 뒤 설치합니다. 이전 버전 복귀와 페어링 유지는 보장되지 않습니다.",
                                "The band checks both files again before installation. Downgrade and pairing retention are not guaranteed."))
            }
            if (stage || batch) && needsKey {
                note("key", tr("밴드 전용 업데이트 키", "Device update key"),
                     tr("밴드 일련번호를 Meta에 보내 키를 받습니다. 전송을 취소해도 키가 밴드에 남을 수 있습니다.",
                        "Meta receives the band serial number to issue a key. The key may stay on the band after cancellation."))
            }
            note("exclamationmark.triangle", tr("충전과 연결을 유지하세요", "Keep charging and stay connected"),
                 batch ? tr("Mac 가까이에서 충전하세요. 실패 시 사용이 불가능할 수 있고, 이전 버전 복귀와 페어링 유지는 보장되지 않습니다.",
                            "Keep charging near this Mac. Failure can disable the band. Pairing and rollback are not guaranteed.")
                       : tr("Mac 가까이에서 밴드를 충전하세요. 작업이 실패하면 밴드를 사용하지 못할 수 있습니다.",
                    "Keep the band on its charger near this Mac. A failed update may leave the band unusable."), warning: true)
            VStack(alignment: .leading, spacing: 9) {
                Text(tr("버전 번호 1107599527을 입력하세요", "Enter 1107599527 to confirm")).font(KinesisType.label)
                HStack(spacing: 12) {
                    TextField(tr("대상 버전 번호", "Target version"), text: $confirmation)
                        .textFieldStyle(.plain).font(.system(size: 16, design: .monospaced))
                        .focused($focused)
                    if matched { Image(systemName: "checkmark.circle.fill").foregroundStyle(KinesisStyle.green) }
                }
                .padding(.horizontal, 15).frame(height: 44)
                .background(KinesisStyle.surface, in: RoundedRectangle(cornerRadius: 13))
                .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(focused ? KinesisStyle.accent : KinesisStyle.line))
                if !ready {
                    Text(tr("연결 또는 전원 상태가 바뀌었습니다. 닫고 다시 확인하세요.", "Close and check power and connection again."))
                        .foregroundStyle(KinesisStyle.warning).font(KinesisType.caption)
                }
            }
            HStack(spacing: 14) {
                Spacer()
                Button(tr("닫기", "Close"), action: close).buttonStyle(KinesisButtonStyle()).keyboardShortcut(.cancelAction)
                Button(role: .destructive) {
                    guard ready, matched else { return }
                    proceed()
                } label: {
                    HStack(spacing: 14) {
                        Text(action == .resumeML ? tr("이어받기 및 검증 시작", "Resume and verify") : batch ? tr("일괄 설치 및 재부팅 실행", "Run full update and restart") : stage ? tr("전송 및 검증 시작", "Transfer and verify") : tr("설치 및 재부팅 실행", "Install and restart"))
                        Image(systemName: stage ? "arrow.up" : "arrow.clockwise")
                    }
                }.buttonStyle(KinesisButtonStyle(prominent: true)).disabled(!ready || !matched)
            }
        }
        .padding(.horizontal, 36).padding(.vertical, 28).frame(width: 520)
        .fixedSize(horizontal: false, vertical: true)
        .background(KinesisStyle.paper).foregroundStyle(KinesisStyle.ink)
        .onAppear { focused = true }
    }

    private func note(_ icon: String, _ title: String, _ detail: String, warning: Bool = false) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon).font(.system(size: 17, weight: .regular)).frame(width: 24)
                .foregroundStyle(warning ? KinesisStyle.warning : KinesisStyle.accent)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(KinesisType.label)
                Text(detail).font(KinesisType.body).lineSpacing(3).foregroundStyle(KinesisStyle.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
