import Foundation

public struct SentencePart: Sendable {
    public let symbol: String
    public let trace: JamoTrace?
}

public struct SentenceUnit: Sendable {
    public let letter: String
    public let parts: [SentencePart]
}

public enum SentenceIssue: LocalizedError {
    case count(Int, Int), unsupported, full
    public var errorDescription: String? {
        switch self {
        case let .count(actual, expected): "감지한 음절 \(actual)개 / 예상 \(expected)개 · 글자 안에서는 이어 쓰고 글자 사이에는 1초 쉬어 주세요."
        case .unsupported: "한글 음절 1~32개를 선택하세요."
        case .full: "추가할 수 있는 패턴이 없어요. 짧은 구간과 8회 등록한 자모는 제외됩니다."
        }
    }
}

/// A bounded in-memory P3 window. Match pauses to syllables first, then estimate
/// internal boundaries. Never use an English character label as Korean ground truth.
public struct SentenceWindow {
    public init() {}
    private var frames = [[Float]]()
    private var previous: (UInt64, UInt64)?
    private var failure: JamoError?
    private var groups = [Range<Int>]()
    public var detected: Int { groups.count }
    private static let onset = Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ")
    private static let vowel = Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ")
    private static let final = Array(" ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ")

    public static func labels(_ text: String) throws -> [(String, [String])] {
        var result = [(String, [String])]()
        for c in text where !c.isWhitespace && !c.isPunctuation {
            guard c.unicodeScalars.count == 1, let n = c.unicodeScalars.first?.value,
                  (0xAC00...0xD7A3).contains(n) else { throw SentenceIssue.unsupported }
            let x = Int(n - 0xAC00)
            var parts = [String(onset[x / 588]), String(vowel[(x / 28) % 21])]
            if x % 28 != 0 { parts.append(String(final[x % 28])) }
            result.append((String(c), parts))
        }
        guard (1...32).contains(result.count) else { throw SentenceIssue.unsupported }
        return result
    }

    public mutating func receive(_ sample: BandInferenceSample) {
        guard failure == nil, sample.pipeline == 3 else { return }
        guard sample.isTextDistribution else { failure = .invalid; return }
        if let (seq, time) = previous {
            if sample.sequence == seq && sample.timestampUs == time { return }
            guard sample.sequence == ((seq + 1) & UInt64(UInt32.max)), sample.timestampUs > time,
                  sample.timestampUs - time < 400_000 else { failure = .gap; return }
        }
        guard frames.count < 768 else { failure = .tooLong; return }
        previous = (sample.sequence, sample.timestampUs)
        let i = frames.count
        frames.append(sample.values.map { exp($0 / 2) })
        guard active(i) else { return }
        if let last = groups.last, i - last.upperBound < 4 {
            groups[groups.count-1] = last.lowerBound..<(i+1)
        } else { groups.append(i..<(i+1)) }
    }

    private func active(_ index: Int) -> Bool {
        frames[index][ExperimentalHandwritingDecoder.blank] < sqrt(Float(0.98))
    }

    public func finish(_ sentence: String) throws -> [SentenceUnit] {
        if let failure { throw failure }
        let labels = try Self.labels(sentence)
        guard groups.count == labels.count else { throw SentenceIssue.count(groups.count, labels.count) }
        return zip(labels, groups).map { label, range in
            let (letter, symbols) = label
            let indices = range.filter(active)
            let count = symbols.count
            // Prefer a pause near the equal-duration boundary. Keep evidence on
            // both sides, including a slot for each unsupported compound jamo.
            var cuts = [0]
            if indices.count >= count && range.count <= 64 {
                for k in 1..<count {
                    let low = cuts[k-1] + 1
                    let high = indices.count - (count-k)
                    let ideal = Double(indices.count * k) / Double(count)
                    func cost(_ j: Int) -> Double {
                        abs(Double(j) - ideal) - 0.65 * Double(indices[j] - indices[j-1] - 1)
                    }
                    cuts.append((low...high).min { cost($0) < cost($1) } ?? low)
                }
                cuts.append(indices.count)
            }
            let parts = symbols.enumerated().map { k, symbol -> SentencePart in
                guard cuts.count == count+1, JamoTemplates.symbols.contains(symbol) else {
                    return SentencePart(symbol: symbol, trace: nil)
                }
                let span = indices[cuts[k]]...indices[cuts[k+1]-1]
                return SentencePart(symbol: symbol, trace: JamoTrace(frames: Array(frames[span])))
            }
            return SentenceUnit(letter: letter, parts: parts)
        }
    }
}
