import Foundation

/// A manually segmented window of pipeline 3. The 100 dimensions are features,
/// never relabelled as Korean characters. Do not bridge a gap during a trial.
public struct JamoWindow {
    private var frames = [[Float]]()
    private var previous: (sequence: UInt64, time: UInt64)?
    private var failure: JamoError?
    public init() {}

    public mutating func receive(_ sample: BandInferenceSample) {
        guard failure == nil, sample.pipeline == 3 else { return }
        guard sample.isTextDistribution else { failure = .invalid; return }
        if let previous {
            if sample.sequence == previous.sequence && sample.timestampUs == previous.time { return }
            guard sample.sequence == ((previous.sequence + 1) & UInt64(UInt32.max)),
                  sample.timestampUs > previous.time else { failure = .gap; return }
        }
        guard frames.count < 64 else { failure = .tooLong; return }
        previous = (sample.sequence, sample.timestampUs)
        // Square roots of probabilities make squared L2 proportional to Hellinger distance.
        frames.append(sample.values.map { exp($0 / 2) })
    }

    public func finish() throws -> JamoTrace {
        if let failure { throw failure }
        guard frames.count >= 3 else { throw JamoError.tooShort }
        let blank = ExperimentalHandwritingDecoder.blank
        // Experimental noise gate. Preserve internal pauses and weak non-top-1 evidence.
        let active = frames.indices.filter { frames[$0][blank] < sqrt(Float(0.98)) }
        guard let start = active.first, let end = active.last else { throw JamoError.quiet }
        return JamoTrace(frames: Array(frames[start...end]))
    }
}

public enum JamoError: LocalizedError {
    case invalid, gap, tooLong, tooShort, quiet, insufficient, full
    public var errorDescription: String? {
        switch self {
        case .invalid: "오른손 한글 필기 형식과 맞지 않는 데이터입니다."
        case .gap: "신호가 끊겼어요. 다시 써 주세요."
        case .tooLong: "수집 시간이 너무 길어요. 자모 하나만 써 주세요."
        case .tooShort: "필기 신호가 부족해요. 쓴 뒤 잠시 기다려 주세요."
        case .quiet: "뚜렷한 필기 신호가 없어요. 다시 써 주세요."
        case .insufficient: "서로 다른 자모를 두 개 이상 등록해 주세요."
        case .full: "이 자모의 등록 한도는 8회입니다."
        }
    }
}

public struct JamoTrace: Codable, Sendable {
    let frames: [[Float]]

    fileprivate var valid: Bool {
        (1...64).contains(frames.count) && frames.allSatisfy { frame in
            frame.count == 100 && frame.allSatisfy { $0.isFinite && $0 >= 0 } &&
            abs(frame.reduce(Float(0)) { $0 + $1 * $1 } - 1) < 0.001
        }
    }

    // Dynamic time warping tolerates different writing speeds within one jamo.
    fileprivate func distance(to other: Self) -> Float {
        let n = other.frames.count
        var previous = [Float](repeating: .infinity, count: n + 1)
        previous[0] = 0
        for a in frames {
            var row = [Float](repeating: .infinity, count: n + 1)
            for (j, b) in other.frames.enumerated() {
                var cost: Float = 0
                for k in a.indices { let d = a[k] - b[k]; cost += d * d }
                row[j+1] = cost + min(previous[j], previous[j+1], row[j])
            }
            previous = row
        }
        return previous[n] / Float(frames.count + n)
    }
}

public struct JamoTemplates: Sendable {
    public static let symbols = Array("ㄱㄴㄷㄹㅁㅂㅅㅇㅈㅊㅋㅌㅍㅎㅏㅑㅓㅕㅗㅛㅜㅠㅡㅣ").map(String.init)
    private struct Profile: Codable, Sendable {
        var format = "kinesis-ko.right.index.pipeline3.sqrt.v1"
        var traces = [String: [JamoTrace]]()
    }
    private var profile = Profile()
    public var count: Int { profile.traces.count }
    public func count(for jamo: String) -> Int { profile.traces[jamo]?.count ?? 0 }
    public init() {}

    public init(data: Data) throws {
        guard data.count <= 24_000_000 else { throw JamoError.invalid }
        let parsed = try JSONDecoder().decode(Profile.self, from: data)
        // Earlier profiles use the same schema with a different app namespace.
        let schema = parsed.format.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false)
        guard schema.count == 2, !schema[0].isEmpty, schema[1] == "right.index.pipeline3.sqrt.v1",
              parsed.traces.allSatisfy({ key, items in
            Self.symbols.contains(key) && (1...8).contains(items.count) && items.allSatisfy { $0.valid }
        }) else { throw JamoError.invalid }
        profile.traces = parsed.traces
    }
    public func data() throws -> Data { try JSONEncoder().encode(profile) }
    public mutating func add(_ trace: JamoTrace, for jamo: String) throws {
        guard Self.symbols.contains(jamo), trace.valid else { throw JamoError.invalid }
        guard count(for: jamo) < 8 else { throw JamoError.full }
        profile.traces[jamo, default: []].append(trace)
    }
    public mutating func undo(_ jamo: String) {
        profile.traces[jamo]?.removeLast()
        if count(for: jamo) == 0 { profile.traces[jamo] = nil }
    }
    public func candidates(for trace: JamoTrace) throws -> [String] {
        guard trace.valid else { throw JamoError.invalid }
        guard count >= 2 else { throw JamoError.insufficient }
        var scores = [(symbol: String, distance: Float)]()
        for (symbol, samples) in profile.traces {
            if let best = samples.map({ trace.distance(to: $0) }).min() {
                scores.append((symbol, best))
            }
        }
        scores.sort { $0.distance == $1.distance ? $0.symbol < $1.symbol : $0.distance < $1.distance }
        return scores.prefix(3).map { $0.symbol }
    }
}
