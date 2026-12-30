import SwiftUI
import KinesisCore

struct SentencePanel: View {
    @ObservedObject var lab: JamoLab
    let ready: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Menu("예문 선택  ·  \(lab.prompt + 1) / \(JamoLab.prompts.count)") {
                    ForEach(JamoLab.prompts.indices, id: \.self) { i in
                        Button((lab.completed.contains(i) ? "✓  " : "") + JamoLab.prompts[i]) { lab.prompt = i }
                    }
                }.fixedSize()
                Spacer()
                Text("학습 완료  \(lab.completed.count) / \(JamoLab.prompts.count)").font(KinesisType.caption).monospacedDigit().foregroundStyle(KinesisStyle.secondary)
                Button("다음 예문") { lab.prompt = (lab.prompt + 1) % JamoLab.prompts.count }
            }.disabled(lab.capturing || !lab.review.isEmpty)
            VStack(alignment: .leading, spacing: 9) {
                Text(lab.sentence).font(.system(size: 28, weight: .semibold)).tracking(-0.5)
                Text("한 글자씩 쓰고 1초 쉬세요. 띄어쓰기는 건너뛰세요.").font(KinesisType.body).foregroundStyle(KinesisStyle.secondary)
                if lab.capturing {
                    let count = lab.sentence.filter { !$0.isWhitespace }.count
                    Text("감지한 음절  \(lab.detected) / \(count)").monospacedDigit()
                    ProgressView(value: Double(min(count, lab.detected)), total: Double(count))
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
                .padding(22)
                .background(KinesisStyle.surface, in: RoundedRectangle(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(lab.capturing ? KinesisStyle.accent : KinesisStyle.line))
            if lab.review.isEmpty {
                HStack {
                    Button(lab.capturing ? "문장 완료  ·  Space" : "학습 시작  ·  Space") {
                        if lab.capturing { lab.end() } else { lab.begin() }
                    }.buttonStyle(KinesisButtonStyle(prominent: true)).keyboardShortcut(.space, modifiers: [])
                        .disabled(!ready)
                    if lab.capturing { Button("취소") { lab.cancel() } }
                    else if !ready { Text("먼저 손글씨 입력을 켜세요.").font(KinesisType.caption) }
                    Spacer()
                    if lab.canUndoBatch && !lab.capturing { Button("마지막 문장 취소") { lab.undoBatch() } }
                }
            } else {
                Text("음절을 눌러 제외하거나 다시 선택하세요. 회색 자모는 추가하지 않습니다.").font(KinesisType.caption)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 78))], spacing: 8) {
                    ForEach(lab.review.indices, id: \.self) { i in
                        let unit = lab.review[i]
                        let included = !lab.excluded.contains(i)
                        Button {
                            if included { lab.excluded.remove(i) } else { lab.excluded.insert(i) }
                        } label: {
                            VStack(spacing: 5) {
                                Text(unit.letter).font(.headline).strikethrough(!included)
                                HStack(spacing: 3) {
                                    ForEach(unit.parts.indices, id: \.self) { j in
                                        let part = unit.parts[j]
                                        Text(part.symbol).foregroundStyle(part.trace == nil || lab.templates.count(for: part.symbol) >= 8 ? KinesisStyle.secondary : KinesisStyle.ink)
                                    }
                                }
                            }.frame(maxWidth: .infinity).padding(.vertical, 8)
                                .background(included ? KinesisStyle.accent.opacity(0.18) : KinesisStyle.surface, in: RoundedRectangle(cornerRadius: 10))
                        }.buttonStyle(.plain)
                    }
                }
                Text("기본 자모 24개만 학습합니다. 신호가 부족한 음절과 등록 한도 8회에 도달한 자모는 건너뜁니다.").font(KinesisType.caption)
                HStack {
                    Button("선택한 패턴 적용") { lab.acceptSentence() }.buttonStyle(KinesisButtonStyle(prominent: true))
                    Button("다시 쓰기") { lab.cancel() }
                }
            }
        }
    }
}
