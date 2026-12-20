import CoreGraphics
import Foundation
import ImageIO
import Vision

/// One visual classification label returned by Vision.
public struct VisionLabel: Codable, Hashable, Sendable {
    public var identifier: String
    public var confidence: Double

    public init(identifier: String, confidence: Double) {
        self.identifier = identifier
        self.confidence = confidence
    }

    /// Human-readable label, for example "coffee cup" instead of "coffee_cup".
    public var displayName: String {
        identifier
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Result of an on-device Vision pass over one image.
public struct VisionAnalysis: Sendable, Equatable {
    /// Recognized text, one line per row, top to bottom.
    public var recognizedText: String
    /// Individual text lines in reading order.
    public var textLines: [String]
    /// Filtered image classification labels, strongest first.
    public var labels: [VisionLabel]
    /// Source image width in pixels.
    public var pixelWidth: Int
    /// Source image height in pixels.
    public var pixelHeight: Int
    /// Best-effort language hint for recognized text: "fa", "en", or nil.
    public var detectedLanguage: String?
    /// Deterministic, local description built only from OCR text and labels.
    public var summary: String
    /// Animals detected by Vision, strongest first (for example "dog", "cat").
    public var animals: [VisionLabel]
    /// Number of human faces detected in the image.
    public var faceCount: Int
    /// Decoded payloads from QR codes and barcodes found in the image.
    public var barcodePayloads: [String]
    /// Natural-language scene description built from labels, animals, faces, and codes.
    public var sceneDescription: String

    public init(
        recognizedText: String = "",
        textLines: [String] = [],
        labels: [VisionLabel] = [],
        pixelWidth: Int = 0,
        pixelHeight: Int = 0,
        detectedLanguage: String? = nil,
        summary: String = "",
        animals: [VisionLabel] = [],
        faceCount: Int = 0,
        barcodePayloads: [String] = [],
        sceneDescription: String = ""
    ) {
        self.recognizedText = recognizedText
        self.textLines = textLines
        self.labels = labels
        self.pixelWidth = pixelWidth
        self.pixelHeight = pixelHeight
        self.detectedLanguage = detectedLanguage
        self.summary = summary
        self.animals = animals
        self.faceCount = faceCount
        self.barcodePayloads = barcodePayloads
        self.sceneDescription = sceneDescription
    }

    /// True when the image produced no text and no visual labels.
    public var isEmpty: Bool {
        recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && labels.isEmpty && animals.isEmpty && faceCount == 0 && barcodePayloads.isEmpty
    }

    public var hasText: Bool {
        !recognizedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Short comma-separated label list, used in prompts and tool output.
    public var labelText: String {
        labels.map(\.displayName).joined(separator: ", ")
    }

    /// Short comma-separated animal list.
    public var animalText: String {
        animals.map(\.displayName).joined(separator: ", ")
    }

    /// True when object, animal, face, or code detection added scene details.
    public var hasSceneDetails: Bool {
        !animals.isEmpty || faceCount > 0 || !barcodePayloads.isEmpty
    }
}

public enum VisionAnalysisMode: String, Codable, CaseIterable, Hashable, Sendable {
    case explain
    case summarize
    case translate
    case ask

    public var title: String {
        switch self {
        case .explain: return "Explain"
        case .summarize: return "Summarize"
        case .translate: return "Translate"
        case .ask: return "Ask about image"
        }
    }

    /// Extra instruction added to the assistant system prompt for this mode.
    public var systemInstruction: String {
        switch self {
        case .explain:
            return "The user shared an image. Explain what it shows using only the readable text and visual labels provided. Do not invent details that are not in the analysis."
        case .summarize:
            return "The user shared an image. Summarize its important text and content in a few clear spoken sentences. Use only the readable text and visual labels provided."
        case .translate:
            return "The user shared an image and wants its readable text translated. Translate only the recognized text. Do not add facts or experiences that are not in the text."
        case .ask:
            return "The user shared an image and asked a question about it. Answer from the readable text and visual labels provided. If the answer is not visible, say that clearly. Do not invent details."
        }
    }
}

public enum VisionAnalysisError: Error, LocalizedError, Equatable, Sendable {
    case emptyImageData
    case invalidImageData
    case unsupportedImage
    case imageTooLarge
    case analysisFailed(String)

    public var errorDescription: String? {
        switch self {
        case .emptyImageData:
            return "The image is empty."
        case .invalidImageData:
            return "The image could not be read. Use a PNG, JPEG, HEIC, or WebP image."
        case .unsupportedImage:
            return "The image format is not supported."
        case .imageTooLarge:
            return "The image is too large to analyze. Use an image under 20 MB."
        case .analysisFailed(let reason):
            return "Image analysis failed: \(reason)"
        }
    }
}

/// Cross-platform on-device image analysis using Apple's Vision framework.
/// No network access and no third-party model are needed.
public struct VisionImageAnalyzer: Sendable {
    /// Images larger than this byte limit are rejected before decoding.
    public static let maximumInputBytes = 20 * 1024 * 1024
    /// Longest side used for OCR and classification after downscaling.
    public static let defaultMaximumDimension: CGFloat = 2048
    /// Lowest OCR confidence accepted for a text line.
    public static let minimumTextConfidence: Float = 0.3
    /// Lowest classification confidence accepted for a label.
    public static let minimumLabelConfidence: Float = 0.25
    public static let maximumLabels = 8

    public init() {}

    // MARK: - Analyzing data

    /// Decodes image data and runs OCR plus image classification locally.
    public func analyze(data: Data) throws -> VisionAnalysis {
        guard !data.isEmpty else { throw VisionAnalysisError.emptyImageData }
        guard data.count <= Self.maximumInputBytes else { throw VisionAnalysisError.imageTooLarge }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            throw VisionAnalysisError.invalidImageData
        }
        let originalSize = Self.pixelSize(of: source)
        guard let cgImage = Self.downscaledImage(from: source, maxDimension: Self.defaultMaximumDimension) else {
            throw VisionAnalysisError.invalidImageData
        }
        let width = originalSize.width > 0 ? originalSize.width : cgImage.width
        let height = originalSize.height > 0 ? originalSize.height : cgImage.height
        return analyze(cgImage: cgImage, sourceWidth: width, sourceHeight: height)
    }

    /// Runs OCR and classification on an already decoded image.
    public func analyze(
        cgImage: CGImage,
        sourceWidth: Int? = nil,
        sourceHeight: Int? = nil
    ) -> VisionAnalysis {
        let width = sourceWidth ?? cgImage.width
        let height = sourceHeight ?? cgImage.height
        let lines = Self.recognizeTextLines(in: cgImage)
        let labels = Self.classifyImage(cgImage)
        let animals = Self.recognizeAnimals(in: cgImage)
        let faceCount = Self.countFaces(in: cgImage)
        let barcodes = Self.readBarcodes(in: cgImage)
        let text = lines.joined(separator: "\n")
        let language = VisionAnalysisHelpers.detectLanguage(in: text)
        let scene = VisionAnalysisHelpers.makeSceneDescription(
            labels: labels,
            animals: animals,
            faceCount: faceCount,
            barcodePayloads: barcodes
        )
        let draft = VisionAnalysis(
            recognizedText: text,
            textLines: lines,
            labels: labels,
            pixelWidth: width,
            pixelHeight: height,
            detectedLanguage: language,
            animals: animals,
            faceCount: faceCount,
            barcodePayloads: barcodes,
            sceneDescription: scene
        )
        var analysis = draft
        analysis.summary = VisionAnalysisHelpers.makeSummary(for: draft)
        return analysis
    }

    // MARK: - OCR

    public static func recognizeTextLines(in image: CGImage) -> [String] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        if #available(iOS 16.0, macOS 13.0, *) {
            request.automaticallyDetectsLanguage = true
        }
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations = request.results ?? []
        let sorted = observations.sorted { lhs, rhs in
            let leftBox = lhs.boundingBox
            let rightBox = rhs.boundingBox
            if abs(leftBox.midY - rightBox.midY) > 0.02 {
                return leftBox.midY > rightBox.midY
            }
            return leftBox.minX < rightBox.minX
        }
        var lines: [String] = []
        for observation in sorted {
            guard let candidate = observation.topCandidates(1).first,
                  candidate.confidence >= Self.minimumTextConfidence else { continue }
            let cleaned = candidate.string
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleaned.isEmpty else { continue }
            if lines.last != cleaned {
                lines.append(cleaned)
            }
        }
        return lines
    }

    // MARK: - Classification

    static func classifyImage(_ image: CGImage) -> [VisionLabel] {
        let request = VNClassifyImageRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let raw = (request.results ?? []).map { observation in
            VisionLabel(
                identifier: observation.identifier,
                confidence: Double(observation.confidence)
            )
        }
        return filterLabels(raw)
    }

    /// Detects animals (for example dog or cat) with Apple's Vision framework.
    static func recognizeAnimals(in image: CGImage) -> [VisionLabel] {
        let request = VNRecognizeAnimalsRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        var raw: [VisionLabel] = []
        for observation in request.results ?? [] {
            for label in observation.labels {
                raw.append(VisionLabel(identifier: label.identifier, confidence: Double(label.confidence)))
            }
        }
        return filterLabels(raw, minimumConfidence: 0.3, limit: 4)
    }

    /// Counts human faces with Apple's Vision framework.
    static func countFaces(in image: CGImage) -> Int {
        let request = VNDetectFaceRectanglesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return 0
        }
        return request.results?.count ?? 0
    }

    /// Reads QR code and barcode payloads with Apple's Vision framework.
    static func readBarcodes(in image: CGImage) -> [String] {
        let request = VNDetectBarcodesRequest()
        let handler = VNImageRequestHandler(cgImage: image, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        var payloads: [String] = []
        for observation in request.results ?? [] {
            guard let raw = observation.payloadStringValue?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !raw.isEmpty else { continue }
            let compact = String(raw.prefix(200))
            if !payloads.contains(compact) {
                payloads.append(compact)
            }
            if payloads.count >= 3 { break }
        }
        return payloads
    }

    /// Filters classification labels by confidence, removes duplicates, and
    /// keeps the strongest labels in descending confidence order.
    public static func filterLabels(
        _ raw: [VisionLabel],
        minimumConfidence: Float = VisionImageAnalyzer.minimumLabelConfidence,
        limit: Int = VisionImageAnalyzer.maximumLabels
    ) -> [VisionLabel] {
        guard limit > 0 else { return [] }
        var bestByKey: [String: VisionLabel] = [:]
        for label in raw {
            let normalized = label.identifier
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
            guard !normalized.isEmpty,
                  label.confidence.isFinite,
                  label.confidence >= Double(minimumConfidence) else { continue }
            let key = normalized
                .replacingOccurrences(of: "_", with: " ")
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            let display = VisionLabel(identifier: normalized, confidence: min(max(label.confidence, 0), 1))
            if let existing = bestByKey[key] {
                if display.confidence > existing.confidence {
                    bestByKey[key] = display
                }
            } else {
                bestByKey[key] = display
            }
        }
        return bestByKey.values
            .sorted { lhs, rhs in
                if lhs.confidence != rhs.confidence { return lhs.confidence > rhs.confidence }
                return lhs.identifier < rhs.identifier
            }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - Image decoding and compression

    static func pixelSize(of source: CGImageSource) -> (width: Int, height: Int) {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else {
            return (0, 0)
        }
        let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue ?? 0
        let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue ?? 0
        return (width, height)
    }

    static func downscaledImage(from source: CGImageSource, maxDimension: CGFloat) -> CGImage? {
        let maxPixel = max(64, Int(maxDimension.rounded()))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            kCGImageSourceShouldCacheImmediately: true,
        ]
        if let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return thumbnail
        }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }

    /// Downscales and re-encodes image data as JPEG. Useful before attaching a
    /// camera photo or a large screenshot to a request.
    public static func downscaledJPEGData(
        from data: Data,
        maxDimension: CGFloat = 1600,
        quality: CGFloat = 0.8
    ) -> Data? {
        guard !data.isEmpty, data.count <= maximumInputBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = downscaledImage(from: source, maxDimension: maxDimension) else {
            return nil
        }
        return jpegData(from: image, quality: quality)
    }

    /// Encodes a `CGImage` as JPEG, optionally limiting its longest side.
    public static func downscaledJPEGData(
        from image: CGImage,
        maxDimension: CGFloat = 1600,
        quality: CGFloat = 0.8
    ) -> Data? {
        let longestSide = max(image.width, image.height)
        guard longestSide > Int(maxDimension.rounded()), maxDimension > 0 else {
            return jpegData(from: image, quality: quality)
        }
        let scale = maxDimension / CGFloat(longestSide)
        let targetWidth = max(1, Int((CGFloat(image.width) * scale).rounded()))
        let targetHeight = max(1, Int((CGFloat(image.height) * scale).rounded()))
        guard let context = CGContext(
            data: nil,
            width: targetWidth,
            height: targetHeight,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: targetWidth, height: targetHeight))
        guard let downscaled = context.makeImage() else { return nil }
        return jpegData(from: downscaled, quality: quality)
    }

    private static func jpegData(from image: CGImage, quality: CGFloat) -> Data? {
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output,
            "public.jpeg" as CFString,
            1,
            nil
        ) else {
            return nil
        }
        let clampedQuality = min(max(quality, 0.1), 1.0)
        let properties: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: clampedQuality]
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }
}

/// Pure helper functions for summaries, language detection, and prompt-safe
/// compact text. Kept public so the app and tests can use them directly.
public enum VisionAnalysisHelpers {
    /// Detects Persian/Arabic script versus Latin script from OCR text.
    public static func detectLanguage(in text: String) -> String? {
        var persian = 0
        var latin = 0
        for scalar in text.unicodeScalars {
            let value = scalar.value
            if (0x0600...0x06FF).contains(value) || (0x0750...0x077F).contains(value) {
                persian += 1
            } else if (0x0041...0x005A).contains(value) || (0x0061...0x007A).contains(value) {
                latin += 1
            }
        }
        guard persian + latin > 0 else { return nil }
        return persian >= latin ? "fa" : "en"
    }

    /// Extra scene details beyond the object labels: faces, animals, and codes.
    public static func sceneExtras(animals: [VisionLabel], faceCount: Int, barcodePayloads: [String]) -> String {
        var parts: [String] = []
        if faceCount > 0 {
            parts.append(faceCount == 1 ? "1 face" : "\(faceCount) faces")
        }
        let animalNames = animals.map(\.displayName)
        if !animalNames.isEmpty {
            parts.append(animalNames.joined(separator: ", "))
        }
        if !barcodePayloads.isEmpty {
            parts.append(barcodePayloads.count == 1 ? "a QR or barcode" : "\(barcodePayloads.count) QR or barcodes")
        }
        return parts.joined(separator: ", ")
    }

    /// True when labels and scene extras carry no visual information.
    public static func sceneDescriptionIsEmpty(
        labels: [VisionLabel],
        animals: [VisionLabel],
        faceCount: Int,
        barcodePayloads: [String]
    ) -> Bool {
        labels.isEmpty && animals.isEmpty && faceCount <= 0 && barcodePayloads.isEmpty
    }

    /// Natural-language scene description from object labels and scene extras.
    public static func makeSceneDescription(
        labels: [VisionLabel],
        animals: [VisionLabel],
        faceCount: Int,
        barcodePayloads: [String]
    ) -> String {
        var parts: [String] = []
        let labelNames = labels.map(\.displayName)
        if !labelNames.isEmpty {
            parts.append(labelNames.joined(separator: ", "))
        }
        let extras = sceneExtras(animals: animals, faceCount: faceCount, barcodePayloads: barcodePayloads)
        if !extras.isEmpty {
            parts.append(extras)
        }
        guard !parts.isEmpty else { return "" }
        return "Scene: \(parts.joined(separator: "; "))."
    }

    /// Deterministic local summary built only from OCR lines, labels, and scene details.
    public static func makeSummary(for analysis: VisionAnalysis) -> String {
        let text = analysis.recognizedText
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let labels = analysis.labelText
        let extras = sceneExtras(
            animals: analysis.animals,
            faceCount: analysis.faceCount,
            barcodePayloads: analysis.barcodePayloads
        )
        let extraSentence = extras.isEmpty ? "" : " Detected: \(extras)."
        if !text.isEmpty {
            let snippet = text.count > 180 ? String(text.prefix(180)) + "…" : text
            if labels.isEmpty {
                return "Readable text: \(snippet)\(extraSentence.isEmpty ? "" : extraSentence)"
            }
            return "Readable text: \(snippet) Likely content: \(labels).\(extraSentence)"
        }
        if !labels.isEmpty {
            return "No readable text was found. The image looks like: \(labels).\(extraSentence)"
        }
        if !extras.isEmpty {
            return "No readable text was found. Detected: \(extras)."
        }
        return "No readable text or clear objects were recognized in this image."
    }

    /// Shortens text for prompts and tool output without cutting a grapheme.
    public static func compact(_ raw: String, limit: Int) -> String {
        let cleaned = raw
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard limit > 0, cleaned.count > limit else { return cleaned }
        let end = cleaned.index(cleaned.startIndex, offsetBy: limit)
        return String(cleaned[..<end]).trimmingCharacters(in: .whitespaces) + "…"
    }
}

/// Builds assistant prompts from a local `VisionAnalysis`. The image itself is
/// never sent anywhere by this builder; only text extracted on device is used.
public enum VisionPromptBuilder {
    public static let systemPromptPrefix = "You are Steve, a helpful voice assistant. You can see an image only through the on-device text and labels provided."

    /// System prompt for a vision request, combining the mode instruction.
    public static func systemPrompt(for mode: VisionAnalysisMode) -> String {
        "\(systemPromptPrefix) \(mode.systemInstruction) Reply in short natural spoken sentences with no markdown or lists."
    }

    /// Builds the user-facing prompt that carries OCR text, labels, mode, and
    /// the optional focus question or target language.
    public static func prompt(
        for analysis: VisionAnalysis,
        mode: VisionAnalysisMode,
        question: String? = nil,
        targetLanguage: String? = nil
    ) -> String {
        var sections: [String] = []
        sections.append(Self.systemPrompt(for: mode))
        var facts: [String] = []
        if analysis.pixelWidth > 0, analysis.pixelHeight > 0 {
            facts.append("Image size: \(analysis.pixelWidth)x\(analysis.pixelHeight) pixels.")
        }
        if let language = analysis.detectedLanguage {
            facts.append("Detected text language: \(language == "fa" ? "Persian" : "English").")
        }
        facts.append("Visual labels: \(analysis.labelText.isEmpty ? "none" : analysis.labelText).")
        let extras = VisionAnalysisHelpers.sceneExtras(
            animals: analysis.animals,
            faceCount: analysis.faceCount,
            barcodePayloads: analysis.barcodePayloads
        )
        if !extras.isEmpty {
            facts.append("Scene details: \(extras).")
        }
        if !analysis.barcodePayloads.isEmpty {
            let compactCodes = analysis.barcodePayloads.map { VisionAnalysisHelpers.compact($0, limit: 200) }
            facts.append("Scannable code payloads: \(compactCodes.joined(separator: " | ")).")
        }
        sections.append(facts.joined(separator: " "))
        if analysis.hasText {
            let text = VisionAnalysisHelpers.compact(analysis.recognizedText, limit: 3000)
            sections.append("Readable text from the image:\n\(text)")
        } else {
            sections.append("No readable text was found in the image.")
        }
        let target = targetLanguage?.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedQuestion = question?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .translate:
            let language = (target?.isEmpty == false) ? target ?? "Persian" : "Persian"
            sections.append("Task: Translate the readable text above into \(language). Return only the translation. If there is no readable text, say there is no text to translate.")
        case .ask:
            let prompt = (trimmedQuestion?.isEmpty == false) ? trimmedQuestion ?? "" : "What is in this image?"
            sections.append("Question about the image: \(prompt)")
        case .explain:
            sections.append("Task: Explain what this image shows in simple terms.")
        case .summarize:
            sections.append("Task: Summarize the image's readable text and content.")
        }
        return sections.joined(separator: "\n\n")
    }

    /// A local reply that never invents visual details. It returns a readable
    /// extraction and summary when possible. Translation uses the optional
    /// local translator closure; when none is supplied, it returns the
    /// extracted text and says translation needs a translation engine.
    public static func deterministicReply(
        for analysis: VisionAnalysis,
        mode: VisionAnalysisMode,
        question: String? = nil,
        targetLanguage: String? = nil,
        translator: ((_ text: String, _ targetLanguage: String) -> String?)? = nil
    ) -> String? {
        let text = analysis.recognizedText.trimmingCharacters(in: .whitespacesAndNewlines)
        switch mode {
        case .summarize:
            return analysis.summary
        case .explain:
            if !text.isEmpty {
                let snippet = VisionAnalysisHelpers.compact(text, limit: 400)
                if analysis.labels.isEmpty {
                    return "I can read this text: \(snippet)"
                }
                return "I can read this text: \(snippet) It looks like: \(analysis.labelText)."
            }
            if !analysis.labels.isEmpty {
                var reply = "I don't see readable text. The image looks like: \(analysis.labelText)."
                if !analysis.sceneDescription.isEmpty {
                    reply += " \(analysis.sceneDescription)"
                }
                if let firstCode = analysis.barcodePayloads.first {
                    reply += " It contains a scannable code: \(VisionAnalysisHelpers.compact(firstCode, limit: 200))"
                }
                return reply
            }
            if let firstCode = analysis.barcodePayloads.first {
                return "I found a scannable code in the image. It contains: \(VisionAnalysisHelpers.compact(firstCode, limit: 200))"
            }
            if !analysis.sceneDescription.isEmpty {
                return "I don't see readable text. \(analysis.sceneDescription)"
            }
            return analysis.summary
        case .translate:
            guard !text.isEmpty else { return "I couldn't find any readable text to translate." }
            let language = (targetLanguage?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
                ? (targetLanguage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "Persian")
                : "Persian"
            if let translated = translator?(text, language)?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !translated.isEmpty {
                return translated
            }
            let snippet = VisionAnalysisHelpers.compact(text, limit: 400)
            return "I can read this text, but I need a translation engine to translate it into \(language): \(snippet)"
        case .ask:
            guard let trimmed = question?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
                return analysis.summary
            }
            let lower = trimmed.lowercased()
            let readingQuestions = [
                "what does it say", "what does this say", "read it", "read this", "read the image",
                "چی نوشته", "چی میگه", "چی می‌گه", "بخوان", "متنش", "متن چیه",
            ]
            if !text.isEmpty, readingQuestions.contains(where: { lower.contains($0) }) {
                return "The image says: \(VisionAnalysisHelpers.compact(text, limit: 500))"
            }
            let peopleQuestions = ["how many people", "how many faces", "how many persons", "چند نفر", "چند تا آدم", "چند چهره"]
            if analysis.faceCount > 0, peopleQuestions.contains(where: { lower.contains($0) }) {
                return analysis.faceCount == 1 ? "I can see 1 face in the image." : "I can see \(analysis.faceCount) faces in the image."
            }
            if !analysis.animals.isEmpty, lower.contains("animal") || lower.contains("dog") || lower.contains("cat") || lower.contains("حیوان") || lower.contains("سگ") || lower.contains("گربه") {
                return "I can see: \(analysis.animalText)."
            }
            if let code = analysis.barcodePayloads.first, lower.contains("qr") || lower.contains("barcode") || lower.contains("بارکد") {
                return "The code contains: \(VisionAnalysisHelpers.compact(code, limit: 200))"
            }
            return nil
        }
    }
}
