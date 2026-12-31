import SwiftUI
import CryptoKit
import KinesisCore

enum RecoveryArchive {
    static func read(_ url: URL, item: RecoveryItem) throws -> RecoveryFile {
        let invalid = KinesisError(message: "Invalid recovery archive")
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize
        guard let size, (1...16_000_000).contains(size) else { throw invalid }
        let data = try Data(contentsOf: url)
        guard SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined()
            == "65c738198263e6504eb5ce6e95b6960d4ac8aa8a66bca83baa56e3d1d3f2b408" else { throw invalid }
        // Read only the pinned member from the exact archive that was checked.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? FileManager.default.removeItem(at: dir) }
        let copy = dir.appendingPathComponent("archive.zip")
        try data.write(to: copy, options: .withoutOverwriting)
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-p", copy.path, item.path]
        process.environment = [:]
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        try process.run()
        let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw invalid }
        return try RecoveryFile(item: item, bytes: bytes)
    }
}

struct ProtectionPanel: View {
    @ObservedObject var model: BandModel
    @Environment(\.locale) private var locale
    @State private var restore = false
    @State private var reading = false
    @State private var invalid = false
    @State private var pending: Request?
    private struct Request: Identifiable {
        let id = UUID()
        let session: UUID
        let status: FirmwareStatus
        let file: RecoveryFile?
        let title: String
    }
    private func tr(_ ko: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ko" ? ko : en
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            SectionLabel(text: "Pairing protection and connection checks")
            Text(model.protectedPairing ? tr("자동 재등록 차단 중", "Automatic re-enrollment blocked") :
                    tr("저장된 등록 키 없음", "No saved identity"))
            if let version = model.firmwareDevice?.software {
                let change = model.previousFirmware.map { $0 + " → " } ?? ""
                Text(tr("연결됨 · ", "Connected · ") + change + version + " · " +
                     (model.activeMode == .confirmed ? tr("활성 모드 확인", "Active mode confirmed") : tr("활성 모드 미확인", "Active mode unconfirmed")))
                Text(tr("이번 연결에서 인식한 제스처 ", "Gestures since connection: ") + String(max(0, model.gestureCount - model.connectionGestureBase)))
            } else if model.bandRejectsIdentity {
                Text(tr("인증 거부됨. 등록을 해제하지 말고 기존 키를 확인하세요.", "Identity rejected. Keep the pairing and check the existing key."))
            } else {
                Text(tr("연결 대기 중", "Waiting for connection"))
            }
            HStack {
                if model.backedUp {
                    Text(tr("이 Mac의 키체인에 백업됨", "Backed up in this Mac’s Keychain"))
                    Button(tr("복원…", "Restore…")) { restore = true }
                        .disabled(model.busy || model.live || model.wantsConnection || model.pairInProgress)
                } else {
                    Button(tr("키체인에 백업", "Back up in Keychain")) { model.backupIdentity() }
                        .disabled(!model.live || !model.hasBandIdentity)
                }
                if model.live {
                    Button(tr("OTA 상태 확인", "Read OTA status")) { model.readLocalStatus() }
                        .disabled(model.queryingOTA || model.recoveryProgress?.busy == true || model.modelControlsUnavailable || model.pendingHand != nil)
                } else if model.protectedPairing && !model.busy && !model.wantsConnection {
                    Button(tr("기존 키로 연결", "Reconnect")) { model.connect() }.disabled(!model.hasBandIdentity)
                }
            }
            .buttonStyle(KinesisButtonStyle())
            if let device = model.firmwareDevice {
                ModelInventoryPanel(device: device, status: model.firmwareStatus)
            }
            if model.canChangePeripheral {
                if model.protectedPairing && (model.hasBandIdentity || model.backedUp) {
                    Button(tr("새 식별자 검색", "Find changed Bluetooth ID")) { model.scan() }
                        .buttonStyle(KinesisButtonStyle())
                    if let band = model.replacementDevice {
                        if model.hasBandIdentity {
                            Text(tr("본인 밴드만 페어링 모드인지 확인하세요. 기기 이름만으로 같은 밴드인지 확인할 수 없습니다.",
                                    "Check that only your band is in pairing mode. Names alone do not identify a device."))
                            Button(tr("기존 키로 새 주소 연결 · ", "Connect with existing key · ") + band.name) {
                                model.reconnectDiscovered(band)
                            }.buttonStyle(KinesisButtonStyle(prominent: true))
                        }
                        if model.backedUp {
                            Text(tr("이전 키와 백업을 유지합니다. 같은 이름의 밴드가 맞는지 확인한 후 등록하세요.",
                                    "The previous key and backup are kept. Confirm the band name before enrolling."))
                            Button(tr("새 식별자로 등록 · ", "Enroll new ID · ") + band.name) {
                                model.registerReplacement(band)
                            }.buttonStyle(KinesisButtonStyle())
                        }
                    } else if !model.discoveredAddresses.isEmpty {
                        Text(tr("같은 이름의 새 밴드 한 대를 찾지 못했습니다.", "No unique new device with the same name."))
                    }
                }
                if model.previousPeripheral != nil {
                    Button(model.usingImportedKey ? tr("가져오기 전 등록으로 돌아가기", "Return to previous registration") : tr("이전 식별자로 돌아가기", "Return to previous Bluetooth ID")) {
                        model.returnToPreviousPeripheral()
                    }.buttonStyle(KinesisButtonStyle())
                }
            }
            if model.backedUp {
                Text(tr("연결을 끊은 뒤 같은 밴드의 누락된 키만 복원할 수 있어요. 등록 해제 시 백업도 삭제됩니다.",
                        "Disconnect to restore missing keys for this band. Forgetting the band deletes its backup."))
            }
            if let ok = model.protectionResult {
                Text(ok ? tr("키체인 확인 완료", "Keychain verified") : tr("키가 다르거나 키체인에 접근할 수 없습니다.", "Different identity or Keychain unavailable."))
            }
            if model.live, !model.otaChecks.isEmpty || model.firmwareStatus?.canVerifyPair == true {
                VerificationSummary(status: model.firmwareStatus, checks: model.otaChecks)
            }
            if let progress = model.recoveryProgress, !progress.isPairReport || model.otaChecks.isEmpty {
                Text(progressText(progress))
            }
            if let details = model.recoveryDetails {
                RecoveryDetailView(details: details, stopped: model.recoveryProgress == .stopped)
            }
            if !model.otaReport.isEmpty {
                let lines = model.otaReport.map { entry in
                    if entry.hasSuffix(" info S3") { return entry + tr(" (파일 수신 완료)", " (file present)") }
                    return entry
                }
                Text(tr("최근 OTA 응답 · ", "Last OTA replies · ") + lines.joined(separator: "  /  "))
                    .monospacedDigit().foregroundStyle(KinesisStyle.secondary)
            }
            if model.live, model.firmwareDevice?.software == "770435744" {
                UpdatePanel(model: model).id(model.connectionID)
            }
            if model.live, model.recoveryProgress != .unconfirmed, let status = model.firmwareStatus, status.canCancel {
                recoveryActions(status)
            }
        }
        .font(KinesisType.caption).fixedSize(horizontal: false, vertical: true)
        .confirmationDialog(tr("누락된 등록 키를 복원할까요?", "Restore missing keys?"), isPresented: $restore, titleVisibility: .visible) {
            Button(tr("복원", "Restore")) { model.restoreIdentity() }
        }
        .alert(item: $pending) { request in
            Alert(title: Text(request.title),
                  message: Text(request.file == nil ?
                    tr("밴드에 남은 미설치 전송을 폐기합니다. 설치한 버전은 바뀌지 않습니다.", "Discard the pending update on the band. The installed version stays unchanged.") :
                    tr("충전기에 올려놓으세요. 중단 지점부터 밴드로 전송하고 검증까지만 합니다. 설치하지 않습니다.", "Keep the band charging. Transfer the remainder and verify only. No installation.")),
                  primaryButton: .destructive(Text(tr("진행", "Continue"))) {
                      model.recoverTransfer(file: request.file, expected: request.status, session: request.session)
                  }, secondaryButton: .cancel())
        }
    }

    private func progressText(_ progress: RecoveryProgress) -> String {
        switch progress {
        case .verification(let fw, let ml):
            tr("밴드 검증 · 펌웨어 ", "Band verification · FW ") + (fw == 0 ? "OK" : "#"+String(fw))
                + " · ML " + (ml == 0 ? "OK" : "#"+String(ml))
        case .checking: tr("밴드 상태 재확인 중", "Checking band state")
        case .sending(let percent): tr("전송 중 ", "Transferring ") + String(percent) + "%"
        case .verified: tr("검증 완료 · 설치 대기", "Verified · staged")
        case .cancelled: tr("전송 취소 및 대기 상태 확인", "Cancelled · idle confirmed")
        case .stopped: tr("작업 중단 · OTA 상태를 확인하세요.", "Stopped · check OTA status.")
        case .committing: tr("설치 요청 전송 중 · 충전기를 유지하세요", "Requesting installation · keep charging")
        case .restarting: tr("재부팅 및 재연결 대기 중", "Waiting for restart and reconnection")
        case .unconfirmed: tr("설치 결과 미확인 · 재연결 후 실행 버전을 확인하세요.", "Installation unconfirmed. Check the running version after reconnecting.")
        case .installed: tr("재연결 완료 · 1107599527 실행 확인", "Reconnected · running 1107599527")
        }
    }

    @ViewBuilder private func recoveryActions(_ status: FirmwareStatus) -> some View {
        if !model.backedUp { Text(tr("복구 전에 등록 키를 백업하세요.", "Back up the identity first.")) }
        HStack {
            if status.canVerifyPair {
                Button(tr("두 파일 검증만", "Verify both only")) { model.verifyFiles() }
                    .buttonStyle(KinesisButtonStyle())
            }
            if status.state == 3 && status.canVerifyPair && status.reason == 0 {
                Button(tr("ML만 검증", "Verify ML only")) { model.verifyFiles(modelOnly: true) }
                    .buttonStyle(KinesisButtonStyle())
            }
            if status.canResume {
                Menu(tr("1107599527 이어받기…", "Resume 1107599527…")) {
                    Button("FW/fw_blob.bin") { choose(.firmware, status) }
                    Button("ML/ml_blob.bin") { choose(.model, status) }
                }
            }
            Button(tr("미설치 전송 취소…", "Discard pending transfer…")) {
                pending = Request(session: model.connectionID, status: status, file: nil,
                                  title: tr("미설치 전송을 취소할까요?", "Discard pending transfer?"))
            }
        }.disabled(reading || !model.backedUp || model.queryingOTA || model.modelControlsUnavailable)
        if reading { Text(tr("패키지 확인 중…", "Checking package…")) }
        if invalid { Text(tr("파일 또는 연결이 일치하지 않습니다.", "File or connection mismatch.")) }
    }

    private func choose(_ item: RecoveryItem, _ status: FirmwareStatus) {
        let session = model.connectionID
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.zip]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        reading = true
        invalid = false
        Task {
            defer { reading = false }
            let file = await Task.detached { try? RecoveryArchive.read(url, item: item) }.value
            guard let file, model.connectionID == session, model.live, model.firmwareStatus == status else { invalid = true; return }
            pending = Request(session: session, status: status, file: file,
                              title: tr("이어받기 · ", "Resume · ") + "1107599527 " + item.path)
        }
    }
}

private extension RecoveryProgress {
    var isPairReport: Bool {
        if case .verification = self { return true }
        return false
    }
}

struct VerificationSummary: View {
    let status: FirmwareStatus?
    let checks: [RecoveryItem: FileVerification]
    @Environment(\.locale) private var locale

    private func tr(_ ko: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ko" ? ko : en
    }

    func outcome(_ item: RecoveryItem) -> FileVerification {
        if let result = checks[item] { return result }
        let version = item == .firmware ? status?.staged : status?.model
        return version == RecoveryFile.version ? .matchingVersion : .unknown
    }

    private func label(_ result: FileVerification) -> (String, String, Color) {
        switch result {
        case .verified:
            (tr("검증 성공", "Verified") + " · #0", "checkmark.circle.fill", KinesisStyle.green)
        case .matchingVersion, .matchingVersionRejected:
            (tr("동일 버전 · 검증 미확인", "Version matches · unverified") + (result == .matchingVersionRejected ? " · #202" : ""),
             "questionmark.circle", KinesisStyle.secondary)
        case .unavailable:
            (tr("현재 상태에서 검증 불가", "Cannot verify in current state") + " · #205", "exclamationmark.circle", KinesisStyle.warning)
        case .unknown:
            (tr("응답 대기", "Awaiting reply"), "clock", KinesisStyle.secondary)
        case .rejected(let code):
            (tr("요청 거절", "Request rejected") + " · #\(code)", "xmark.circle", KinesisStyle.warning)
        }
    }

    private func row(_ title: String, _ item: RecoveryItem) -> some View {
        let (message, symbol, color) = label(outcome(item))
        return HStack(spacing: 8) {
            Text(title).fontWeight(.medium)
            Spacer(minLength: 4)
            Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
            Text(message).monospacedDigit().multilineTextAlignment(.trailing)
        }.accessibilityElement(children: .combine)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(tr("이번 연결의 파일 검증", "File checks this connection") + " · \(RecoveryFile.version)")
                .fontWeight(.semibold)
            row(tr("펌웨어", "Firmware"), .firmware)
            row("ML", .model)
            Divider()
            DisclosureGroup(tr("검증 상태 안내", "Verification details")) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(tr("#0  파일 검증 요청이 성공했습니다.", "#0  The band accepted the file verification."))
                    Text(tr("#202  전송 시작이 거절됐습니다. 버전이 같아도 검증 결과는 알 수 없습니다.",
                            "#202  Transfer refused. A matching version does not prove verification."))
                    Text(tr("#205  현재 상태에서 밴드가 요청을 거절했습니다.", "#205  The band refused the request in its current state."))
                }.foregroundStyle(KinesisStyle.secondary).padding(.top, 4)
            }
        }.padding(12).background(KinesisStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}

struct RecoveryDetailView: View {
    let details: RecoveryDetails
    let stopped: Bool
    @Environment(\.locale) private var locale
    private func tr(_ ko: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ko" ? ko : en
    }

    private var phase: String {
        switch details.phase {
        case .status: tr("상태 확인", "Status")
        case .info: "TransferInfo"
        case .chunk: tr("데이터 전송", "Transfer")
        case .verify: tr("파일 검증", "Verify")
        case .confirm: tr("최종 상태 확인", "Confirm status")
        case .complete: tr("완료", "Complete")
        }
    }

    private func bytes<T: BinaryInteger>(_ value: T?) -> String {
        value.map { String($0) + " B" } ?? tr("미보고", "Not reported")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text((details.item == .model ? "ML" : "FW") +
                 (details.total == nil ? tr(" 직접 검증", " direct verification") : tr(" 이어받기", " resume")))
                .fontWeight(.semibold)
            Text((stopped ? tr("중단 단계 · ", "Stopped at · ") : tr("단계 · ", "Step · ")) + phase)
            if let total = details.total {
                if let id = details.transferID {
                    Text(tr("전송 ID · ", "Transfer ID · ") + String(id) +
                         (id == 2 ? tr(" (펌웨어 검증 직후)", " (after firmware verification)") : tr(" (단독)", " (standalone)")))
                }
                Text("TransferInfo · " + (details.transferState.map { "S" + String($0) } ?? tr("미보고", "Not reported")))
                Text(tr("전송 버퍼 · ", "Transfer buffer · ") + bytes(details.bufferBytes))
                Text(tr("이어받기 시작 위치 · ", "Resume offset · ") + bytes(details.reportedOffset))
                Text(tr("수신 확인 · ", "Confirmed · ") + bytes(details.received) + " / " + bytes(total))
                if stopped, let count = details.received, count < total {
                    Text(tr("중단 위치 · ", "Stopped at byte · ") + bytes(count))
                }
            }
            if let code = details.verifyCode {
                Text(tr("검증 응답 · #", "Verify reply · #") + String(code))
            } else {
                Text(tr("검증 응답 없음", "No verify reply"))
            }
            if let code = details.replyStatus { Text("RPC #"+String(code)) }
            if let code = details.otaError { Text("OTA #"+String(code)) }
            if let code = details.embeddedVerifyError, details.verifyCode != code {
                Text(tr("내부 검증 코드 · #", "Embedded verify code · #") + String(code))
            }
            if details.timeout { Text(tr("응답 시간 초과", "Reply timed out")) }
            if details.nack {
                Text("NACK · " + (details.nackReason ?? tr("사유 미보고 또는 해석 불가", "Reason absent or unreadable")))
            }
            if !details.responseFields.isEmpty {
                Text(tr("응답 필드 · ", "Reply fields · ") + details.responseFields.joined(separator: " · "))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading)
            .padding(12).background(KinesisStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}
