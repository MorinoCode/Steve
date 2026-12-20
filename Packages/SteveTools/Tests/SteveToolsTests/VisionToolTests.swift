import CoreGraphics
import CoreText
import Foundation
import Testing
import SteveCore
@testable import SteveTools

@Suite("VisionTool")
struct VisionToolTests {
    @Test("VisionTool fails honestly when no image or bad input is given")
    func inputFailures() async throws {
        let tool = VisionTool()

        let missing = try await tool.execute(arguments: ["action": .string("analyze_image")])
        #expect(missing.isError)
        #expect(missing.content.contains("image path or base64"))

        let unknownAction = try await tool.execute(arguments: ["action": .string("watch")])
        #expect(unknownAction.isError)
        #expect(unknownAction.content.contains("Unknown vision action"))

        let badMode = try await tool.execute(arguments: [
            "action": .string("analyze_image"),
            "mode": .string("dream"),
            "image_base64": .string("AAAA"),
        ])
        #expect(badMode.isError)
        #expect(badMode.content.contains("Unknown vision mode"))

        let invalidBase64 = try await tool.execute(arguments: [
            "action": .string("analyze_image"),
            "image_base64": .string("not-base64!!!"),
        ])
        #expect(invalidBase64.isError)
        #expect(invalidBase64.content.contains("base64 image data is not valid"))
        #expect(invalidBase64.metadata.isEmpty)

        let missingFile = try await tool.execute(arguments: [
            "action": .string("analyze_image"),
            "image_path": .string("/tmp/steve-no-such-image-12345.png"),
        ])
        #expect(missingFile.isError)
        #expect(missingFile.content.contains("couldn't find an image"))

        let empty = try await tool.execute(arguments: [
            "action": .string("analyze_image"),
            "image_base64": .string("   "),
        ])
        #expect(empty.isError)
        #expect(empty.content.contains("empty"))

        let badDataUri = try await tool.execute(arguments: [
            "action": .string("analyze_image"),
            "image_base64": .string("data:image/png,notbase64"),
        ])
        #expect(badDataUri.isError)
        #expect(badDataUri.content.contains("not valid"))

        let badImage = try await tool.execute(arguments: [
            "action": .string("analyze_image"),
            "image_base64": .string(Data("hello".utf8).base64EncodedString()),
        ])
        #expect(badImage.isError)
        #expect(badImage.content.contains("could not be read") || badImage.content.contains("format is not supported"))
    }

    @Test("VisionTool analyzes base64 and data-URI images and returns compact metadata")
    func analyzesGeneratedImage() async throws {
        let image = try #require(TestVisionImage.image(text: "TOTAL 42", width: 700, height: 240))
        let jpeg = try #require(VisionImageAnalyzer.downscaledJPEGData(from: image, maxDimension: 700, quality: 0.9))
        let base64 = jpeg.base64EncodedString()
        let tool = VisionTool()

        let raw = try await tool.execute(arguments: [
            "action": .string("analyze_image"),
            "image_base64": .string(base64),
            "mode": .string("summarize"),
        ])
        #expect(!raw.isError)
        #expect(raw.metadata["width"] == "700")
        #expect(raw.metadata["height"] == "240")
        #expect(raw.metadata["mode"] == "summarize")
        #expect(raw.metadata["hasText"] == "true" || raw.metadata["hasText"] == "false")
        #expect(raw.metadata["labels"] != nil)
        #expect(raw.metadata["summary"] != nil)
        #expect(raw.metadata["prompt"]?.contains("Summarize") == true)

        let dataURI = "data:image/jpeg;base64," + base64
        let uri = try await tool.execute(arguments: [
            "action": .string("analyze_image"),
            "image_base64": .string(dataURI),
            "question": .string("What does it say?"),
        ])
        #expect(!uri.isError)
        #expect(uri.metadata["mode"] == "ask")
        #expect(uri.metadata["question"] == "What does it say?")
        #expect(uri.metadata["prompt"]?.contains("Question about the image") == true)
        #expect(uri.content.contains("Local summary:"))

        let translate = try await tool.execute(arguments: [
            "action": .string("analyze_image"),
            "image_path": .string(""),
            "image_base64": .string(base64),
            "mode": .string("translate"),
            "target_language": .string("Persian"),
        ])
        #expect(!translate.isError)
        #expect(translate.metadata["targetLanguage"] == "Persian")
        #expect(translate.metadata["prompt"]?.contains("Translate the readable text above into Persian") == true)
        // Translation must never invent a translation locally.
        if translate.metadata["hasText"] == "true" {
            #expect(translate.metadata["localReply"]?.contains("need a translation engine") == true)
        }
    }

    @Test("VisionTool reads a temporary image file when available")
    func analyzesTemporaryFile() async throws {
        let image = try #require(TestVisionImage.image(text: "STEVE", width: 520, height: 220))
        let data = try #require(VisionImageAnalyzer.downscaledJPEGData(from: image, maxDimension: 520, quality: 0.85))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("steve-vision-\(UUID().uuidString).jpg")
        try data.write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }

        let output = try await VisionTool().execute(arguments: [
            "action": .string("analyze_image"),
            "image_path": .string(url.path),
            "mode": .string("explain"),
        ])
        #expect(!output.isError)
        #expect(output.metadata["width"] == "520")
        #expect(output.metadata["height"] == "220")
        #expect(output.metadata["mode"] == "explain")
        #expect(output.content.contains("Image: 520x220 pixels."))
        #expect(output.content.count <= 5000)
    }
}

private enum TestVisionImage {
    static func image(text: String, width: Int, height: Int) -> CGImage? {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, CGFloat(height) * 0.4, nil)
        let attributes: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(red: 0, green: 0, blue: 0, alpha: 1),
        ]
        let attributed = NSAttributedString(string: text, attributes: attributes)
        let line = CTLineCreateWithAttributedString(attributed)
        let bounds = CTLineGetBoundsWithOptions(line, [])
        context.textPosition = CGPoint(
            x: (CGFloat(width) - bounds.width) / 2 - bounds.minX,
            y: (CGFloat(height) - bounds.height) / 2 - bounds.minY
        )
        CTLineDraw(line, context)
        return context.makeImage()
    }
}
