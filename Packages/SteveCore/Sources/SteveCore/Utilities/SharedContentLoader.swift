import Foundation
import UniformTypeIdentifiers

/// Loads the first supported attachment from a Share Sheet extension context
/// (or a list of extension items) and turns it into one `SharedIngestItem` for
/// the shared queue.
public enum SharedContentLoader {
    public typealias Result = Swift.Result<SharedIngestItem, SharedContentFailure>

    public struct SharedContentFailure: Error {
        public let message: String
    }

    /// Loads supported content from an extension context's input items.
    @MainActor
    public static func load(from context: NSExtensionContext?) async -> Result {
        let items = (context?.inputItems as? [NSExtensionItem]) ?? []
        return await load(from: items)
    }

    /// Loads supported content from extension items. Exposed for tests that
    /// build `NSItemProvider` fixtures without a running host app.
    @MainActor
    static func load(from items: [NSExtensionItem]) async -> Result {
        var providers: [NSItemProvider] = []
        for item in items {
            providers.append(contentsOf: item.attachments ?? [])
        }
        guard !providers.isEmpty else {
            return .failure(SharedContentFailure(message: "This app did not share any text, link, or image."))
        }

        // 1. Image: store a downscaled JPEG in the shared container.
        if let imageProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.image.identifier) }) {
            if let data = await loadData(from: imageProvider, typeIdentifier: UTType.image.identifier) {
                let jpeg = VisionImageAnalyzer.downscaledJPEGData(from: data, maxDimension: 1600, quality: 0.8) ?? data
                if let path = SteveSharedStorage.storeSharedImageData(jpeg, fileName: "shared-image", fileExtension: "jpg") {
                    return .success(SharedIngestItem(kind: .image, filePath: path, source: "shareSheet"))
                }
            }
            return .failure(SharedContentFailure(message: "Steve could not read the shared image. Try a smaller image."))
        }

        // 2. Text: join all text attachments.
        var texts: [String] = []
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.text.identifier) {
            if let data = await loadData(from: provider, typeIdentifier: UTType.text.identifier),
               let text = decodeText(data) {
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    texts.append(trimmed)
                }
            }
        }
        if !texts.isEmpty {
            let joined = String(texts.joined(separator: "\n\n").prefix(8000))
            let trimmed = joined.trimmingCharacters(in: .whitespacesAndNewlines)
            if let url = webURL(from: trimmed) {
                return .success(SharedIngestItem(kind: .link, urlString: url, source: "shareSheet"))
            }
            return .success(SharedIngestItem(kind: .text, text: trimmed, source: "shareSheet"))
        }

        // 3. Link: a web URL shared by Safari or another app.
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
            if let data = await loadData(from: provider, typeIdentifier: UTType.url.identifier),
               let raw = decodeText(data)?.trimmingCharacters(in: .whitespacesAndNewlines),
               let url = webURL(from: raw) {
                return .success(SharedIngestItem(kind: .link, urlString: url, source: "shareSheet"))
            }
        }
        if let urlProvider = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.url.identifier) }) {
            if let data = await loadData(from: urlProvider, typeIdentifier: UTType.url.identifier),
               let raw = decodeText(data)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !raw.isEmpty {
                return .success(SharedIngestItem(kind: .text, text: String(raw.prefix(8000)), source: "shareSheet"))
            }
        }
        return .failure(SharedContentFailure(message: "This item has no text, link, or image that Steve can use."))
    }

    /// Loads raw attachment bytes. The completion runs on a background queue and
    /// resumes the awaited continuation with immutable `Data`.
    @MainActor
    private static func loadData(from provider: NSItemProvider, typeIdentifier: String) async -> Data? {
        await withCheckedContinuation { (continuation: CheckedContinuation<Data?, Never>) in
            provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
                continuation.resume(returning: data)
            }
        }
    }

    private static func decodeText(_ data: Data) -> String? {
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        if let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) {
            if let text = plist as? String {
                return text
            }
            if let url = plist as? URL {
                return url.absoluteString
            }
            if let url = plist as? NSURL {
                return url.absoluteString
            }
        }
        return nil
    }

    /// Returns the URL when the entire string is one http(s) link.
    private static func webURL(from raw: String) -> String? {
        guard raw.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              url.host != nil else {
            return nil
        }
        return raw
    }
}
