import Foundation
import SteveCore

/// Extra context for a conversation turn that came from an image. The image
/// bytes stay on device; only the local OCR text and labels are placed in the
/// prompt.
public struct VisionRequestContext: Sendable, Equatable {
    public let analysis: VisionAnalysis
    public let mode: VisionAnalysisMode
    public let question: String?
    public let targetLanguage: String?
    public let localReply: String?
    public let preferredLanguage: ConversationLanguage?

    public init(
        analysis: VisionAnalysis,
        mode: VisionAnalysisMode,
        question: String? = nil,
        targetLanguage: String? = nil,
        localReply: String? = nil,
        preferredLanguage: ConversationLanguage? = nil
    ) {
        self.analysis = analysis
        self.mode = mode
        self.question = question
        self.targetLanguage = targetLanguage
        self.localReply = localReply
        self.preferredLanguage = preferredLanguage
    }
}
