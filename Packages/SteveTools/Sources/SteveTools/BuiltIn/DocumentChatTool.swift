import Foundation
import SteveCore
#if canImport(PDFKit)
import PDFKit
#endif
import UniformTypeIdentifiers

/// Reads PDF, TXT, DOCX, XLSX, PPTX, and CSV documents from the device,
/// extracts readable text, and returns it so the model can answer questions
/// about the document. Actions: read_document (give file_path).
///
/// Security: Only reads files from user-accessible directories (Documents,
/// Downloads, Desktop, or temporary directory). Prevents path traversal
/// attacks by resolving and validating the canonical path before reading.
public struct DocumentChatTool: SteveTool {
    public let id = "document_chat"
    public let name = "document_chat"
    public let description = "Read a PDF, TXT, DOCX, XLSX, PPTX, or CSV document from this device, extract its readable text, and return a short summary plus the first part of the text so the assistant can answer questions about it. Actions: read_document (give file_path)."

    /// Maximum file size allowed for processing (10 MB).
    public static let maxFileSize: Int64 = 10 * 1024 * 1024

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The document action to run.",
                    enumValues: ["read_document"]
                ),
                "file_path": .string("Full path to a PDF, TXT, DOCX, XLSX, PPTX, or CSV file on this device.")
            ],
            required: ["action", "file_path"]
        )
    }

    public init() {}

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        guard action == "read_document" else {
            return .failure("Unknown document action '\(action)'. Use read_document.")
        }

        let filePath = try arguments.requiredString("file_path")
        let url = URL(fileURLWithPath: filePath)

        // Resolve symlinks and validate path stays within user-accessible directories
        guard let resolvedURL = url.resolvingSymlinksInPath() else {
            return .failure("I couldn't resolve the file path '\(filePath)'. Check the path and try again.")
        }
        let resolvedPath = resolvedURL.path

        guard isPathWithinAllowedDirectories(resolvedPath) else {
            return .failure("Access to '\(filePath)' is not allowed. Documents must be stored in Documents, Downloads, Desktop, or temporary folders.")
        }

        guard FileManager.default.fileExists(atPath: resolvedPath) else {
            return .failure("I couldn't find a document at '\(filePath)'. Check the path and try again.")
        }

        let ext = resolvedPath.lowercased().split(separator: ".").last?.lowercased() ?? ""
        guard ["pdf", "txt", "docx", "xlsx", "pptx", "csv"].contains(ext) else {
            return .failure("Unsupported document type '\(ext)'. Use PDF, TXT, DOCX, XLSX, PPTX, or CSV.")
        }

        // Check file size before reading
        let fileSize = try FileManager.default.attributesOfItem(atPath: resolvedPath)[.size] as? Int64 ?? 0
        guard fileSize <= Self.maxFileSize else {
            return .failure("The document is too large (\(ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file))). Maximum allowed size is \(ByteCountFormatter.string(fromByteCount: Self.maxFileSize, countStyle: .file)).")
        }

        let text: String
        do {
            text = try extractText(from: resolvedPath, ext: ext)
        } catch {
            return .failure("I couldn't read that document: \(error.localizedDescription)")
        }

        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure("The document is empty or I could not extract any text from it.")
        }

        let preview = String(text.prefix(2000))
        let fullLength = text.count
        let summary = deterministicSummary(text)

        return .success(
            "Document read successfully (\(fullLength) characters).\n\n\(summary)\n\n--- Preview ---\n\(preview)",
            metadata: [
                "file_path": resolvedPath,
                "file_type": ext,
                "character_count": String(fullLength),
                "preview_length": String(preview.count)
            ]
        )
    }

    // MARK: - Text extraction

    private func extractText(from url: URL, ext: String) throws -> String {
        switch ext {
        case "pdf":
            return try extractPDFText(from: url)
        case "txt":
            return try extractTextFile(from: url)
        case "docx":
            return try extractDocxText(from: url)
        case "xlsx":
            return try extractXlsxText(from: url)
        case "pptx":
            return try extractPptxText(from: url)
        case "csv":
            return try extractCsvText(from: url)
        default:
            throw ToolExecutionError.invalidArgument("Unsupported file type '\(ext)'.")
        }
    }

    /// Validates that the resolved file path is within user-accessible directories
    /// (Documents, Downloads, Desktop, or temporary directory) to prevent
    /// directory traversal attacks.
    private func isPathWithinAllowedDirectories(_ path: String) -> Bool {
        let fileManager = FileManager.default
        let homeDir = fileManager.homeDirectoryForCurrentUser.path
        
        let allowedDirs = [
            fileManager.urls(for: .documentDirectory, in: .userDomainMask).first?.path,
            fileManager.urls(for: .downloadsDirectory, in: .userDomainMask).first?.path,
            fileManager.urls(for: .desktopDirectory, in: .userDomainMask).first?.path,
            NSTemporaryDirectory()
        ].compactMap { $0 }

        guard let resolvedPath = URL(fileURLWithPath: path).resolvingSymlinksInPath()?.path else {
            return false
        }

        return allowedDirs.contains { dir in
            resolvedPath.hasPrefix(dir + "/") || resolvedPath == dir
        }
    }

    private func extractPDFText(from url: URL) throws -> String {
        #if canImport(PDFKit)
        guard let pdfDocument = PDFDocument(url: url) else {
            throw ToolExecutionError.invalidArgument("Could not open the PDF file.")
        }
        var pages: [String] = []
        for pageIndex in 0..<pdfDocument.pageCount {
            guard let page = pdfDocument.page(at: pageIndex) else { continue }
            if let pageText = page.string {
                pages.append(pageText)
            }
        }
        return pages.joined(separator: "\n")
        #else
        throw ToolExecutionError.notAvailable("PDF reading is not available on this platform.")
        #endif
    }

    private func extractTextFile(from url: URL) throws -> String {
        let text = try String(contentsOf: url, encoding: .utf8)
        return text
    }

    private func extractDocxText(from url: URL) throws -> String {
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fileManager.removeItem(at: tempDir) }
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)

        try fileManager.unzipItem(at: url, to: tempDir)

        let documentXml = tempDir.appendingPathComponent("word/document.xml")
        guard fileManager.fileExists(atPath: documentXml.path) else {
            throw ToolExecutionError.invalidArgument("The DOCX file does not contain a document.xml part.")
        }
        let xmlString = try String(contentsOf: documentXml, encoding: .utf8)
        return stripXmlTags(xmlString)
    }

    /// Extracts text from a CSV file.
    private func extractCsvText(from url: URL) throws -> String {
        let text = try String(contentsOf: url, encoding: .utf8)
        var lines: [String] = []
        for line in text.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if !trimmed.isEmpty {
                // Simple CSV: split by comma and join with spaces
                let cells = trimmed.components(separatedBy: ",")
                    .map { $0.trimmingCharacters(in: .whitespaces) }
                lines.append(cells.joined(separator: " | "))
            }
        }
        return lines.joined(separator: "\n")
    }

    /// Extracts text from an XLSX (Excel) file. XLSX is a ZIP archive containing
    /// worksheet XML files; this reads all sheet XML files and strips XML tags.
    private func extractXlsxText(from url: URL) throws -> String {
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fileManager.removeItem(at: tempDir) }
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)

        try fileManager.unzipItem(at: url, to: tempDir)

        // XLSX worksheets are stored as xl/worksheets/sheetN.xml
        let worksheetsDir = tempDir.appendingPathComponent("xl/worksheets", isDirectory: true)
        guard fileManager.fileExists(atPath: worksheetsDir.path) else {
            throw ToolExecutionError.invalidArgument("The XLSX file does not contain worksheets.")
        }

        let sheetFiles = try fileManager.contentsOfDirectory(at: worksheetsDir, includingPropertiesForKeys: nil)
        var allText: [String] = []

        for sheetFile in sheetFiles where sheetFile.pathExtension.lowercased() == "xml" {
            let xmlString = try String(contentsOf: sheetFile, encoding: .utf8)
            let text = stripXmlTags(xmlString)
            if !text.isEmpty {
                allText.append(text)
            }
        }

        return allText.joined(separator: "\n")
    }

    /// Extracts text from a PPTX (PowerPoint) file. PPTX is a ZIP archive containing
    /// slide XML files; this reads all slide XML files and strips XML tags.
    private func extractPptxText(from url: URL) throws -> String {
        let fileManager = FileManager.default
        let tempDir = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fileManager.removeItem(at: tempDir) }
        try fileManager.createDirectory(at: tempDir, withIntermediateDirectories: true)

        try fileManager.unzipItem(at: url, to: tempDir)

        // PPTX slides are stored as ppt/slides/slideN.xml
        let slidesDir = tempDir.appendingPathComponent("ppt/slides", isDirectory: true)
        guard fileManager.fileExists(atPath: slidesDir.path) else {
            throw ToolExecutionError.invalidArgument("The PPTX file does not contain slides.")
        }

        let slideFiles = try fileManager.contentsOfDirectory(at: slidesDir, includingPropertiesForKeys: nil)
        var allText: [String] = []

        for slideFile in slideFiles where slideFile.pathExtension.lowercased() == "xml" {
            let xmlString = try String(contentsOf: slideFile, encoding: .utf8)
            let text = stripXmlTags(xmlString)
            if !text.isEmpty {
                allText.append(text)
            }
        }

        return allText.joined(separator: "\n")
    }

    private func stripXmlTags(_ xml: String) -> String {
        var result = ""
        var insideTag = false
        for char in xml {
            if char == "<" {
                insideTag = true
            } else if char == ">" {
                insideTag = false
            } else if !insideTag {
                result.append(char)
            }
        }
        return result
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Produces a short deterministic summary without calling the model.
    private func deterministicSummary(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = trimmed.split(separator: " ", omittingEmptySubsequences: true)
        let sentenceCount = min(3, words.count / 20 + 1)
        let sampleWords = words.prefix(min(words.count, sentenceCount * 25))
        let preview = sampleWords.joined(separator: " ")
        if trimmed.count <= 500 {
            return "The document is short (\(trimmed.count) characters). Here is its full text: \(trimmed)"
        }
        return "The document contains approximately \(words.count) words. Opening excerpt: \(preview)..."
    }
}

// MARK: - FileManager zip helper

private extension FileManager {
    func unzipItem(at sourceURL: URL, to destinationURL: URL) throws {
        #if canImport(Zip) || canImport(SSZipArchive)
        throw ToolExecutionError.notAvailable("DOCX unzip helper is not implemented on this platform.")
        #else
        // DOCX is a ZIP archive. Use Process to call `unzip` when available on macOS/Linux.
        // On iOS, this path is not reached unless a zip library is linked.
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        process.arguments = ["-o", sourceURL.path, "-d", destinationURL.path]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            throw ToolExecutionError.executionFailed("Could not unzip the DOCX file.")
        }
        #endif
    }
}
