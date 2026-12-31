import AppKit
import KinesisCore
import SwiftUI
import UniformTypeIdentifiers

struct BandKeyTransfer: View {
    @ObservedObject var model: BandModel
    @State private var request: Request?
    @State private var result: LocalizedStringKey?

    struct Request: Identifiable {
        let id = UUID()
        let exporting: Bool
        let account: String
        let name: String
        let url: URL
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            SectionLabel(text: "Use on another Mac").padding(.bottom, 6)
            if model.selectedAddress.isEmpty {
                OpenRow(symbol: "magnifyingglass", title: "Already registered elsewhere?",
                        detail: "Find your band first, then import its .kinesiskey file.") {
                    Button("Find band for import") { model.scan() }
                        .disabled(!model.canChangePeripheral)
                }
            } else if model.live {
                OpenRow(symbol: "square.and.arrow.up", title: "Share this registration",
                        detail: "Save an encrypted .kinesiskey file for your other Mac.") {
                    Button("Export encrypted key…") { chooseFile(exporting: true) }
                        .buttonStyle(KinesisButtonStyle(prominent: true))
                        .disabled(!model.canExportKey)
                }
            } else if model.wantsConnection {
                OpenRow(symbol: "arrow.triangle.2.circlepath", title: "Automatic connection",
                        detail: "Stop retries to import a .kinesiskey file from another Mac.") {
                    Button("Stop retries") { model.disconnect() }
                }
            } else {
                OpenRow(symbol: "square.and.arrow.down", title: "Use an existing registration",
                        detail: "Choose the .kinesiskey file exported on your other Mac.") {
                    Button("Import encrypted key…") { chooseFile(exporting: false) }
                        .buttonStyle(KinesisButtonStyle(prominent: true))
                        .disabled(!model.canChangePeripheral)
                }
            }
            if let result {
                Label(result, systemImage: "checkmark.circle.fill")
                    .font(KinesisType.caption).foregroundStyle(KinesisStyle.green)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .onChange(of: model.selectedAddress) { _, _ in if request == nil { result = nil } }
        .buttonStyle(KinesisButtonStyle())
        .sheet(item: $request) { item in
            KeyPasswordSheet(model: model, request: item, result: $result)
        }
    }

    private func chooseFile(exporting: Bool) {
        result = nil
        let account = model.selectedAddress, name = model.bandName
        let panel: NSSavePanel
        if exporting {
            panel = NSSavePanel()
            panel.nameFieldStringValue = "Kinesis.kinesiskey"
        } else {
            let open = NSOpenPanel()
            open.canChooseDirectories = false
            open.allowsMultipleSelection = false
            panel = open
        }
        if let type = UTType(filenameExtension: "kinesiskey") { panel.allowedContentTypes = [type] }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        request = Request(exporting: exporting, account: account, name: name, url: url)
    }
}

private struct KeyPasswordSheet: View {
    @ObservedObject var model: BandModel
    let request: BandKeyTransfer.Request
    @Binding var result: LocalizedStringKey?
    @Environment(\.dismiss) private var dismiss
    @State private var password = ""
    @State private var confirmation = ""
    @State private var working = false
    @State private var problem: LocalizedStringKey?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.exporting ? LocalizedStringKey("Export encrypted key…") : "Import encrypted key…")
                .font(.title2.bold())
            Label { Text(verbatim: request.name) } icon: { Image(systemName: "lock.shield") }
                .foregroundStyle(KinesisStyle.secondary)
            Text(verbatim: request.url.lastPathComponent).font(.system(.callout, design: .monospaced))
                .lineLimit(1).truncationMode(.middle)
            if request.exporting {
                Text("Use a unique password of at least 12 characters. Keep it separate from the file.")
            } else {
                Text("Only import your own file for this band. The previous registration will be kept.")
            }
            SecureField("File password", text: $password).textContentType(request.exporting ? .newPassword : .password)
            if request.exporting {
                SecureField("Confirm password", text: $confirmation).textContentType(.newPassword)
                if !confirmation.isEmpty {
                    Label(password == confirmation ? LocalizedStringKey("Passwords match") : "Passwords differ",
                          systemImage: password == confirmation ? "checkmark.circle" : "exclamationmark.circle")
                        .font(KinesisType.caption)
                        .foregroundStyle(password == confirmation ? KinesisStyle.green : KinesisStyle.warning)
                }
            }
            if let problem { Text(problem).foregroundStyle(.red) }
            HStack {
                if working { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(request.exporting ? LocalizedStringKey("Encrypt and save") : "Import key") {
                    working = true
                    Task { await transfer() }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(password.isEmpty || (request.exporting && (password.count < 12 || password != confirmation)))
            }
        }
        .buttonStyle(.automatic)
        .textFieldStyle(.roundedBorder)
        .disabled(working)
        .interactiveDismissDisabled(working)
        .padding(24).frame(width: 440).fixedSize(horizontal: false, vertical: true)
    }

    private func transfer() async {
        defer { working = false }
        let pass = password, item = request
        guard !item.exporting || (pass == confirmation && pass.count >= 12) else {
            problem = "Enter the same password of at least 12 characters twice."
            return
        }
        password = ""
        confirmation = ""
        do {
            if item.exporting {
                guard model.canExportKey, model.selectedAddress == item.account else {
                    throw BandKeyArchive.Failure.unavailable
                }
                let archive = try BandIdentity.exportArchive(for: item.account, name: item.name)
                try await Task.detached(priority: .userInitiated) {
                    let data = try archive.seal(password: pass)
                    try data.write(to: item.url, options: .atomic)
                }.value
                result = "Key exported. Delete the file after verifying both Macs."
            } else {
                let archive = try await Task.detached(priority: .userInitiated) {
                    let values = try item.url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey])
                    guard values.isRegularFile == true, let size = values.fileSize,
                          (1...BandKeyArchive.limit).contains(size) else { throw BandKeyArchive.Failure.invalid }
                    let file = try FileHandle(forReadingFrom: item.url)
                    defer { try? file.close() }
                    guard let data = try file.read(upToCount: BandKeyArchive.limit + 1),
                          data.count == size else { throw BandKeyArchive.Failure.invalid }
                    return try BandKeyArchive.open(data, password: pass)
                }.value
                do { try model.importKey(archive, expected: item.account) }
                catch BandKeyArchive.Failure.mismatch { throw BandKeyArchive.Failure.mismatch }
                catch { throw BandKeyArchive.Failure.unavailable }
                result = "Key imported. Disconnect the other Mac and select Connect."
            }
            dismiss()
        } catch BandKeyArchive.Failure.mismatch {
            problem = "Check the selected band. Keep only your band nearby and stop retries."
        } catch BandKeyArchive.Failure.password {
            problem = "Use a nonblank password of 12 to 1024 bytes and at least 12 characters."
        } catch BandKeyArchive.Failure.unavailable {
            problem = "Check the connection and Keychain access."
        } catch {
            problem = request.exporting ? "Could not export. Check Keychain access and the destination." :
                "Could not open the file. Check the password and file."
        }
    }
}
