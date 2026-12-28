import Foundation
import SteveCore
#if canImport(PDFKit)
import PDFKit
#endif
import UniformTypeIdentifiers

/// Multi-modal reasoning tool that combines image, text, and audio inputs
/// to answer complex questions. Uses VisionImageAnalyzer for image OCR/label
/// extraction, and can process audio file paths for context.
///
/// Security: Only reads files from user-accessible directories (Documents,
/// Downloads, Desktop, Music, or temporary directory). Prevents path
/// traversal attacks by resolving and validating the canonical path before
/// reading.
public struct MultiModalReasoning: SteveTool {
    public let id = "multi_modal_reasoning"
    public let name = "multi_modal_reasoning"
    public let description = "Analyzes image, text, and audio together to answer complex questions. Supports image_path, image_base64, audio_path, audio_base64, question, and language."

    /// Maximum file size allowed for processing (20 MB).
    public static let maxFileSize: Int64 = 20 * 1024 * 1024

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The multimodal action to run.",
                    enumValues: ["analyze_multimodal"]
                ),
                "image_path": .string("Path to an image file on this device (optional)."),
                "image_base64": .string("Base64-encoded image data (optional)."),
                "audio_path": .string("Path to an audio file on this device (optional)."),
                "audio_base64": .string("Base64-encoded audio data (optional)."),
                "question": .string("Question about the image/audio/text content."),
                "language": .string("Language for the answer, e.g. 'en', 'fa', 'ar', 'tr', 'ur', 'ru', 'zh'.")
            ],
            required: ["action", "question"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        guard action == "analyze_multimodal" else {
            return .failure("Unknown multimodal action '\(action)'. Use analyze_multimodal.")
        }

        guard let question = arguments.optionalString("question"), !question.isEmpty else {
            return .failure("Question is required.")
        }

        let language = arguments.optionalString("language") ?? "en"

        var contextParts: [String] = []

        // Process image
        if let imagePath = arguments.optionalString("image_path"), !imagePath.isEmpty {
            let imageUrl = URL(fileURLWithPath: imagePath)

            // Resolve symlinks and validate path stays within user-accessible directories
            guard let resolvedURL = imageUrl.resolvingSymlinksInPath() else {
                return .failure("I couldn't resolve the image path '\(imagePath)'. Check the path and try again.")
            }
            let resolvedPath = resolvedURL.path

            guard isPathWithinAllowedDirectories(resolvedPath) else {
                return .failure("Access to '\(imagePath)' is not allowed. Image files must be stored in Documents, Downloads, Desktop, Music, or temporary folders.")
            }

            guard FileManager.default.fileExists(atPath: resolvedPath) else {
                return .failure("I couldn't find an image at '\(imagePath)'.")
            }
            let ext = resolvedPath.lowercased().split(separator: ".").last?.lowercased() ?? ""
            guard ["jpg", "jpeg", "png", "webp", "heic", "bmp", "tiff"].contains(ext) else {
                return .failure("Unsupported image format '\(ext)'.")
            }

            // Check file size before reading
            let fileSize = try FileManager.default.attributesOfItem(atPath: resolvedPath)[.size] as? Int64 ?? 0
            guard fileSize <= Self.maxFileSize else {
                return .failure("The image is too large (\(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))). Maximum allowed size is \(ByteCountFormatter.string(fromByteCount: Self.maxFileSize, countStyle: .file)).")
            }

            do {
                let data = try Data(contentsOf: resolvedURL)
                // Use VisionImageAnalyzer to extract text/labels
                let analysis = try VisionImageAnalyzer().analyze(data: data)
                if !analysis.recognizedText.isEmpty {
                    contextParts.append("Image text: \(analysis.recognizedText)")
                }
                if !analysis.labelText.isEmpty {
                    contextParts.append("Image labels: \(analysis.labelText)")
                }
                if !analysis.sceneDescription.isEmpty {
                    contextParts.append("Image scene: \(analysis.sceneDescription)")
                }
            } catch {
                return .failure("I couldn't analyze the image: \(error.localizedDescription)")
            }
        } else if let imageBase64 = arguments.optionalString("image_base64"), !imageBase64.isEmpty {
            // Decode base64 image
            guard let imageData = Data(base64Encoded: imageBase64) else {
                return .failure("Invalid base64 image data.")
            }
            do {
                let analysis = try VisionImageAnalyzer().analyze(data: imageData)
                if !analysis.recognizedText.isEmpty {
                    contextParts.append("Image text: \(analysis.recognizedText)")
                }
                if !analysis.labelText.isEmpty {
                    contextParts.append("Image labels: \(analysis.labelText)")
                }
                if !analysis.sceneDescription.isEmpty {
                    contextParts.append("Image scene: \(analysis.sceneDescription)")
                }
            } catch {
                return .failure("I couldn't analyze the image: \(error.localizedDescription)")
            }
        }

        // Process audio (metadata only - full audio analysis requires speech recognition)
        if let audioPath = arguments.optionalString("audio_path"), !audioPath.isEmpty {
            let audioUrl = URL(fileURLWithPath: audioPath)

            // Resolve symlinks and validate path stays within user-accessible directories
            guard let resolvedURL = audioUrl.resolvingSymlinksInPath() else {
                return .failure("I couldn't resolve the audio path '\(audioPath)'. Check the path and try again.")
            }
            let resolvedPath = resolvedURL.path

            guard isPathWithinAllowedDirectories(resolvedPath) else {
                return .failure("Access to '\(audioPath)' is not allowed. Audio files must be stored in Music, Downloads, Documents, or temporary folders.")
            }

            guard FileManager.default.fileExists(atPath: resolvedPath) else {
                return .failure("I couldn't find an audio file at '\(audioPath)'.")
            }
            contextParts.append("Audio file: \(resolvedURL.lastPathComponent)")
        } else if let audioBase64 = arguments.optionalString("audio_base64"), !audioBase64.isEmpty {
            contextParts.append("Audio data provided (base64 encoded).")
        }

        // Build combined context
        var fullPrompt = question
        if !contextParts.isEmpty {
            fullPrompt = "Context from media:\n\(contextParts.joined(separator: "\n"))\n\nQuestion: \(question)"
        }

        // Return the combined context for the model to process
        return .success(
            fullPrompt,
            metadata: [
                "language": language,
                "has_image": arguments.optionalString("image_path") != nil || arguments.optionalString("image_base64") != nil,
                "has_audio": arguments.optionalString("audio_path") != nil || arguments.optionalString("audio_base64") != nil,
                "context_length": String(fullPrompt.count)
            ]
        )
    }

    /// Validates that the resolved file path is within user-accessible directories
    /// (Documents, Downloads, Desktop, Music, or temporary directory) to prevent
    /// directory traversal attacks.
    private func isPathWithinAllowedDirectories(_ path: String) -> Bool {
        let fileManager = FileManager.default
        let allowedDirs = [
            fileManager.urls(for: .documentDirectory, in: .userDomainMask).first?.path,
            fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path,
            fileManager.urls(for: .desktopDirectory, in: .userDomainMask).first?.path,
            fileManager.urls(for: .musicDirectory, in: .userDomainMask).first?.path,
            NSTemporaryDirectory()
        ].compactMap { $0 }

        guard let resolvedPath = URL(fileURLWithPath: path).resolvingSymlinksInPath()?.path else {
            return false
        }

        return allowedDirs.contains { dir in
            resolvedPath.hasPrefix(dir + "/") || resolvedPath == dir
        }
    }
}