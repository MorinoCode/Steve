#if os(iOS)
import SwiftUI
import Vision
import SteveCore

/// iOS-only document scanner using VNDocumentCameraViewController.
/// Captures a document image, runs on-device OCR via VisionImageAnalyzer,
/// and returns the extracted text to the assistant.
public struct DocumentCameraView: UIViewControllerRepresentable {
    public let onComplete: (String) -> Void
    public let onCancel: () -> Void

    public init(onComplete: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
        self.onComplete = onComplete
        self.onCancel = onCancel
    }

    public func makeUIViewController(context: Context) -> VNDocumentCameraViewController {
        let viewController = VNDocumentCameraViewController()
        viewController.delegate = context.coordinator
        return viewController
    }

    public func updateUIViewController(_ uiViewController: VNDocumentCameraViewController, context: Context) {}

    public func makeCoordinator() -> Coordinator {
        Coordinator(onComplete: onComplete, onCancel: onCancel)
    }

    public final class Coordinator: NSObject, VNDocumentCameraViewControllerDelegate {
        private let onComplete: (String) -> Void
        private let onCancel: () -> Void

        init(onComplete: @escaping (String) -> Void, onCancel: @escaping () -> Void) {
            self.onComplete = onComplete
            self.onCancel = onCancel
        }

        public func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFinishWith scan: VNDocumentCameraViewController.Scan) {
            controller.dismiss(animated: true)
            let image = scan.images[0]
            analyzeImage(image)
        }

        public func documentCameraViewControllerDidCancel(_ controller: VNDocumentCameraViewController) {
            controller.dismiss(animated: true)
            onCancel()
        }

        public func documentCameraViewController(_ controller: VNDocumentCameraViewController, didFailWithError error: Error) {
            controller.dismiss(animated: true)
            onComplete("Document scan failed: \(error.localizedDescription)")
        }

        private func analyzeImage(_ image: UIImage) {
            guard let cgImage = image.cgImage else {
                onComplete("Could not process the scanned image.")
                return
            }

            let request = VNRecognizeTextRequest { request, error in
                if let error = error {
                    DispatchQueue.main.async {
                        self.onComplete("OCR failed: \(error.localizedDescription)")
                    }
                    return
                }

                guard let observations = request.results as? [VNRecognizedTextObservation] else {
                    DispatchQueue.main.async {
                        self.onComplete("No text found in the scanned document.")
                    }
                    return
                }

                let recognizedText = observations.compactMap { observation in
                    observation.topCandidates(1).first?.string
                }.joined(separator: "\n")

                DispatchQueue.main.async {
                    if recognizedText.isEmpty {
                        self.onComplete("No text found in the scanned document.")
                    } else {
                        self.onComplete(recognizedText)
                    }
                }
            }

            request.recognitionLevel = .accurate
            request.usesLanguageCorrection = true
            if #available(iOS 13.0, *) {
                request.automaticallyDetectsLanguage = true
            }

            let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
            do {
                try handler.perform([request])
            } catch {
                DispatchQueue.main.async {
                    self.onComplete("OCR processing failed: \(error.localizedDescription)")
                }
            }
        }
    }
}
#endif