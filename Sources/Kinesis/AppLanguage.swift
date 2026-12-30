import SwiftUI

/// Display language is independent of the handwriting decoder.
enum AppLanguage: String, CaseIterable, Identifiable {
    case korean = "ko", english = "en"
    var id: String { rawValue }
    var title: String { self == .korean ? "한국어" : "English" }
    var locale: Locale { Locale(identifier: rawValue) }
    static let key = "kinesisDisplayLanguage"
}

struct LanguageMenu: View {
    @AppStorage(AppLanguage.key) private var language = AppLanguage.korean
    var body: some View {
        Menu {
            Picker("display language", selection: $language) {
                ForEach(AppLanguage.allCases) { item in
                    Text(verbatim: item.title).tag(item)
                }
            }.pickerStyle(.inline)
        } label: {
            Image(systemName: "globe").font(.system(size: 15))
        }
        .menuStyle(.button).menuIndicator(.hidden).fixedSize()
        .buttonStyle(KinesisIconStyle())
        .help("display language").accessibilityLabel("display language")
    }
}
