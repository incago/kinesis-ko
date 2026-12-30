import SwiftUI
import KinesisCore

struct ModelInventoryPanel: View {
    let device: FirmwareDevice
    let status: FirmwareStatus?
    @Environment(\.locale) private var locale
    private func tr(_ ko: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ko" ? ko : en
    }

    private var handwriting: String {
        switch device.handwriting {
        case true: tr("필기 모델 확인", "Handwriting present")
        case false: tr("목록에 필기 모델 없음", "No handwriting model listed")
        case nil: tr("필기 모델 미확인", "Handwriting unknown")
        }
    }

    private func identifier(_ value: String) -> some View {
        Text(verbatim: value).font(.system(.callout, design: .monospaced))
            .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    var body: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Text(tr("연결 시 실행 모델 · 활성 모드 요청 전", "Running at connection · before ACTIVE"))
                    .foregroundStyle(KinesisStyle.secondary)
                identifier(device.startupModelID ?? tr("미보고", "Not reported"))
                Text(tr("밴드가 보고한 전체 모델 목록", "Reported model inventory"))
                    .foregroundStyle(KinesisStyle.secondary)
                if device.modelIDs.isEmpty && !device.incompleteInventory {
                    Text(tr("미보고", "Not reported"))
                }
                ForEach(device.modelIDs.indices, id: \.self) { index in
                    identifier(device.modelIDs[index])
                }
                if device.incompleteInventory {
                    Text(tr("일부 모델 ID를 표시할 수 없습니다.", "Some model IDs could not be displayed."))
                }
                Divider()
                Text(tr("OTA 보고 ML 버전 · ", "OTA-reported ML version · ") +
                     (status?.model.map(String.init) ?? (status == nil
                        ? tr("OTA 상태 확인 필요", "Check OTA status") : tr("미보고", "Not reported"))))
                    .fontWeight(.medium).monospacedDigit()
                Text(tr("OTA 버전만으로는 설치 여부를 확인할 수 없습니다.",
                        "The OTA version alone does not confirm installation."))
                    .foregroundStyle(KinesisStyle.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
        } label: {
            HStack {
                Text(tr("모델 진단", "Model diagnostics")).fontWeight(.semibold)
                Spacer()
                Text(handwriting).foregroundStyle(KinesisStyle.secondary)
            }
        }
        .font(KinesisType.caption).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(KinesisStyle.surface, in: RoundedRectangle(cornerRadius: 10))
    }
}
