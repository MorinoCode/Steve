import CoreGraphics
import CoreText
import Foundation
import Testing
import SteveCore

@Suite("Vision mode: analysis, prompts, and local helpers")
struct VisionModeTests {
    @Test("Label filtering removes weak, empty, and duplicate labels and sorts by confidence")
    func labelFiltering() {
        let labels = [
            VisionLabel(identifier: "coffee_cup", confidence: 0.4),
            VisionLabel(identifier: "coffee-cup", confidence: 0.82),
            VisionLabel(identifier: "weak_label", confidence: 0.1),
            VisionLabel(identifier: "   ", confidence: 0.9),
            VisionLabel(identifier: "document", confidence: 0.55),
            VisionLabel(identifier: "bad_nan", confidence: .nan),
        ]
        let filtered = VisionImageAnalyzer.filterLabels(labels, minimumConfidence: 0.25, limit: 5)
        #expect(filtered.map(\.identifier) == ["coffee-cup", "document"])
        #expect(filtered.first?.confidence == 0.82)
        #expect(filtered.first?.displayName == "coffee cup")
        #expect(VisionImageAnalyzer.filterLabels(labels, minimumConfidence: 0.3).count == 2)
        #expect(VisionImageAnalyzer.filterLabels(labels, limit: 0).isEmpty)
    }

    @Test("Language detection recognizes Persian and English OCR text")
    func languageDetection() {
        #expect(VisionAnalysisHelpers.detectLanguage(in: "سلام، این یک کارت است") == "fa")
        #expect(VisionAnalysisHelpers.detectLanguage(in: "Meeting at 4:30 PM") == "en")
        #expect(VisionAnalysisHelpers.detectLanguage(in: "12345 !!!") == nil)
        #expect(VisionAnalysisHelpers.detectLanguage(in: "") == nil)
        #expect(VisionAnalysisHelpers.detectLanguage(in: "Total: ۴۵۰ تومان") == "fa")
    }

    @Test("Summary uses only readable text and labels and handles empty images")
    func summaries() {
        let withBoth = VisionAnalysis(
            recognizedText: "Boarding pass\nGate 12",
            labels: [VisionLabel(identifier: "document", confidence: 0.8)],
            pixelWidth: 800,
            pixelHeight: 600,
            detectedLanguage: "en"
        )
        let bothSummary = VisionAnalysisHelpers.makeSummary(for: withBoth)
        #expect(bothSummary.contains("Boarding pass Gate 12"))
        #expect(bothSummary.contains("document"))

        let labelsOnly = VisionAnalysis(
            labels: [VisionLabel(identifier: "coffee_cup", confidence: 0.7)]
        )
        #expect(VisionAnalysisHelpers.makeSummary(for: labelsOnly).contains("coffee cup"))
        #expect(VisionAnalysisHelpers.makeSummary(for: VisionAnalysis()).contains("No readable text"))

        let emptySummary = VisionAnalysisHelpers.makeSummary(for: withBoth)
        #expect(emptySummary == "Readable text: Boarding pass Gate 12 Likely content: document.")
        #expect(VisionAnalysisHelpers.compact("  one   two\nthree  ", limit: 7) == "one two…")
        #expect(withBoth.hasText)
        #expect(!withBoth.isEmpty)
        #expect(VisionAnalysis().isEmpty)
        #expect(withBoth.labelText == "document")
    }

    @Test("Prompt builder carries mode, OCR text, labels, question, and target language")
    func promptBuilder() {
        let analysis = VisionAnalysis(
            recognizedText: "Hello world",
            textLines: ["Hello world"],
            labels: [VisionLabel(identifier: "document", confidence: 0.8)],
            pixelWidth: 640,
            pixelHeight: 480,
            detectedLanguage: "en",
            summary: "Readable text: Hello world"
        )
        let explain = VisionPromptBuilder.prompt(for: analysis, mode: .explain)
        #expect(explain.contains("Explain what this image shows"))
        #expect(explain.contains("Hello world"))
        #expect(explain.contains("document"))
        #expect(explain.contains("640x480"))
        #expect(explain.contains("Detected text language: English"))

        let translate = VisionPromptBuilder.prompt(
            for: analysis,
            mode: .translate,
            targetLanguage: "Persian"
        )
        #expect(translate.contains("Translate the readable text above into Persian"))
        #expect(translate.contains("Hello world"))

        let ask = VisionPromptBuilder.prompt(
            for: analysis,
            mode: .ask,
            question: "What is the total?"
        )
        #expect(ask.contains("Question about the image: What is the total?"))
        #expect(VisionPromptBuilder.systemPrompt(for: .ask).contains("Do not invent"))

        let empty = VisionAnalysis(pixelWidth: 100, pixelHeight: 100)
        let emptyPrompt = VisionPromptBuilder.prompt(for: empty, mode: .summarize)
        #expect(emptyPrompt.contains("No readable text was found"))
        #expect(emptyPrompt.contains("Visual labels: none"))
    }

    @Test("Deterministic replies stay honest and translation never invents text")
    func deterministicReplies() {
        let analysis = VisionAnalysis(
            recognizedText: "Total: 42 USD",
            labels: [VisionLabel(identifier: "document", confidence: 0.8)],
            pixelWidth: 500,
            pixelHeight: 500,
            detectedLanguage: "en",
            summary: "Readable text: Total: 42 USD"
        )
        let summary = VisionPromptBuilder.deterministicReply(for: analysis, mode: .summarize)
        #expect(summary == "Readable text: Total: 42 USD")
        let explain = VisionPromptBuilder.deterministicReply(for: analysis, mode: .explain)
        #expect(explain?.contains("Total: 42 USD") == true)
        #expect(explain?.contains("document") == true)

        let noTranslator = VisionPromptBuilder.deterministicReply(
            for: analysis,
            mode: .translate,
            targetLanguage: "Persian"
        )
        #expect(noTranslator?.contains("need a translation engine") == true)
        #expect(noTranslator?.contains("Total: 42 USD") == true)
        #expect(noTranslator?.contains("ترجمه") != true)

        let withTranslator = VisionPromptBuilder.deterministicReply(
            for: analysis,
            mode: .translate,
            targetLanguage: "Persian",
            translator: { text, language in
                text == "Total: 42 USD" && language == "Persian" ? "مجموع: ۴۲ دلار" : nil
            }
        )
        #expect(withTranslator == "مجموع: ۴۲ دلار")

        let readReply = VisionPromptBuilder.deterministicReply(
            for: analysis,
            mode: .ask,
            question: "What does it say?"
        )
        #expect(readReply?.contains("Total: 42 USD") == true)
        #expect(VisionPromptBuilder.deterministicReply(for: analysis, mode: .ask, question: "What color is the car?") == nil)

        let emptyTranslate = VisionPromptBuilder.deterministicReply(
            for: VisionAnalysis(),
            mode: .translate
        )
        #expect(emptyTranslate?.contains("couldn't find any readable text") == true)

        let emptyAsk = VisionPromptBuilder.deterministicReply(
            for: VisionAnalysis(summary: "Nothing here"),
            mode: .ask
        )
        #expect(emptyAsk == "Nothing here")
    }

    @Test("Scene details combine faces, animals, and barcodes in summaries and prompts")
    func sceneDetails() {
        let labels = [VisionLabel(identifier: "person", confidence: 0.8)]
        let animals = [VisionLabel(identifier: "dog", confidence: 0.9)]
        let scene = VisionAnalysisHelpers.makeSceneDescription(
            labels: labels,
            animals: animals,
            faceCount: 2,
            barcodePayloads: ["https://example.com"]
        )
        #expect(scene.contains("person"))
        #expect(scene.contains("2 faces"))
        #expect(scene.contains("dog"))
        #expect(scene.contains("QR or barcode"))
        #expect(VisionAnalysisHelpers.sceneExtras(animals: animals, faceCount: 1, barcodePayloads: []).contains("1 face, dog"))
        #expect(VisionAnalysisHelpers.sceneDescriptionIsEmpty(labels: [], animals: [], faceCount: 0, barcodePayloads: []))

        let analysis = VisionAnalysis(
            labels: labels,
            animals: animals,
            faceCount: 2,
            barcodePayloads: ["https://example.com"],
            sceneDescription: scene
        )
        #expect(!analysis.isEmpty)
        #expect(analysis.hasSceneDetails)
        #expect(analysis.animalText == "dog")
        let summary = VisionAnalysisHelpers.makeSummary(for: analysis)
        #expect(summary.contains("Detected: 2 faces, dog, a QR or barcode."))
        let prompt = VisionPromptBuilder.prompt(for: analysis, mode: .explain)
        #expect(prompt.contains("Scene details: 2 faces, dog, a QR or barcode."))
        #expect(prompt.contains("Scannable code payloads: https://example.com."))
        #expect(VisionPromptBuilder.deterministicReply(for: analysis, mode: .ask, question: "How many people are there?") == "I can see 2 faces in the image.")
        #expect(VisionPromptBuilder.deterministicReply(for: analysis, mode: .ask, question: "Is there a dog?") == "I can see: dog.")
        #expect(VisionPromptBuilder.deterministicReply(for: analysis, mode: .explain)?.contains("dog") == true)

        let codeOnly = VisionAnalysis(barcodePayloads: ["PAYLOAD-123"], sceneDescription: "Scene: a QR or barcode.")
        #expect(VisionAnalysisHelpers.makeSummary(for: codeOnly) == "No readable text was found. Detected: a QR or barcode.")
        #expect(VisionPromptBuilder.deterministicReply(for: codeOnly, mode: .explain)?.contains("PAYLOAD-123") == true)
    }

    @Test("Analyzer rejects empty, invalid, and oversized image data safely")
    func safeDecodeFailures() {
        let analyzer = VisionImageAnalyzer()
        #expect(throws: VisionAnalysisError.emptyImageData) {
            _ = try analyzer.analyze(data: Data())
        }
        #expect(throws: VisionAnalysisError.invalidImageData) {
            _ = try analyzer.analyze(data: Data("not an image".utf8))
        }
        let oversized = Data(count: VisionImageAnalyzer.maximumInputBytes + 1)
        #expect(throws: VisionAnalysisError.imageTooLarge) {
            _ = try analyzer.analyze(data: oversized)
        }
        #expect(VisionImageAnalyzer.downscaledJPEGData(from: Data()) == nil)
        #expect(VisionImageAnalyzer.downscaledJPEGData(from: Data("not an image".utf8)) == nil)
    }

    @Test("JPEG downscale helper returns a valid smaller JPEG from generated image data")
    func downscaleHelper() throws {
        let image = try #require(TestImageRenderer.image(text: "HELLO", width: 640, height: 360))
        let sourceData = try #require(VisionImageAnalyzer.downscaledJPEGData(from: image, maxDimension: 640, quality: 0.9))
        #expect(sourceData.count > 100)
        let smaller = try #require(VisionImageAnalyzer.downscaledJPEGData(from: sourceData, maxDimension: 200, quality: 0.7))
        #expect(smaller.count < sourceData.count)
        let analysis = try VisionImageAnalyzer().analyze(data: smaller)
        #expect(analysis.pixelWidth == 200)
        #expect(analysis.pixelHeight <= 120)
        #expect(analysis.pixelHeight > 0)
    }

    @Test("Vision OCR reads large synthetic text when available on this host")
    func ocrSyntheticImage() throws {
        let image = try #require(TestImageRenderer.image(text: "HELLO STEVE", width: 900, height: 260))
        let lines = VisionImageAnalyzer.recognizeTextLines(in: image)
        // Vision OCR is host-provided; assert the call is safe and, when it
        // returns text, that it matches what was drawn.
        if let joined = lines.first {
            #expect(joined.uppercased().contains("HELLO") || joined.uppercased().contains("STEVE"))
        } else {
            #expect(lines.isEmpty)
        }
    }
}

private enum TestImageRenderer {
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
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, CGFloat(height) * 0.42, nil)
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
