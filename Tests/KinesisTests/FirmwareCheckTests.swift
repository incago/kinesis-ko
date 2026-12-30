import Foundation
import Testing
@testable import Kinesis

@Test func onlyFirmwareMetadataQueries() throws {
    for unified in [true, false] {
        let req = try FirmwareCheck.request(unified: unified, alternate: false, serial: "TEST123", version: "120", token: "example_token")
        #expect(req.url?.absoluteString == "https://ar-genai.graph.meta.com/graphql")
        #expect(req.httpMethod == "POST")
        let text = String(decoding: try #require(req.httpBody), as: UTF8.self).removingPercentEncoding ?? ""
        #expect(text.contains("TEST123") && text.contains("120") && text.contains("purpose=fetch"))
        #expect(!text.contains("example_token"))
        #expect(text.contains(unified ? "FetchConstellationUpdates" : "FetchSystemUpdates"))
    }
}

@Test func firmwareOffersNeverReturnLinksOrMistakeErrorsForNoUpdate() {
    func parse(_ text: String) -> FirmwareCheck.Result {
        FirmwareCheck.parse(Data(text.utf8), status: 200, serial: "TEST123")
    }
    let response = #"for (;;);{"data":{"xar_constellation_updates":{"constellation_updates_response_info":[{"device_serial":"TEST123","firmware_update_info":{"file_uri":"https://example.invalid/update","target_version":456}}]}}}"#
    #expect(parse(response) == .offers(["456"], partial: false))
    #expect(parse(response.replacingOccurrences(of: "TEST123", with: "UNKNOWN")) == .failure("API"))
    #expect(parse(#"{"data":{"xar_fetch_constellation_system_updates":{"fetch_update_info_list":[]}}}"#) == .offers([], partial: false))
    #expect(parse(#"{"errors":[{"message":"private","code":190}]}"#) == .failure("Meta 190"))
    #expect(parse(#"{"data":{}}"#) == .failure("API"))
}

@Test func localRecoveryArchiveMatchesBothMembersWhenAvailable() throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("local/firmware/1107599527.zip")
    guard FileManager.default.fileExists(atPath: url.path) else { return }
    _ = try RecoveryArchive.read(url, item: .firmware)
    _ = try RecoveryArchive.read(url, item: .model)
}
