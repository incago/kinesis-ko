import AppKit
import JavaScriptCore
import SwiftUI
import KinesisCore
import UniformTypeIdentifiers

@MainActor final class JamoLab: ObservableObject {
    enum Mode: String, CaseIterable { case sentence = "문장 학습", register = "패턴 등록", read = "자모 입력" }
    @Published var mode = Mode.register { didSet { if oldValue != mode { cancel() } } }
    @Published var target = "ㅎ" { didSet { clearSuggestion() } }
    @Published private(set) var templates = JamoTemplates()
    @Published private(set) var choices: [String] = []
    @Published private(set) var message = ""
    @Published private(set) var capturing = false
    @Published private(set) var text = ""
    static let prompts = [
        "나도 가", "무궁화 꽃이 활짝 피었습니다", "다람쥐 헌 쳇바퀴에 타고파", "키위와 포도를 맛있게 먹었다",
        "친구와 함께 학교에 갔습니다", "맑은 하늘에 구름이 떠 있다", "야구를 하자", "여우가 웃어요",
        "우유를 마셔요", "오리가 걷는다", "달이 뜬다", "바다가 푸르다", "고양이가 자요", "토끼가 뛴다",
        "한글을 쓰자", "기차를 타요", "사과를 먹어요", "지도를 펴요", "커피를 마시자", "하루가 길다",
        "비가 온다", "손을 잡아요", "학교에 가요", "연필로 그려요", "구름이 흘러간다", "파도가 친다",
        "코끼리가 커요", "자전거를 타자", "하늘을 봐요", "오늘도 반가워요"
    ]
    @Published var prompt = 0 { didSet { cancel() } }
    var sentence: String { Self.prompts[prompt] }
    @Published private(set) var review = [SentenceUnit]()
    @Published var excluded = Set<Int>()
    @Published private(set) var detected = 0
    @Published private(set) var completed = Set<Int>()
    private var sentenceWindow = SentenceWindow()
    private var priorBatch: (JamoTemplates, Set<Int>)?
    var canUndoBatch: Bool { priorBatch != nil }
    func discardReview() {
        review = []; excluded = []; detected = 0; sentenceWindow = SentenceWindow()
    }
    func acceptSentence() {
        guard !capturing, !review.isEmpty else { return }
        var updated = templates
        var added = 0
        do {
            for (index, unit) in review.enumerated() where !excluded.contains(index) {
                for part in unit.parts {
                    guard let trace = part.trace, updated.count(for: part.symbol) < 8 else { continue }
                    try updated.add(trace, for: part.symbol)
                    added += 1
                }
            }
            guard added > 0 else { throw SentenceIssue.full }
            priorBatch = (templates, completed)
            templates = updated
            completed.insert(prompt)
            discardReview()
            message = "패턴 \(added)개를 메모리에 추가했어요. 자모 입력에서 시험해 보세요."
        } catch { message = error.localizedDescription }
    }
    func undoBatch() {
        guard let priorBatch, !capturing else { return }
        (templates, completed) = priorBatch
        self.priorBatch = nil
        message = "마지막 문장 학습을 취소했어요."
    }
    private var events = [String]()
    private var window = JamoWindow()
    private lazy var context: JSContext? = {
        guard let js = JSContext(), let url = Bundle.kinesis.url(forResource: "hangul", withExtension: "js"),
              let script = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        js.evaluateScript(script)
        return js.exception == nil ? js : nil
    }()

    private func clearSuggestion() { choices = []; message = "" }

    func edit(_ event: String) {
        var next = events
        if event == "delete" { _ = next.popLast() }
        else if event == "clear" { next.removeAll() }
        else if JamoTemplates.symbols.contains(event) || event == "|" || event == " " { next.append(event) }
        else { return }
        guard let js = context, let result = js.objectForKeyedSubscript("Hangul")?
            .invokeMethod("compose", withArguments: [next]), result.isString, let value = result.toString() else {
            message = "한글 조합기를 불러오지 못했어요."; return
        }
        events = next
        text = value
        clearSuggestion()
    }

    func begin() {
        guard !capturing, review.isEmpty else { return }
        clearSuggestion()
        window = JamoWindow()
        discardReview()
        capturing = true
    }
    func receive(_ sample: BandInferenceSample) {
        guard capturing else { return }
        if mode == .sentence {
            sentenceWindow.receive(sample)
            if detected != sentenceWindow.detected { detected = sentenceWindow.detected }
        } else { window.receive(sample) }
    }
    func cancel() {
        discardReview()
        window = JamoWindow()
        capturing = false
        clearSuggestion()
    }
    func end() {
        guard capturing else { return }
        capturing = false
        defer { window = JamoWindow() }
        do {
            switch mode {
            case .sentence:
                defer { sentenceWindow = SentenceWindow(); detected = 0 }
                review = try sentenceWindow.finish(sentence)
                message = "자모 경계는 추정값입니다. 잘못 쓴 음절을 빼고 적용하세요."
            case .register:
                try templates.add(window.finish(), for: target)
                priorBatch = nil
                message = "\(target) 등록 완료 · \(templates.count(for: target))회"
            case .read:
                choices = try templates.candidates(for: window.finish())
                message = "가까운 후보부터 표시합니다. 맞는 자모가 없으면 다시 쓰세요."
            }
        } catch { message = error.localizedDescription }
    }
    func undo() { priorBatch = nil; templates.undo(target); clearSuggestion() }

    func save() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "kinesis-ko-right.json"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try templates.data().write(to: url, options: .atomic)
            message = "패턴을 저장했어요."
        } catch { message = error.localizedDescription }
    }
    func load() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.message = "불러오면 현재 등록한 패턴을 교체합니다. 기존 패턴은 먼저 저장해 주세요."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            let data = try Data(contentsOf: url, options: .mappedIfSafe)
            templates = try JamoTemplates(data: data)
            priorBatch = nil; completed = []; discardReview()
            clearSuggestion()
            message = "\(templates.count)개 자모의 패턴을 불러왔어요."
        } catch { message = error.localizedDescription }
    }
}

struct JamoPanel: View {
    @ObservedObject var lab: JamoLab
    let ready: Bool
    let offline: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack {
                PillTray(options: JamoLab.Mode.allCases.map { Choice($0, $0.rawValue) },
                         selection: lab.mode, select: { lab.mode = $0 }, label: "한글 필기 기능")
                Spacer()
                Text("자모  \(lab.templates.count) / 24").monospacedDigit().font(KinesisType.caption).foregroundStyle(KinesisStyle.secondary)
                Button("열기") { lab.load() }.buttonStyle(KinesisButtonStyle())
                Button("저장") { lab.save() }.buttonStyle(KinesisButtonStyle()).disabled(lab.templates.count == 0)
            }.disabled(lab.capturing || !lab.review.isEmpty)
            if lab.mode == .sentence {
                SentencePanel(lab: lab, ready: ready)
            } else if lab.mode == .register {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 5) {
                    ForEach(JamoTemplates.symbols, id: \.self) { jamo in
                        Button { lab.target = jamo } label: {
                            VStack(spacing: 1) {
                                Text(jamo).font(.system(size: 18, weight: .medium))
                                Text("\(lab.templates.count(for: jamo))회").font(.caption2)
                            }.frame(maxWidth: .infinity).padding(.vertical, 5)
                            .background(lab.target == jamo ? KinesisStyle.accent.opacity(0.24) : KinesisStyle.surface,
                                        in: RoundedRectangle(cornerRadius: 8))
                        }.buttonStyle(.plain)
                    }
                }.disabled(lab.capturing)
                HStack {
                    Text("‘\(lab.target)’ 한 번 쓰기 · 같은 자모를 3회 정도 등록해 보세요.")
                    Spacer()
                    Button("마지막 등록 취소") { lab.undo() }
                        .disabled(lab.capturing || lab.templates.count(for: lab.target) == 0)
                }
            } else {
                Text(lab.text.isEmpty ? "입력한 한글이 여기에 표시됩니다" : lab.text)
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(lab.text.isEmpty ? KinesisStyle.secondary : KinesisStyle.ink)
                    .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
                    .padding(14).background(KinesisStyle.surface, in: RoundedRectangle(cornerRadius: 14))
                    .textSelection(.enabled)
                HStack {
                    Button("글자 확정") { lab.edit("|") }
                    Button("띄어쓰기") { lab.edit(" ") }
                    Button("한 단계 취소") { lab.edit("delete") }
                    Button("지우기") { lab.edit("clear") }
                    Spacer()
                    Button("복사") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(lab.text, forType: .string)
                    }.disabled(lab.text.isEmpty)
                }.disabled(lab.capturing)
                if !lab.choices.isEmpty {
                    HStack {
                        Text("후보")
                        ForEach(lab.choices, id: \.self) { jamo in
                            Button(jamo) { lab.edit(jamo) }.buttonStyle(KinesisButtonStyle(prominent: true))
                        }
                    }
                }
            }
            if offline && lab.mode == .read {
                Text("기기 없이 조합 연습 · 자모를 눌러 입력하세요. 패턴은 등록되지 않습니다.")
                    .font(KinesisType.caption)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8)) {
                    ForEach(JamoTemplates.symbols, id: \.self) { jamo in
                        Button(jamo) { lab.edit(jamo) }.frame(maxWidth: .infinity)
                    }
                }
            } else if lab.mode != .sentence {
                captureControls
            }
            if !lab.message.isEmpty { Text(lab.message).font(KinesisType.caption) }
            Text("실험용 · 등록한 패턴은 저장을 눌러야 파일로 남습니다. 개인 필기 정보가 포함돼요.")
                .font(KinesisType.caption).foregroundStyle(KinesisStyle.secondary)
        }
    }

    private var captureControls: some View {
        HStack {
            Button(lab.capturing ? "수집 완료  ·  Space" : "한 자모 시작  ·  Space") {
                if lab.capturing { lab.end() } else { lab.begin() }
            }.buttonStyle(KinesisButtonStyle(prominent: true)).keyboardShortcut(.space, modifiers: [])
                .disabled(!ready || (lab.mode == .read && lab.templates.count < 2))
            if lab.capturing { Button("취소") { lab.cancel() } }
            Text(lab.capturing ? "오른손 검지로 쓰고 잠시 멈춘 뒤 완료하세요." :
                 lab.mode == .read && lab.templates.count < 2 ? "서로 다른 자모를 2개 이상 등록하세요." :
                 "왼손으로 시작과 끝에 한 번씩 누르세요.")
                .font(KinesisType.caption).foregroundStyle(KinesisStyle.secondary)
        }
    }
}
