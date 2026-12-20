import Foundation
import CreateML
import CoreML

// Trains the bundled "Steve" wake-word sound classifier with hard negatives
// (for example "Hey Steven", "Stephen", "Stefan", "Stevie") and evaluates it on
// voices that are never used for training or threshold selection.
//
// Run through scripts/wake-word/train_wake_word.sh.

let sampleRate = 16_000
let windowSamples = 15_600
let windowSeconds = Double(windowSamples) / Double(sampleRate)
let evaluationTrailingSamples = Int((0.8 * Double(sampleRate)).rounded())
let evaluationHopMilliseconds = 200
let evaluationHopSamples = evaluationHopMilliseconds * sampleRate / 1000
let trainingIterations = 50

struct VoiceSpec: Hashable {
    let name: String
    let language: String
    let gender: String

    var summary: String { "\(name) (\(language), \(gender))" }
}

// The pipeline intentionally keeps one configuration. Experiments with robotic
// Eloquence voices, pitch-shift augmentation, partial-window negatives,
// logistic regression, and VGGish were worse on holdout detection or false
// positives.
//
// Training, threshold calibration, and final holdout use different natural
// macOS voices at two speaking rates. Calibration uses five additional
// multilingual voices so the threshold does not depend on one speaker.
struct TrainingVoice {
    let voice: VoiceSpec
    let rates: [Int]
}

let trainingVoiceEntries: [TrainingVoice] = [
    TrainingVoice(voice: VoiceSpec(name: "Samantha", language: "en-US", gender: "female"), rates: [165, 190]),
    TrainingVoice(voice: VoiceSpec(name: "Daniel (English (UK))", language: "en-GB", gender: "male"), rates: [165, 190]),
    TrainingVoice(voice: VoiceSpec(name: "Karen", language: "en-AU", gender: "female"), rates: [165, 190]),
    TrainingVoice(voice: VoiceSpec(name: "Rishi (English (India))", language: "en-IN", gender: "male"), rates: [165, 190]),
]
let calibrationVoices: [VoiceSpec] = [
    VoiceSpec(name: "Daria", language: "bg-BG", gender: "female"),
    VoiceSpec(name: "Geeta", language: "te-IN", gender: "female"),
    VoiceSpec(name: "Ioana", language: "ro-RO", gender: "female"),
    VoiceSpec(name: "Laura", language: "sk-SK", gender: "female"),
    VoiceSpec(name: "Melina", language: "el-GR", gender: "female"),
]
let holdoutVoices: [VoiceSpec] = [
    VoiceSpec(name: "Moira (English (Ireland))", language: "en-IE", gender: "female"),
    VoiceSpec(name: "Aman (English (India))", language: "en-IN", gender: "male"),
    VoiceSpec(name: "Tessa (English (South Africa))", language: "en-ZA", gender: "female"),
]

let evaluationRates = [175, 200]
let evaluationLeadOffsetsSeconds: [Double] = [0.0, 0.1, 0.2, 0.3, 0.4, 0.5, 0.6]
let thresholdSweep: [Float] = [
    0.50, 0.55, 0.60, 0.62, 0.64, 0.65, 0.66, 0.67, 0.68, 0.69, 0.70,
    0.71, 0.72, 0.73, 0.74, 0.75, 0.76, 0.78, 0.80, 0.82, 0.84, 0.86,
    0.88, 0.90, 0.91, 0.92, 0.93, 0.94, 0.95, 0.96, 0.97, 0.98, 0.985,
    0.99, 0.995,
]

enum Category: String {
    case positive
    case hardNegative
    case generalNegative

    var coreMLLabel: String { self == .positive ? "wake" : "other" }
    var isNegative: Bool { self != .positive }
    var displayName: String {
        switch self {
        case .positive: return "Positive (wake word)"
        case .hardNegative: return "Hard negative (similar names and sounds)"
        case .generalNegative: return "General negative (commands and chatter)"
        }
    }
}

struct Phrase {
    let text: String
    let category: Category
}

let phrases: [Phrase] = [
    // Wake-word phrases.
    Phrase(text: "Steve", category: .positive),
    Phrase(text: "Hey Steve", category: .positive),
    Phrase(text: "Hi Steve", category: .positive),
    Phrase(text: "Okay Steve", category: .positive),
    Phrase(text: "Hey, Steve", category: .positive),
    Phrase(text: "Steve?", category: .positive),

    // Hard negatives: similar names, near-homophones, and "Hey <name>" forms.
    Phrase(text: "Steven", category: .hardNegative),
    Phrase(text: "Hey Steven", category: .hardNegative),
    Phrase(text: "Stephen", category: .hardNegative),
    Phrase(text: "Hey Stephen", category: .hardNegative),
    Phrase(text: "Stefan", category: .hardNegative),
    Phrase(text: "Hey Stefan", category: .hardNegative),
    Phrase(text: "Stevie", category: .hardNegative),
    Phrase(text: "Hey Stevie", category: .hardNegative),
    Phrase(text: "Stephanie", category: .hardNegative),
    Phrase(text: "Stevens", category: .hardNegative),
    Phrase(text: "Stevenson", category: .hardNegative),
    Phrase(text: "Even", category: .hardNegative),
    Phrase(text: "Sleeve", category: .hardNegative),
    Phrase(text: "Leave", category: .hardNegative),
    Phrase(text: "Please", category: .hardNegative),
    Phrase(text: "Believe", category: .hardNegative),
    Phrase(text: "Achieve", category: .hardNegative),
    Phrase(text: "Receive", category: .hardNegative),
    Phrase(text: "Hey Siri", category: .hardNegative),
    Phrase(text: "Siri", category: .hardNegative),
    Phrase(text: "Hey Sam", category: .hardNegative),
    Phrase(text: "Hey Alex", category: .hardNegative),
    Phrase(text: "Hey Stephen, play music", category: .hardNegative),
    Phrase(text: "Steven, set a timer", category: .hardNegative),
    Phrase(text: "Even the weather is nice", category: .hardNegative),
    Phrase(text: "Please play music", category: .hardNegative),
    Phrase(text: "Leave a message", category: .hardNegative),

    // General negatives: common assistant commands and everyday chatter.
    Phrase(text: "What's the weather", category: .generalNegative),
    Phrase(text: "Set a timer", category: .generalNegative),
    Phrase(text: "Play music", category: .generalNegative),
    Phrase(text: "Remind me tomorrow", category: .generalNegative),
    Phrase(text: "Send a message", category: .generalNegative),
    Phrase(text: "Call mom", category: .generalNegative),
    Phrase(text: "Stop", category: .generalNegative),
    Phrase(text: "Hello", category: .generalNegative),
    Phrase(text: "Thank you", category: .generalNegative),
    Phrase(text: "How are you", category: .generalNegative),
    Phrase(text: "Open the app", category: .generalNegative),
    Phrase(text: "Good morning", category: .generalNegative),
]

let highlightHardNegative = "Hey Steven"

enum ToolError: Error, LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text): return text
        }
    }
}

// MARK: - WAV helpers

extension Data {
    func readUInt16LE(at offset: Int) -> UInt16 {
        let base = startIndex + offset
        return UInt16(self[base]) | (UInt16(self[base + 1]) << 8)
    }

    func readUInt32LE(at offset: Int) -> UInt32 {
        let base = startIndex + offset
        return UInt32(self[base])
            | (UInt32(self[base + 1]) << 8)
            | (UInt32(self[base + 2]) << 16)
            | (UInt32(self[base + 3]) << 24)
    }

    func readFloatLE(at offset: Int) -> Float {
        Float(bitPattern: readUInt32LE(at: offset))
    }
}

func readWAV(_ url: URL) throws -> [Float] {
    let data = try Data(contentsOf: url)
    guard data.count >= 12,
          String(data: data[0..<4], encoding: .ascii) == "RIFF",
          String(data: data[8..<12], encoding: .ascii) == "WAVE" else {
        throw ToolError.message("Not a RIFF/WAVE file: \(url.lastPathComponent)")
    }
    var offset = 12
    var formatCode: UInt16 = 0
    var channels: UInt16 = 0
    var bitsPerSample: UInt16 = 0
    var dataRange: Range<Int>?
    while offset + 8 <= data.count {
        let chunkID = String(data: data[offset..<(offset + 4)], encoding: .ascii) ?? ""
        let size = Int(data.readUInt32LE(at: offset + 4))
        let bodyStart = offset + 8
        let bodyEnd = min(data.count, bodyStart + size)
        if chunkID == "fmt ", bodyEnd - bodyStart >= 16 {
            formatCode = data.readUInt16LE(at: bodyStart)
            channels = data.readUInt16LE(at: bodyStart + 2)
            bitsPerSample = data.readUInt16LE(at: bodyStart + 14)
        } else if chunkID == "data" {
            dataRange = bodyStart..<bodyEnd
        }
        offset = bodyStart + size + (size % 2)
    }
    guard let range = dataRange else {
        throw ToolError.message("WAV has no data chunk: \(url.lastPathComponent)")
    }
    guard channels == 1 else {
        throw ToolError.message("Expected mono WAV, found \(channels) channels: \(url.lastPathComponent)")
    }
    // `say` is called with `--data-format=LEF32@16000`, so only mono 32-bit
    // float WAV files are accepted.
    guard formatCode == 3 && bitsPerSample == 32 else {
        throw ToolError.message("Unsupported WAV format (\(formatCode), \(bitsPerSample) bit): \(url.lastPathComponent)")
    }
    let count = (range.upperBound - range.lowerBound) / 4
    var samples = [Float](repeating: 0, count: count)
    for index in 0..<count {
        samples[index] = data.readFloatLE(at: range.lowerBound + index * 4)
    }
    return samples
}

func writeWAV(samples: [Float], to url: URL) throws {
    var data = Data(capacity: 44 + samples.count * 4)
    func appendASCII(_ text: String) { data.append(contentsOf: Array(text.utf8)) }
    func appendUInt16(_ value: UInt16) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
    func appendUInt32(_ value: UInt32) {
        var little = value.littleEndian
        withUnsafeBytes(of: &little) { data.append(contentsOf: $0) }
    }
    appendASCII("RIFF")
    appendUInt32(UInt32(36 + samples.count * 4))
    appendASCII("WAVE")
    appendASCII("fmt ")
    appendUInt32(16)
    appendUInt16(3)
    appendUInt16(1)
    appendUInt32(UInt32(sampleRate))
    appendUInt32(UInt32(sampleRate * 4))
    appendUInt16(4)
    appendUInt16(32)
    appendASCII("data")
    appendUInt32(UInt32(samples.count * 4))
    for sample in samples {
        appendUInt32(sample.bitPattern)
    }
    try data.write(to: url, options: .atomic)
}

func trimSilence(_ samples: [Float], threshold: Float = 0.003, margin: Int = 240) -> [Float] {
    guard let first = samples.firstIndex(where: { abs($0) > threshold }),
          let last = samples.lastIndex(where: { abs($0) > threshold }) else {
        return []
    }
    let start = max(0, first - margin)
    let end = min(samples.count, last + 1 + margin)
    return Array(samples[start..<end])
}

// MARK: - Synthesis and windows

final class ClipRenderer {
    let rawDirectory: URL

    init(rawDirectory: URL) throws {
        self.rawDirectory = rawDirectory
        try FileManager.default.createDirectory(at: rawDirectory, withIntermediateDirectories: true)
    }

    private func synthesize(text: String, voice: VoiceSpec, rate: Int, key: String) throws -> [Float] {
        let url = rawDirectory.appendingPathComponent("\(key)_r\(rate).wav")
        if !FileManager.default.fileExists(atPath: url.path) {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            process.arguments = [
                "-v", voice.name,
                "-r", String(rate),
                "--file-format=WAVE",
                "--data-format=LEF32@16000",
                "-o", url.path,
                text,
            ]
            let errorPipe = Pipe()
            process.standardError = errorPipe
            process.standardOutput = Pipe()
            try process.run()
            process.waitUntilExit()
            guard process.terminationStatus == 0 else {
                let stderr = String(data: errorPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
                throw ToolError.message("say failed for \"\(text)\" (\(voice.name)): \(stderr)")
            }
        }
        let samples = try readWAV(url)
        let trimmed = trimSilence(samples)
        guard !trimmed.isEmpty else {
            throw ToolError.message("Silent clip for \"\(text)\" (\(voice.name))")
        }
        return trimmed
    }

    /// Training positives may speak faster so the whole phrase fits one model
    /// window. Evaluation keeps the original rate so rates match the report.
    func trainingClip(phrase: Phrase, voice: VoiceSpec, rate: Int, cacheKey: String) throws -> [Float] {
        guard phrase.category == .positive else {
            return try synthesize(text: phrase.text, voice: voice, rate: rate, key: cacheKey)
        }
        var lastClip: [Float] = []
        for bump in [0, 20, 40] {
            let clip = try synthesize(text: phrase.text, voice: voice, rate: rate + bump, key: cacheKey)
            lastClip = clip
            if clip.count <= windowSamples {
                return clip
            }
        }
        // Still longer than one model window: keep the center window so
        // training can continue; the log flags the crop.
        let start = max(0, (lastClip.count - windowSamples) / 2)
        print("WARNING: cropping long positive \"\(phrase.text)\" (\(voice.name), \(rate) wpm)")
        return Array(lastClip[start..<(start + windowSamples)])
    }

    func evaluationClip(phrase: Phrase, voice: VoiceSpec, rate: Int, cacheKey: String) throws -> [Float] {
        try synthesize(text: phrase.text, voice: voice, rate: rate, key: cacheKey)
    }
}

func trainingWindows(clip: [Float], positive: Bool) -> [[Float]] {
    // Place whole phrases at several offsets so the classifier learns the words
    // regardless of where they fall inside the rolling 0.975 s window.
    if clip.count >= windowSamples {
        let lastStart = clip.count - windowSamples
        if lastStart == 0 { return [Array(clip.prefix(windowSamples))] }
        var starts = Array(stride(from: 0, through: lastStart, by: 1_600))
        if starts.last != lastStart { starts.append(lastStart) }
        return starts.map { Array(clip[$0..<($0 + windowSamples)]) }
    }
    let room = windowSamples - clip.count
    let step = positive ? 1_600 : 2_400
    var offsets = Array(stride(from: 0, through: room, by: step))
    if offsets.last != room { offsets.append(room) }
    return offsets.map { offset in
        [Float](repeating: 0, count: offset)
            + clip
            + [Float](repeating: 0, count: room - offset)
    }
}

// MARK: - Model inference

final class ModelRunner {
    private let model: MLModel
    private let inputName: String
    private let inputShape: [NSNumber]
    private let inputCount: Int
    private let probabilityOutputName: String?
    private let positiveLabel = "wake"

    init(url: URL) throws {
        let compiledURL: URL
        if url.pathExtension == "mlmodelc" {
            compiledURL = url
        } else {
            compiledURL = try MLModel.compileModel(at: url)
        }
        let loaded = try MLModel(contentsOf: compiledURL)
        let description = loaded.modelDescription
        guard let input = description.inputDescriptionsByName.first(where: { $0.value.type == .multiArray }),
              let constraint = input.value.multiArrayConstraint else {
            throw ToolError.message("Model has no multi-array audio input")
        }
        self.model = loaded
        self.inputName = input.key
        let shape = constraint.shape.isEmpty ? [NSNumber(value: windowSamples)] : constraint.shape
        self.inputShape = shape
        var total = 1
        for dimension in shape { total *= max(1, dimension.intValue) }
        self.inputCount = max(1, total)
        self.probabilityOutputName = description.outputDescriptionsByName
            .first(where: { $0.value.type == .dictionary })?.key
        guard !description.outputDescriptionsByName.isEmpty else {
            throw ToolError.message("Model has no output descriptions")
        }
    }

    func confidence(in window: [Float]) -> Float {
        guard let multiArray = try? MLMultiArray(shape: inputShape, dataType: .float32) else {
            return 0
        }
        for index in 0..<inputCount {
            let value: Float = index < window.count ? window[index] : 0
            multiArray[index] = NSNumber(value: value)
        }
        guard let provider = try? MLDictionaryFeatureProvider(dictionary: [
            inputName: MLFeatureValue(multiArray: multiArray),
        ]),
            let prediction = try? model.prediction(from: provider) else {
            return 0
        }
        if let probabilityOutputName,
           let dictionary = prediction.featureValue(for: probabilityOutputName)?.dictionaryValue {
            var wake: Float?
            for (key, value) in dictionary {
                if String(describing: key).caseInsensitiveCompare(positiveLabel) == .orderedSame {
                    wake = value.floatValue
                }
            }
            if let wake {
                return min(max(wake, 0), 1)
            }
        }
        return 0
    }
}

// MARK: - Evaluation

struct Trial {
    let category: Category
    let phrase: String
    let voice: VoiceSpec
    let rate: Int
    let maxPairScore: Float
    let windowConfidences: [Float]

    func triggered(at threshold: Float) -> Bool {
        maxPairScore >= threshold
    }
}

struct Metrics {
    let positiveTrials: Int
    let positiveTriggered: Int
    let hardNegativeTrials: Int
    let hardNegativeTriggered: Int
    let generalNegativeTrials: Int
    let generalNegativeTriggered: Int
    let highlightTrials: Int
    let highlightTriggered: Int
    let negativeWindows: Int
    let negativeWindowsTriggered: Int
    let positiveClips: Int
    let positiveClipsTriggered: Int
    let negativeClips: Int
    let negativeClipsTriggered: Int

    var detectionRate: Double {
        positiveTrials == 0 ? 0 : Double(positiveTriggered) / Double(positiveTrials)
    }

    var hardNegativeFPRate: Double {
        hardNegativeTrials == 0 ? 0 : Double(hardNegativeTriggered) / Double(hardNegativeTrials)
    }

    var generalNegativeFPRate: Double {
        generalNegativeTrials == 0 ? 0 : Double(generalNegativeTriggered) / Double(generalNegativeTrials)
    }

    var overallNegativeFPRate: Double {
        let total = hardNegativeTrials + generalNegativeTrials
        return total == 0 ? 0 : Double(hardNegativeTriggered + generalNegativeTriggered) / Double(total)
    }

    var highlightFPRate: Double {
        highlightTrials == 0 ? 0 : Double(highlightTriggered) / Double(highlightTrials)
    }

    var negativeWindowFPRate: Double {
        negativeWindows == 0 ? 0 : Double(negativeWindowsTriggered) / Double(negativeWindows)
    }

    var positiveClipRate: Double {
        positiveClips == 0 ? 0 : Double(positiveClipsTriggered) / Double(positiveClips)
    }

    var negativeClipRate: Double {
        negativeClips == 0 ? 0 : Double(negativeClipsTriggered) / Double(negativeClips)
    }
}

func clipTriggerRates(trials: [Trial], threshold: Float, negative: Bool) -> (total: Int, triggered: Int) {
    var grouped: [String: Bool] = [:]
    for trial in trials where trial.category.isNegative == negative {
        let key = "\(trial.voice.name)|\(trial.rate)|\(trial.phrase)"
        grouped[key] = (grouped[key] ?? false) || trial.triggered(at: threshold)
    }
    return (grouped.count, grouped.values.filter { $0 }.count)
}

func metrics(for trials: [Trial], threshold: Float) -> Metrics {
    var positiveTrials = 0
    var positiveTriggered = 0
    var hardNegativeTrials = 0
    var hardNegativeTriggered = 0
    var generalNegativeTrials = 0
    var generalNegativeTriggered = 0
    var highlightTrials = 0
    var highlightTriggered = 0
    var negativeWindows = 0
    var negativeWindowsTriggered = 0
    for trial in trials {
        let triggered = trial.triggered(at: threshold)
        if trial.category == .positive {
            positiveTrials += 1
            if triggered { positiveTriggered += 1 }
        } else {
            negativeWindows += trial.windowConfidences.count
            negativeWindowsTriggered += trial.windowConfidences.filter { $0 >= threshold }.count
            if trial.category == .hardNegative {
                hardNegativeTrials += 1
                if triggered { hardNegativeTriggered += 1 }
            } else {
                generalNegativeTrials += 1
                if triggered { generalNegativeTriggered += 1 }
            }
            if trial.phrase == highlightHardNegative {
                highlightTrials += 1
                if triggered { highlightTriggered += 1 }
            }
        }
    }
    let positiveClips = clipTriggerRates(trials: trials, threshold: threshold, negative: false)
    let negativeClips = clipTriggerRates(trials: trials, threshold: threshold, negative: true)
    return Metrics(
        positiveTrials: positiveTrials,
        positiveTriggered: positiveTriggered,
        hardNegativeTrials: hardNegativeTrials,
        hardNegativeTriggered: hardNegativeTriggered,
        generalNegativeTrials: generalNegativeTrials,
        generalNegativeTriggered: generalNegativeTriggered,
        highlightTrials: highlightTrials,
        highlightTriggered: highlightTriggered,
        negativeWindows: negativeWindows,
        negativeWindowsTriggered: negativeWindowsTriggered,
        positiveClips: positiveClips.total,
        positiveClipsTriggered: positiveClips.triggered,
        negativeClips: negativeClips.total,
        negativeClipsTriggered: negativeClips.triggered
    )
}

func fileStem(_ text: String) -> String {
    text.map { character in
        character.isLetter || character.isNumber ? String(character) : "_"
    }.joined()
}

func evaluateTrials(
    voices: [VoiceSpec],
    setKey: String,
    renderer: ClipRenderer,
    runner: ModelRunner
) throws -> [Trial] {
    var trials: [Trial] = []
    let leadSamples = evaluationLeadOffsetsSeconds.map { Int(($0 * Double(sampleRate)).rounded()) }
    let trailing = [Float](repeating: 0, count: evaluationTrailingSamples)
    for voice in voices {
        for rate in evaluationRates {
            for (phraseIndex, phrase) in phrases.enumerated() {
                let clip = try renderer.evaluationClip(
                    phrase: phrase,
                    voice: voice,
                    rate: rate,
                    cacheKey: "\(setKey)_\(fileStem(voice.name))_p\(phraseIndex)"
                )
                for leadIndex in evaluationLeadOffsetsSeconds.indices {
                    let leadCount = leadSamples[leadIndex]
                    var timeline = [Float](repeating: 0, count: leadCount)
                    timeline.append(contentsOf: clip)
                    timeline.append(contentsOf: trailing)
                    if timeline.count < windowSamples {
                        timeline.append(contentsOf: [Float](repeating: 0, count: windowSamples - timeline.count))
                    }
                    var confidences: [Float] = []
                    var previous: Float?
                    var maxPair: Float = 0
                    var start = 0
                    while start + windowSamples <= timeline.count {
                        let window = Array(timeline[start..<(start + windowSamples)])
                        let confidence = runner.confidence(in: window)
                        confidences.append(confidence)
                        if let previous {
                            maxPair = max(maxPair, min(previous, confidence))
                        }
                        previous = confidence
                        start += evaluationHopSamples
                    }
                    trials.append(Trial(
                        category: phrase.category,
                        phrase: phrase.text,
                        voice: voice,
                        rate: rate,
                        maxPairScore: maxPair,
                        windowConfidences: confidences
                    ))
                }
            }
        }
        print("Evaluated \(setKey) voice: \(voice.name)")
    }
    return trials
}

func chooseThreshold(calibration: [Trial]) -> (threshold: Float, reason: String) {
    let candidates = thresholdSweep.map { threshold in
        (threshold, metrics(for: calibration, threshold: threshold))
    }
    func pick(_ allowed: [(Float, Metrics)]) -> (Float, Metrics)? {
        guard !allowed.isEmpty else { return nil }
        return allowed.max { lhs, rhs in
            if lhs.1.detectionRate != rhs.1.detectionRate {
                return lhs.1.detectionRate < rhs.1.detectionRate
            }
            if lhs.1.overallNegativeFPRate != rhs.1.overallNegativeFPRate {
                return lhs.1.overallNegativeFPRate > rhs.1.overallNegativeFPRate
            }
            return lhs.0 < rhs.0
        }
    }
    if let best = pick(candidates.filter {
        $0.1.hardNegativeFPRate <= 0.01 && $0.1.overallNegativeFPRate <= 0.01
    }) {
        return (best.0, "threshold with at most 1% hard-negative and 1% overall negative false positives on the calibration voices; full ties keep the higher threshold")
    }
    if let best = pick(candidates.filter {
        $0.1.hardNegativeFPRate <= 0.02 && $0.1.overallNegativeFPRate <= 0.02
    }) {
        return (best.0, "relaxed threshold with at most 2% hard-negative and 2% overall negative false positives on the calibration voices; full ties keep the higher threshold")
    }
    if let best = pick(candidates) {
        return (best.0, "fallback: threshold with the highest calibration detection rate")
    }
    return (0.9, "fallback default")
}

// MARK: - Report

func percent(_ value: Double) -> String {
    String(format: "%.1f%%", value * 100)
}

func markdownReport(
    modelURL: URL,
    trainingWindowCounts: (wake: Int, other: Int)?,
    calibration: [Trial],
    selectedThreshold: Float,
    selectionReason: String,
    holdout: [Trial]
) -> String {
    let chosen = metrics(for: holdout, threshold: selectedThreshold)
    let calibrationChosen = metrics(for: calibration, threshold: selectedThreshold)
    let dateText: String = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: Date())
    }()
    var lines: [String] = []
    lines.append("# Steve wake-word evaluation")
    lines.append("")
    lines.append("Generated by `scripts/wake-word/train_wake_word.sh` on \(dateText).")
    lines.append("")
    lines.append("## Model and training data")
    lines.append("")
    lines.append("- Model file: `\(modelURL.lastPathComponent)` (CreateML `MLSoundClassifier`, .audioFeaturePrint + .multilayerPerceptron).")
    lines.append("- Input: 16 kHz mono, `[\(windowSamples)]` samples (\(String(format: "%.3f", windowSeconds)) s). Labels: `wake` / `other`.")
    lines.append("- Training voices (\(trainingVoiceEntries.count)): \(trainingVoiceEntries.map { "\($0.voice.summary) at \($0.rates.map(String.init).joined(separator: "/")) wpm" }.joined(separator: "; ")).")
    if let trainingWindowCounts {
        lines.append("- Training windows: \(trainingWindowCounts.wake) positive and \(trainingWindowCounts.other) negative `.wav` windows.")
    } else {
        lines.append("- Training windows: not recorded (evaluate-only run).")
    }
    lines.append("- Positive phrases (\(phrases.filter { $0.category == .positive }.count)): \(phrases.filter { $0.category == .positive }.map { "\"\($0.text)\"" }.joined(separator: ", ")).")
    lines.append("- Hard-negative phrases (\(phrases.filter { $0.category == .hardNegative }.count)): \(phrases.filter { $0.category == .hardNegative }.map { "\"\($0.text)\"" }.joined(separator: ", ")).")
    lines.append("- General-negative phrases (\(phrases.filter { $0.category == .generalNegative }.count)): \(phrases.filter { $0.category == .generalNegative }.map { "\"\($0.text)\"" }.joined(separator: ", ")).")
    lines.append("")
    lines.append("## Threshold selection")
    lines.append("")
    lines.append("- Calibration voices (not used in training or holdout): \(calibrationVoices.map(\.summary).joined(separator: "; ")).")
    lines.append("- Calibration speaking rates: \(evaluationRates.map(String.init).joined(separator: ", ")) wpm.")
    lines.append("- Rule: \(selectionReason).")
    lines.append("- Selected confidence threshold: **\(String(format: "%.3f", selectedThreshold))**; the detector still requires two consecutive windows at or above it.")
    lines.append("- Calibration at selected threshold: detection \(calibrationChosen.positiveTriggered)/\(calibrationChosen.positiveTrials) (\(percent(calibrationChosen.detectionRate))), hard-negative false positives \(calibrationChosen.hardNegativeTriggered)/\(calibrationChosen.hardNegativeTrials) (\(percent(calibrationChosen.hardNegativeFPRate))), general-negative false positives \(calibrationChosen.generalNegativeTriggered)/\(calibrationChosen.generalNegativeTrials) (\(percent(calibrationChosen.generalNegativeFPRate))).")
    lines.append("")
    lines.append("### Calibration by voice at threshold \(String(format: "%.3f", selectedThreshold))")
    lines.append("")
    lines.append("| Voice | Detection | Hard-neg FP | General-neg FP | All-neg FP |")
    lines.append("| :--- | :--- | :--- | :--- | :--- |")
    for voice in calibrationVoices {
        let voiceTrials = calibration.filter { $0.voice == voice }
        let voiceMetrics = metrics(for: voiceTrials, threshold: selectedThreshold)
        lines.append("| \(voice.name) (\(voice.language), \(voice.gender)) | \(percent(voiceMetrics.detectionRate)) (\(voiceMetrics.positiveTriggered)/\(voiceMetrics.positiveTrials)) | \(percent(voiceMetrics.hardNegativeFPRate)) | \(percent(voiceMetrics.generalNegativeFPRate)) | \(percent(voiceMetrics.overallNegativeFPRate)) |")
    }
    lines.append("")
    lines.append("## Holdout evaluation (unseen voices)")
    lines.append("")
    lines.append("- Holdout voices (\(holdoutVoices.count), never used in training or calibration): \(holdoutVoices.map(\.summary).joined(separator: "; ")).")
    lines.append("- Holdout speaking rates: \(evaluationRates.map(String.init).joined(separator: ", ")) wpm.")
    lines.append("- Method: each clip is placed at \(evaluationLeadOffsetsSeconds.count) lead offsets (\(evaluationLeadOffsetsSeconds.map { String(format: "%.1f", $0) }.joined(separator: ", ")) s). Windows advance by \(String(format: "%.1f", Double(evaluationHopMilliseconds) / 1000)) s. A trial triggers when two consecutive windows meet or exceed the threshold, as in `WakeWordDetector`.")
    lines.append("- Trial = one clip at one lead offset. Clip rate = triggered at any of the \(evaluationLeadOffsetsSeconds.count) offsets.")
    lines.append("")
    lines.append("### Results at threshold \(String(format: "%.3f", selectedThreshold))")
    lines.append("")
    lines.append("| Metric | Result |")
    lines.append("| :--- | :--- |")
    lines.append("| Detection rate (positive trials) | \(percent(chosen.detectionRate)) (\(chosen.positiveTriggered)/\(chosen.positiveTrials)) |")
    lines.append("| Detection rate (positive clips, any offset) | \(percent(chosen.positiveClipRate)) (\(chosen.positiveClipsTriggered)/\(chosen.positiveClips)) |")
    lines.append("| False positive rate (all negative trials) | \(percent(chosen.overallNegativeFPRate)) (\(chosen.hardNegativeTriggered + chosen.generalNegativeTriggered)/\(chosen.hardNegativeTrials + chosen.generalNegativeTrials)) |")
    lines.append("| False positive rate (hard negatives) | \(percent(chosen.hardNegativeFPRate)) (\(chosen.hardNegativeTriggered)/\(chosen.hardNegativeTrials)) |")
    lines.append("| False positive rate (general negatives) | \(percent(chosen.generalNegativeFPRate)) (\(chosen.generalNegativeTriggered)/\(chosen.generalNegativeTrials)) |")
    lines.append("| \"\(highlightHardNegative)\" false positive rate | \(percent(chosen.highlightFPRate)) (\(chosen.highlightTriggered)/\(chosen.highlightTrials)) |")
    lines.append("| Negative clips triggered (any offset) | \(percent(chosen.negativeClipRate)) (\(chosen.negativeClipsTriggered)/\(chosen.negativeClips)) |")
    lines.append("| False positive windows (all negative audio) | \(percent(chosen.negativeWindowFPRate)) (\(chosen.negativeWindowsTriggered)/\(chosen.negativeWindows)) |")
    lines.append("")
    lines.append("### Holdout by voice at threshold \(String(format: "%.3f", selectedThreshold))")
    lines.append("")
    lines.append("| Voice | Detection | Hard-neg FP | General-neg FP | All-neg FP |")
    lines.append("| :--- | :--- | :--- | :--- | :--- |")
    for voice in holdoutVoices {
        let voiceTrials = holdout.filter { $0.voice == voice }
        let voiceMetrics = metrics(for: voiceTrials, threshold: selectedThreshold)
        lines.append("| \(voice.name) (\(voice.language), \(voice.gender)) | \(percent(voiceMetrics.detectionRate)) (\(voiceMetrics.positiveTriggered)/\(voiceMetrics.positiveTrials)) | \(percent(voiceMetrics.hardNegativeFPRate)) | \(percent(voiceMetrics.generalNegativeFPRate)) | \(percent(voiceMetrics.overallNegativeFPRate)) |")
    }
    lines.append("")
    lines.append("### Positive phrases at threshold \(String(format: "%.3f", selectedThreshold))")
    lines.append("")
    lines.append("| Phrase | Triggered trials | Detection |")
    lines.append("| :--- | :--- | :--- |")
    let positives = phrases.filter { $0.category == .positive }
    for phrase in positives {
        let total = holdout.filter { $0.category == .positive && $0.phrase == phrase.text }.count
        let hit = holdout.filter { $0.category == .positive && $0.phrase == phrase.text && $0.triggered(at: selectedThreshold) }.count
        let rate = total == 0 ? 0 : Double(hit) / Double(total)
        lines.append("| \(phrase.text) | \(hit)/\(total) | \(percent(rate)) |")
    }
    lines.append("")
    lines.append("### Hard-negative phrases closest to the threshold")
    lines.append("")
    lines.append("| Phrase | Triggered trials | Max two-window score |")
    lines.append("| :--- | :--- | :--- |")
    let hardPhrases = phrases.filter { $0.category == .hardNegative }
    let ranked = hardPhrases.map { phrase -> (String, Int, Int, Float) in
        let matching = holdout.filter { $0.phrase == phrase.text }
        let hit = matching.filter { $0.triggered(at: selectedThreshold) }.count
        let maxScore = matching.map(\.maxPairScore).max() ?? 0
        return (phrase.text, hit, matching.count, maxScore)
    }.sorted { lhs, rhs in
        if lhs.3 != rhs.3 { return lhs.3 > rhs.3 }
        return lhs.0 < rhs.0
    }
    for item in ranked {
        lines.append("| \(item.0) | \(item.1)/\(item.2) | \(String(format: "%.3f", item.3)) |")
    }
    lines.append("")
    lines.append("### Holdout threshold sweep")
    lines.append("")
    lines.append("| Threshold | Detection | Hard-neg FP | General-neg FP | All-neg FP | Neg. windows FP |")
    lines.append("| :--- | :--- | :--- | :--- | :--- | :--- |")
    for threshold in thresholdSweep {
        let sweep = metrics(for: holdout, threshold: threshold)
        lines.append("| \(String(format: "%.3f", threshold)) | \(percent(sweep.detectionRate)) | \(percent(sweep.hardNegativeFPRate)) | \(percent(sweep.generalNegativeFPRate)) | \(percent(sweep.overallNegativeFPRate)) | \(percent(sweep.negativeWindowFPRate)) |")
    }
    lines.append("")
    lines.append("## Limits")
    lines.append("")
    lines.append("- All audio is synthetic macOS TTS. Real human voices, accents, microphone frequency response, distance, and noisy rooms are not covered by these numbers.")
    lines.append("- Holdout voices are different voices, but they use the same TTS engine and the same phrase list as training.")
    lines.append("- The calibration voices set the threshold only; they are not part of the holdout set. They are multilingual system voices with accents that differ from the holdout voices, so their scores can differ from holdout scores.")
    lines.append("- CreateML training is stochastic, so rerunning the script can change the exact rates slightly.")
    lines.append("- A live device test with real people and background noise is still required before release.")
    lines.append("")
    return lines.joined(separator: "\n")
}

// MARK: - Main

@main
struct WakeWordTrainer {
    struct Options {
        var modelPath = "Packages/SteveVoice/Sources/SteveVoice/Resources/SteveWakeWord.mlmodel"
        var reportPath = "App/Resources/MLModels/WAKE_WORD_EVALUATION.md"
        var workDirectory: String?
        var keepWorkDirectory = false
        var evaluateOnlyPath: String?
    }

    static func parseOptions() throws -> Options {
        var options = Options()
        var arguments = Array(CommandLine.arguments.dropFirst())
        while !arguments.isEmpty {
            let argument = arguments.removeFirst()
            func nextValue() throws -> String {
                guard !arguments.isEmpty else {
                    throw ToolError.message("Missing value for \(argument)")
                }
                return arguments.removeFirst()
            }
            switch argument {
            case "--model":
                options.modelPath = try nextValue()
            case "--report":
                options.reportPath = try nextValue()
            case "--workdir":
                options.workDirectory = try nextValue()
            case "--keep-workdir":
                options.keepWorkDirectory = true
            case "--evaluate-only":
                options.evaluateOnlyPath = try nextValue()
            case "--help", "-h":
                print("""
                Usage: train_wake_word.sh [options]

                  --model PATH          Output .mlmodel path (default: bundled SteveWakeWord.mlmodel)
                  --report PATH         Output Markdown evaluation report path
                  --workdir PATH        Work directory for synthesized audio (default: temp directory)
                  --keep-workdir        Keep the synthesized audio and training windows
                  --evaluate-only PATH  Evaluate an existing .mlmodel/.mlmodelc and write the report

                The classifier configuration is fixed: audioFeaturePrint + MLP
                (50 iterations), 200 ms evaluation hop, and two consecutive windows.
                """)
                exit(0)
            default:
                throw ToolError.message("Unknown argument: \(argument)")
            }
        }
        return options
    }

    static func main() throws {
        let options = try parseOptions()
        let fileManager = FileManager.default
        let workingURL: URL
        if let workDirectory = options.workDirectory {
            workingURL = URL(fileURLWithPath: workDirectory)
            try fileManager.createDirectory(at: workingURL, withIntermediateDirectories: true)
        } else {
            workingURL = fileManager.temporaryDirectory
                .appendingPathComponent("steve-wake-word-\(UUID().uuidString)", isDirectory: true)
            try fileManager.createDirectory(at: workingURL, withIntermediateDirectories: true)
        }
        defer {
            if !options.keepWorkDirectory {
                try? fileManager.removeItem(at: workingURL)
            } else {
                print("Kept work directory: \(workingURL.path)")
            }
        }

        let rawDirectory = workingURL.appendingPathComponent("raw", isDirectory: true)
        let renderer = try ClipRenderer(rawDirectory: rawDirectory)

        let modelURL: URL
        var wakeWindowCount = 0
        var otherWindowCount = 0
        if let evaluateOnlyPath = options.evaluateOnlyPath {
            modelURL = URL(fileURLWithPath: evaluateOnlyPath)
            print("Evaluating existing model: \(modelURL.path)")
        } else {
            modelURL = URL(fileURLWithPath: options.modelPath)
            let trainingDirectory = workingURL.appendingPathComponent("train", isDirectory: true)
            let wakeDirectory = trainingDirectory.appendingPathComponent("wake", isDirectory: true)
            let otherDirectory = trainingDirectory.appendingPathComponent("other", isDirectory: true)
            try? fileManager.removeItem(at: trainingDirectory)
            try fileManager.createDirectory(at: wakeDirectory, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: otherDirectory, withIntermediateDirectories: true)

            var filesByLabel: [String: [URL]] = ["wake": [], "other": []]
            var voiceRateCombos: [(voice: VoiceSpec, rate: Int)] = []
            for entry in trainingVoiceEntries {
                for rate in entry.rates {
                    voiceRateCombos.append((entry.voice, rate))
                }
            }
            print("Synthesizing \(trainingVoiceEntries.count) training voices (\(voiceRateCombos.count) voice-rate combos)...")
            for (comboIndex, combo) in voiceRateCombos.enumerated() {
                for (phraseIndex, phrase) in phrases.enumerated() {
                    let clip = try renderer.trainingClip(
                        phrase: phrase,
                        voice: combo.voice,
                        rate: combo.rate,
                        cacheKey: "train_\(fileStem(combo.voice.name))_p\(phraseIndex)"
                    )
                    let windows = trainingWindows(clip: clip, positive: phrase.category == .positive)
                    let label = phrase.category.coreMLLabel
                    let directory = label == "wake" ? wakeDirectory : otherDirectory
                    for (windowIndex, window) in windows.enumerated() {
                        let fileURL = directory.appendingPathComponent(
                            "v\(comboIndex)_r\(combo.rate)_p\(phraseIndex)_w\(windowIndex).wav"
                        )
                        try writeWAV(samples: window, to: fileURL)
                        filesByLabel[label, default: []].append(fileURL)
                    }
                }
                print("Prepared training voice: \(combo.voice.name) @ \(combo.rate) wpm")
            }
            let wakeCount = filesByLabel["wake"]?.count ?? 0
            let otherCount = filesByLabel["other"]?.count ?? 0
            guard wakeCount > 0, otherCount > 0 else {
                throw ToolError.message("Training set is empty")
            }
            wakeWindowCount = wakeCount
            otherWindowCount = otherCount
            print("Training data: \(wakeCount) wake windows, \(otherCount) other windows")
            print("Training CreateML sound classifier (.audioFeaturePrint + .multilayerPerceptron)...")
            let parameters = MLSoundClassifier.ModelParameters(
                validation: .split(strategy: .automatic),
                maxIterations: trainingIterations,
                overlapFactor: 0.5,
                algorithm: .transferLearning(
                    featureExtractor: .audioFeaturePrint(type: .sound, revision: 1),
                    classifier: .multilayerPerceptron(layerSizes: [64])
                ),
                featureExtractionTimeWindowSize: windowSeconds
            )
            let classifier = try MLSoundClassifier(
                trainingData: .filesByLabel(filesByLabel),
                parameters: parameters
            )
            if let error = classifier.trainingMetrics.error {
                print("Training metrics error: \(error)")
            }
            if let error = classifier.validationMetrics.error {
                print("Validation metrics error: \(error)")
            }
            print(String(
                format: "Training classification error: %.4f | validation classification error: %.4f",
                classifier.trainingMetrics.classificationError,
                classifier.validationMetrics.classificationError
            ))
            try fileManager.createDirectory(
                at: modelURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let metadata = MLModelMetadata(
                author: "Morteza Rasti",
                shortDescription: "Steve wake-word sound classifier trained with hard negatives and holdout-voice evaluation.",
                license: nil,
                version: "1.1",
                additional: [
                    "sampleRate": "16000",
                    "trainedBy": "scripts/wake-word/train_wake_word.swift",
                ]
            )
            try classifier.write(to: modelURL, metadata: metadata)
            print("Wrote model: \(modelURL.path)")
        }

        let runner = try ModelRunner(url: modelURL)

        print("Evaluating calibration voice(s): \(calibrationVoices.map(\.name).joined(separator: ", "))")
        let calibrationTrials = try evaluateTrials(
            voices: calibrationVoices,
            setKey: "cal",
            renderer: renderer,
            runner: runner
        )
        let (selectedThreshold, selectionReason) = chooseThreshold(calibration: calibrationTrials)
        print(String(format: "Selected threshold: %.3f (%@)", selectedThreshold, selectionReason))
        print("Calibration sweep:")
        for threshold in thresholdSweep {
            let sweep = metrics(for: calibrationTrials, threshold: threshold)
            print(String(
                format: "  %.3f  detect %5.1f%%  hardFP %5.2f%%  generalFP %5.2f%%  allFP %5.2f%%  HeyStevenFP %5.2f%%",
                threshold,
                sweep.detectionRate * 100,
                sweep.hardNegativeFPRate * 100,
                sweep.generalNegativeFPRate * 100,
                sweep.overallNegativeFPRate * 100,
                sweep.highlightFPRate * 100
            ))
        }

        print("Evaluating holdout voices: \(holdoutVoices.map(\.name).joined(separator: ", "))")
        let holdoutTrials = try evaluateTrials(
            voices: holdoutVoices,
            setKey: "holdout",
            renderer: renderer,
            runner: runner
        )
        let holdoutMetrics = metrics(for: holdoutTrials, threshold: selectedThreshold)
        print(String(
            format: "Holdout @ %.3f: detection %.1f%% (%d/%d), all-neg FP %.2f%%, hard-neg FP %.2f%%, HeySteven FP %.2f%%, neg-window FP %.2f%%",
            selectedThreshold,
            holdoutMetrics.detectionRate * 100,
            holdoutMetrics.positiveTriggered,
            holdoutMetrics.positiveTrials,
            holdoutMetrics.overallNegativeFPRate * 100,
            holdoutMetrics.hardNegativeFPRate * 100,
            holdoutMetrics.highlightFPRate * 100,
            holdoutMetrics.negativeWindowFPRate * 100
        ))
        print("Holdout sweep:")
        for threshold in thresholdSweep {
            let sweep = metrics(for: holdoutTrials, threshold: threshold)
            print(String(
                format: "  %.3f  detect %5.1f%%  hardFP %5.2f%%  generalFP %5.2f%%  allFP %5.2f%%  winFP %5.2f%%",
                threshold,
                sweep.detectionRate * 100,
                sweep.hardNegativeFPRate * 100,
                sweep.generalNegativeFPRate * 100,
                sweep.overallNegativeFPRate * 100,
                sweep.negativeWindowFPRate * 100
            ))
        }

        let report = markdownReport(
            modelURL: modelURL,
            trainingWindowCounts: options.evaluateOnlyPath == nil ? (wakeWindowCount, otherWindowCount) : nil,
            calibration: calibrationTrials,
            selectedThreshold: selectedThreshold,
            selectionReason: selectionReason,
            holdout: holdoutTrials
        )
        let reportURL = URL(fileURLWithPath: options.reportPath)
        try fileManager.createDirectory(
            at: reportURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try report.write(to: reportURL, atomically: true, encoding: .utf8)
        print("Wrote evaluation report: \(reportURL.path)")
    }
}
