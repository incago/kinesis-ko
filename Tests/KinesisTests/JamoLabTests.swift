import Foundation
import Testing
@testable import KinesisCore
@testable import Kinesis

// Same top English letter for every example. Only weaker outputs encode the
// synthetic class, so remapping English characters cannot pass the test.
private func frame(_ feature: Int, _ n: Int, weight: Float = 0.33) throws -> BandInferenceSample {
    var data = Data()
    for i in 0..<100 {
        let p: Float = feature == 99 ? (i == 99 ? 1 : 0) : (i == 0 ? 1-weight : (i == feature ? weight : 0))
        var bits = log(max(p, 1e-30)).bitPattern.littleEndian
        withUnsafeBytes(of: &bits) { data.append(contentsOf: $0) }
    }
    return try BandInferenceSample(payload: BandWire.field(1, UInt64(n)) + BandWire.field(2, UInt64(n+1)*156_250)
        + BandWire.field(3, data) + BandWire.field(10, 3))
}

private func trace(_ features: [Int], weight: Float = 0.33) throws -> JamoTrace {
    var window = JamoWindow()
    for (i, feature) in features.enumerated() {
        window.receive(try frame(feature, i, weight: weight))
    }
    return try window.finish()
}

@Suite(.serialized) @MainActor struct JamoLabTests {
    @Test func registerAndRankAllSymbols() throws {
        var profile = JamoTemplates()
        for (i, jamo) in JamoTemplates.symbols.enumerated() {
            try profile.add(trace([99, 1+i, 30, 99]), for: jamo)
        }
        let loaded = try JamoTemplates(data: profile.data())
        let exported = String(decoding: try profile.data(), as: UTF8.self)
        let earlier = exported.replacingOccurrences(of: "kinesis-ko.", with: "legacy.")
        let migrated = try JamoTemplates(data: Data(earlier.utf8))
        #expect(migrated.count == loaded.count)
        let unknown = exported.replacingOccurrences(of: ".sqrt.v1", with: ".sqrt.v2")
        #expect(throws: JamoError.invalid) { try JamoTemplates(data: Data(unknown.utf8)) }
        #expect(loaded.count == 24)
        for (i, jamo) in JamoTemplates.symbols.enumerated() {
            let prediction = try loaded.candidates(for: trace([1+i, 1+i, 30, 99], weight: 0.28))
            #expect(prediction.first == jamo)
            #expect(prediction.count == 3)
        }
        #expect(throws: (any Error).self) { try JamoTemplates(data: Data("{}".utf8)) }
        #expect(throws: JamoError.invalid) { try profile.add(trace([1,2,3]), for: "A") }
        profile.undo("ㄱ")
        #expect(profile.count == 23)
    }

    @Test func rejectUnusableWindows() throws {
        #expect(throws: JamoError.quiet) { try trace([99,99,99,99]) }
        #expect(throws: JamoError.tooShort) { try trace([1,2]) }
        #expect(throws: JamoError.tooLong) { try trace(Array(repeating: 1, count: 65)) }
        #expect(throws: JamoError.insufficient) { try JamoTemplates().candidates(for: trace([1,2,3])) }
        var window = JamoWindow()
        window.receive(try frame(1,0))
        window.receive(try frame(1,0))
        window.receive(try frame(1,1))
        #expect(throws: JamoError.tooShort) { try window.finish() }
        window.receive(try frame(1,3))
        #expect(throws: JamoError.gap) { try window.finish() }
    }

    @Test func composeAndCorrect() {
        let lab = JamoLab()
        for j in "ㅇㅏㄴㄴㅕㅇㅎㅏㅅㅓㅣㅇㅛ" { lab.edit(String(j)) }
        #expect(lab.text == "안녕하세요")
        lab.edit("delete")
        #expect(lab.text == "안녕하셍")
        lab.edit("clear")
        #expect(lab.text.isEmpty)
    }

    @Test func bandSessionToKoreanText() async throws {
        let connection = RecordedConnection()
        let model = BandModel(defaults: MemoryDefaults(), connection: connection, sessionStore: SavedSessionStore())
        func send(_ payload: BandEvent.Payload) {
            connection.send(payload, at: ProcessInfo.processInfo.systemUptime)
        }
        func waitFor(_ condition: () -> Bool) async throws {
            for _ in 0..<200 {
                if condition() { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            try #require(condition())
        }
        model.selectedAddress = "test-band"; model.connect()
        send(.connected); send(.heartbeat); model.developerMode = true
        let recording = BandModelRecording(model: model, mode: .handwriting, saves: true)
        recording.start(korean: true)
        try await waitFor { connection.modelCaptureRequests == [true] }
        send(.modelCaptureState(.init(phase: .ready, message: "ready")))
        try await waitFor { recording.phase == .recording }
        #expect(!connection.rawEMGMode && recording.folder == nil)
        let lab = recording.jamoLab
        var seq = 0
        for mode in [JamoLab.Mode.register, .read] {
            lab.mode = mode
            for (i, symbol) in "ㅎㅏㄴㄱㅡㄹ".enumerated() {
                if mode == .register { lab.target = String(symbol) }
                lab.begin()
                for feature in [99, 1+i, 30, 99] {
                    send(.inferenceFrame(try frame(feature, seq, weight: mode == .register ? 0.33 : 0.30)))
                    seq += 1
                }
                try await waitFor { recording.inferenceCount == seq }
                let before = lab.text
                lab.end()
                #expect(lab.text == before)
                if mode == .read {
                    let candidate = try #require(lab.choices.first)
                    #expect(candidate == String(symbol))
                    lab.edit(candidate)
                }
            }
        }
        #expect(lab.text == "한글")
        #expect(recording.candidateText.isEmpty)
        lab.begin()
        recording.finish()
        #expect(!lab.capturing)
        try await waitFor { connection.modelCaptureRequests == [true, false] }
        send(.modelCaptureState(.init(phase: .finished, message: "restored", restorationVerified: true)))
        try await waitFor { recording.done }
        #expect(recording.problem == nil)
    }
}

import SwiftUI

@Test @MainActor func jamoPanelRender() throws {
    guard let directory = ProcessInfo.processInfo.environment["KINESIS_JAMO_RENDER_DIR"] else { return }
    let lab = JamoLab()
    for (i, name) in ["register", "offline", "candidates"].enumerated() {
        if i == 1 {
            for (index, symbol) in "ㅎㅏㄴㄱㅡㄹ".enumerated() {
                lab.target = String(symbol)
                lab.begin()
                for n in 0..<4 { lab.receive(try frame(index+1, n)) }
                lab.end()
            }
            lab.mode = .read
            for j in "ㅎㅏㄴㄱㅡ" { lab.edit(String(j)) }
        }
        if i == 2 {
            lab.begin()
            for n in 0..<4 { lab.receive(try frame(6, n)) }
            lab.end()
        }
        let panel = JamoPanel(lab: lab, ready: i != 1, offline: i == 1)
            .frame(width: 478).padding(24).background(Field()).foregroundStyle(KinesisStyle.ink)
            .environment(\.colorScheme, .light).environment(\.motionless, true)
        let renderer = ImageRenderer(content: panel)
        let image = try #require(renderer.cgImage)
        let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try #require(png).write(to: URL(fileURLWithPath: directory).appendingPathComponent("jamo-\(name).png"))
    }
}

@Test @MainActor func sentenceLearningIsOptInAndReversible() throws {
    let lab = JamoLab()
    lab.mode = .sentence
    for prompt in JamoLab.prompts { #expect(try !SentenceWindow.labels(prompt).isEmpty) }
    let labels = try SentenceWindow.labels("무궁화 꽃이 활짝 피었습니다.")
    #expect(labels[2].1 == ["ㅎ","ㅘ"])
    #expect(labels[3].1 == ["ㄲ","ㅗ","ㅊ"])
    #expect(labels.count == 12)
    func record() throws {
        lab.begin()
        for (i, value) in [1,1,2,2,99,99,99,99,3,3,4,4,99,99,99,99,5,5,6,6].enumerated() {
            lab.receive(try frame(value,i))
        }
        #expect(lab.detected == 3)
        lab.end()
    }
    try record()
    #expect(lab.review.count == 3)
    #expect(lab.templates.count == 0)
    lab.cancel()
    #expect(lab.review.isEmpty && lab.templates.count == 0)
    try record()
    lab.excluded.insert(1)
    lab.acceptSentence()
    #expect(lab.templates.count(for: "ㄷ") == 0)
    #expect(lab.templates.count(for: "ㅏ") == 2)
    #expect(lab.completed == [0])
    let reopened = try JamoTemplates(data: lab.templates.data())
    #expect(try reopened.candidates(for: trace([1,1,1])).first == "ㄴ")
    lab.undoBatch()
    #expect(lab.templates.count == 0 && lab.completed.isEmpty)
}

@Test @MainActor func sentenceGapsAndWrongCountsNeverCommit() throws {
    let lab = JamoLab()
    lab.mode = .sentence
    for indices in [[1,2,3,4], [1,3,4,5]] {
        lab.begin()
        for i in indices { lab.receive(try frame(i,i)) }
        lab.end()
        #expect(lab.review.isEmpty && !lab.message.isEmpty)
        lab.acceptSentence()
        #expect(lab.templates.count == 0)
    }
}
