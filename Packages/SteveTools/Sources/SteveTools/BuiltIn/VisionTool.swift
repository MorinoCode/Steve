import Foundation
import SteveCore

/// On-device image understanding tool. It accepts a local image path on Mac or
/// base64 image data, runs Vision OCR and classification locally, and returns
/// compact readable text, labels, and a deterministic summary. Only extracted
/// text and labels are returned to the model; the image bytes are not uploaded.
public struct VisionTool: SteveTool {
    public let id = "vision"
    public let name = "vision"
    public let description = "Look at a photo, screenshot, card, or document on this device. Actions: analyze_image (give image_path or image_base64; optional mode explain, summarize, translate, or ask; optional question and target_language). Returns readable text, visual labels, and a short summary. Use it when the user asks what an image says, what it shows, to explain a screenshot, or to translate text in a picture."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The vision action to run.",
                    enumValues: ["analyze_image"]
                ),
                "image_path": .string("Path to an image file on this Mac, for example a screenshot or photo."),
                "image_base64": .string("Base64-encoded image data. May be a raw base64 string or a data:image/...;base64,... URI. Use image_path instead when the image is already a file."),
                "mode": .string(
                    "What to do with the image. explain is the default; ask is chosen automatically when a question is given without a mode.",
                    enumValues: ["explain", "summarize", "translate", "ask"]
                ),
                "question": .string("Optional focus question about the image, for example 'What is the total price?' or 'What does this card say?'."),
                "target_language": .string("For translate mode: the language to translate the readable text into. Defaults to Persian.")
            ],
            required: ["action"]
        )
    }

    private let analyzer: VisionImageAnalyzer
    private let maximumBase64Length = 24_000_000

    public init(analyzer: VisionImageAnalyzer = VisionImageAnalyzer()) {
        self.analyzer = analyzer
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        guard action == "analyze_image" else {
            return .failure("Unknown vision action '\(action)'. Use analyze_image.")
        }

        let rawQuestion = arguments.optionalString("question")
        let rawMode = arguments.optionalString("mode")?.lowercased()
        let mode: VisionAnalysisMode
        if let rawMode {
            guard let parsed = VisionAnalysisMode(rawValue: rawMode) else {
                return .failure("Unknown vision mode '\(rawMode)'. Use explain, summarize, translate, or ask.")
            }
            mode = parsed
        } else if rawQuestion != nil {
            mode = .ask
        } else {
            mode = .explain
        }
        let targetLanguage = arguments.optionalString("target_language")

        let data: Data
        do {
            data = try loadImageData(arguments: arguments)
        } catch let error as VisionToolInputError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("Could not load the image: \(error.localizedDescription)")
        }

        let analysis: VisionAnalysis
        do {
            analysis = try analyzer.analyze(data: data)
        } catch let error as VisionAnalysisError {
            return .failure(error.localizedDescription)
        } catch {
            return .failure("Image analysis failed: \(error.localizedDescription)")
        }

        let prompt = VisionPromptBuilder.prompt(
            for: analysis,
            mode: mode,
            question: rawQuestion,
            targetLanguage: targetLanguage
        )
        let localReply = VisionPromptBuilder.deterministicReply(
            for: analysis,
            mode: mode,
            question: rawQuestion,
            targetLanguage: targetLanguage
        )

        var lines: [String] = []
        lines.append("Image: \(analysis.pixelWidth)x\(analysis.pixelHeight) pixels.")
        if let language = analysis.detectedLanguage {
            lines.append("Detected language: \(language == "fa" ? "Persian" : "English").")
        }
        if analysis.hasText {
            lines.append("Readable text:")
            lines.append(VisionAnalysisHelpers.compact(analysis.recognizedText, limit: 2400))
        } else {
            lines.append("Readable text: none found.")
        }
        if !analysis.labels.isEmpty {
            lines.append("Visual labels: \(analysis.labelText).")
        }
        if !analysis.sceneDescription.isEmpty {
            lines.append("Scene: \(analysis.sceneDescription)")
        }
        if !analysis.barcodePayloads.isEmpty {
            lines.append("Scannable codes: \(analysis.barcodePayloads.joined(separator: " | "))")
        }
        lines.append("Local summary: \(analysis.summary)")
        if let localReply, mode == .translate || mode == .ask || mode == .summarize {
            lines.append("Local reply: \(localReply)")
        }
        let content = String(lines.joined(separator: "\n").prefix(5000))

        var metadata: [String: String] = [
            "width": String(analysis.pixelWidth),
            "height": String(analysis.pixelHeight),
            "mode": mode.rawValue,
            "hasText": analysis.hasText ? "true" : "false",
            "textLength": String(analysis.recognizedText.count),
            "labels": analysis.labelText,
            "summary": analysis.summary,
            "prompt": prompt,
            "faces": String(analysis.faceCount),
            "animals": analysis.animalText,
            "barcodes": analysis.barcodePayloads.joined(separator: " | "),
            "scene": analysis.sceneDescription,
        ]
        if let language = analysis.detectedLanguage {
            metadata["language"] = language
        }
        if let rawQuestion { metadata["question"] = rawQuestion }
        if let targetLanguage { metadata["targetLanguage"] = targetLanguage }
        if let localReply { metadata["localReply"] = localReply }
        if analysis.hasText {
            metadata["text"] = VisionAnalysisHelpers.compact(analysis.recognizedText, limit: 4000)
        }

        return .success(content, metadata: metadata)
    }

    // MARK: - Input loading

    private enum VisionToolInputError: Error, LocalizedError {
        case noImage
        case fileNotFound(String)
        case fileTooLarge
        case invalidBase64
        case base64TooLarge
        case emptyImage

        var errorDescription: String? {
            switch self {
            case .noImage:
                return "Give me an image path or base64 image data to analyze."
            case .fileNotFound(let path):
                return "I couldn't find an image at '\(path)'. Check the path and try again."
            case .fileTooLarge:
                return "That image is too large to analyze. Use an image under 20 MB."
            case .invalidBase64:
                return "The base64 image data is not valid. Provide a PNG, JPEG, HEIC, or WebP image."
            case .base64TooLarge:
                return "The base64 image data is too large to analyze. Use an image under 20 MB."
            case .emptyImage:
                return "The image data is empty."
            }
        }
    }

    private func loadImageData(arguments: [String: SendableValue]) throws -> Data {
        if let path = arguments.optionalString("image_path") ?? arguments.optionalString("path") {
            let expanded = (path as NSString).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded)
            guard FileManager.default.fileExists(atPath: url.path) else {
                throw VisionToolInputError.fileNotFound(path)
            }
            let values = try? url.resourceValues(forKeys: [.fileSizeKey])
            if let size = values?.fileSize, size > VisionImageAnalyzer.maximumInputBytes {
                throw VisionToolInputError.fileTooLarge
            }
            let data: Data
            do {
                data = try Data(contentsOf: url, options: [.mappedIfSafe])
            } catch {
                throw VisionToolInputError.fileNotFound(path)
            }
            guard !data.isEmpty else { throw VisionToolInputError.emptyImage }
            guard data.count <= VisionImageAnalyzer.maximumInputBytes else {
                throw VisionToolInputError.fileTooLarge
            }
            return data
        }

        if let base64Value = arguments["image_base64"] ?? arguments["image_data"],
           let raw = base64Value.stringValue {
            return try decodeBase64Image(raw)
        }

        throw VisionToolInputError.noImage
    }

    /// Strictly decodes raw base64 or a data URI while ignoring only whitespace.
    /// Invalid characters fail instead of being silently dropped.
    private func decodeBase64Image(_ raw: String) throws -> Data {
        var payload = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !payload.isEmpty else { throw VisionToolInputError.emptyImage }
        if payload.lowercased().hasPrefix("data:") {
            guard let comma = payload.firstIndex(of: ",") else {
                throw VisionToolInputError.invalidBase64
            }
            let header = payload[..<comma].lowercased()
            guard header.contains(";base64") else {
                throw VisionToolInputError.invalidBase64
            }
            payload = String(payload[payload.index(after: comma)...])
        }
        guard payload.count <= maximumBase64Length else {
            throw VisionToolInputError.base64TooLarge
        }
        let compact = payload.unicodeScalars.filter { scalar in
            !CharacterSet.whitespacesAndNewlines.contains(scalar)
        }
        let cleaned = String(String.UnicodeScalarView(compact))
        guard !cleaned.isEmpty else {
            throw VisionToolInputError.emptyImage
        }
        guard let data = Data(base64Encoded: cleaned), !data.isEmpty else {
            throw VisionToolInputError.invalidBase64
        }
        guard data.count <= VisionImageAnalyzer.maximumInputBytes else {
            throw VisionToolInputError.base64TooLarge
        }
        return data
    }
}
