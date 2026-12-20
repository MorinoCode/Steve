import CoreGraphics
import Foundation
import Testing
import UniformTypeIdentifiers
@testable import SteveCore

@Suite("Share Sheet content loader")
struct SharedContentLoaderTests {
    @MainActor
    private func load(_ providers: [NSItemProvider]) async -> SharedContentLoader.Result {
        let item = NSExtensionItem()
        item.attachments = providers
        return await SharedContentLoader.load(from: [item])
    }

    private func makeJPEGData() -> Data? {
        let width = 24
        let height = 24
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }
        context.setFillColor(CGColor(red: 0.55, green: 0.36, blue: 0.96, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return nil }
        return VisionImageAnalyzer.downscaledJPEGData(from: image, maxDimension: 24, quality: 0.9)
    }

    @Test("Text provider becomes one trimmed text item")
    @MainActor
    func loadsText() async {
        let result = await load([NSItemProvider(object: "  Buy two tickets for Friday  " as NSString)])
        guard case .success(let item) = result else {
            Issue.record("Expected text provider to load")
            return
        }
        #expect(item.kind == .text)
        #expect(item.text == "Buy two tickets for Friday")
        #expect(item.urlString == nil)
        #expect(item.filePath == nil)
        #expect(item.source == "shareSheet")
        #expect(item.summaryPrompt.contains("Buy two tickets for Friday"))
    }

    @Test("URL provider becomes a link item")
    @MainActor
    func loadsURLProvider() async throws {
        let url = try #require(URL(string: "https://example.com/shared-link?ref=share"))
        let result = await load([NSItemProvider(object: url as NSURL)])
        guard case .success(let item) = result else {
            Issue.record("Expected URL provider to load")
            return
        }
        #expect(item.kind == .link)
        #expect(item.urlString == "https://example.com/shared-link?ref=share")
        #expect(item.text == nil)
        #expect(item.source == "shareSheet")
        #expect(item.summaryPrompt.contains("https://example.com/shared-link?ref=share"))
    }

    @Test("A text attachment that is only an http link becomes a link item")
    @MainActor
    func linkInTextBecomesLink() async {
        let result = await load([NSItemProvider(object: " https://apple.com/news " as NSString)])
        guard case .success(let item) = result else {
            Issue.record("Expected link text to load")
            return
        }
        #expect(item.kind == .link)
        #expect(item.urlString == "https://apple.com/news")

        let prose = await load([NSItemProvider(object: "Read https://apple.com/news later" as NSString)])
        guard case .success(let proseItem) = prose else {
            Issue.record("Expected prose text to load")
            return
        }
        #expect(proseItem.kind == .text)
        #expect(proseItem.text == "Read https://apple.com/news later")
    }

    @Test("Image provider is stored as a JPEG in the shared ingest folder")
    @MainActor
    func loadsImage() async throws {
        let jpeg = try #require(makeJPEGData())
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: UTType.jpeg.identifier, visibility: .all) { completion in
            completion(jpeg, nil)
            return nil
        }
        let result = await load([provider])
        guard case .success(let item) = result else {
            Issue.record("Expected image provider to load")
            return
        }
        defer {
            if let path = item.filePath {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
        #expect(item.kind == .image)
        #expect(item.text == nil)
        #expect(item.urlString == nil)
        #expect(item.source == "shareSheet")
        let path = try #require(item.filePath)
        #expect(path.hasSuffix(".jpg"))
        let data = try Data(contentsOf: URL(fileURLWithPath: path))
        #expect(data.count > 2)
        #expect(data.prefix(2) == Data([0xFF, 0xD8]))
        let analysis = try VisionImageAnalyzer().analyze(data: data)
        #expect(analysis.pixelWidth > 0)
        #expect(analysis.pixelHeight > 0)
        #expect(!item.summaryPrompt.isEmpty)
    }

    @Test("Image wins when an item carries both text and an image")
    @MainActor
    func imageHasPriority() async throws {
        let jpeg = try #require(makeJPEGData())
        let imageProvider = NSItemProvider()
        imageProvider.registerDataRepresentation(forTypeIdentifier: UTType.jpeg.identifier, visibility: .all) { completion in
            completion(jpeg, nil)
            return nil
        }
        let result = await load([
            NSItemProvider(object: "Caption text" as NSString),
            imageProvider,
        ])
        guard case .success(let item) = result else {
            Issue.record("Expected mixed item to load as an image")
            return
        }
        defer {
            if let path = item.filePath {
                try? FileManager.default.removeItem(atPath: path)
            }
        }
        #expect(item.kind == .image)
        #expect(item.text == nil)
    }

    @Test("Empty or unsupported input returns a clear failure")
    @MainActor
    func rejectsUnsupportedInput() async {
        if case .success = await load([]) {
            Issue.record("Empty share should fail")
        } else if case .failure(let failure) = await load([]) {
            #expect(failure.message.contains("did not share any text, link, or image"))
        }

        let emptyText = NSItemProvider(object: "   \n  " as NSString)
        if case .success = await load([emptyText]) {
            Issue.record("Whitespace-only text should fail")
        } else if case .failure(let failure) = await load([emptyText]) {
            #expect(failure.message.contains("no text, link, or image"))
        }
    }
}
