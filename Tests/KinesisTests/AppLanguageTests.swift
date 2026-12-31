import AppKit
import Foundation
import Testing
import KinesisCore
@testable import Kinesis

@Test func displayLanguagesCoverPagesAndActions() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    for language in AppLanguage.allCases {
        let url = root.appendingPathComponent("Packaging/\(language.rawValue).lproj/Localizable.strings")
        let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let strings = try #require(values as? [String: String])
        if language == .korean {
            let pages = AppPage.allCases.map(\.rawValue)
            let actions = MacAction.allCases.map { $0.title.lowercased() }
            for key in pages + actions + ["display language", "active mode"] {
                #expect(strings[key]?.isEmpty == false, "Missing translation for \(key)")
            }
        }
    }
}

@Test @MainActor func transferButtonsFitMinimumBandPageWidth() throws {
    let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        .deletingLastPathComponent().deletingLastPathComponent()
    let width = WorkspaceSize.minimum.width - WorkspaceSize.sidebar - 64
    for language in AppLanguage.allCases {
        let url = root.appendingPathComponent("Packaging/\(language.rawValue).lproj/Localizable.strings")
        let values = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        let strings = try #require(values as? [String: String])
        var total: CGFloat = 12
        for key in ["Export encrypted key…", "Import encrypted key…"] {
            let label = try #require(strings[key])
            total += 36 + (label as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 13, weight: .medium)]).width
        }
        #expect(total <= width)
    }
}
