import Foundation
import Observation
import SteveCore

/// Holds the approval prompt that the assistant UI shows for a model-requested
/// action. Approval is fail-closed: only an explicit Allow returns `true`.
/// A cancellation or no answer before the timeout returns `false`.
@MainActor
@Observable
final class ActionApprovalCenter {
    private(set) var pending: ToolApprovalRequest?

    @ObservationIgnored private var continuation: CheckedContinuation<Bool, Never>?
    @ObservationIgnored private var timeoutTask: Task<Void, Never>?
    @ObservationIgnored private let timeout: Duration

    init(timeout: Duration = .seconds(30)) {
        self.timeout = timeout
    }

    /// Shows the request and waits for the user's answer.
    func request(_ request: ToolApprovalRequest) async -> Bool {
        // Only one prompt is visible at a time. Deny an older unanswered one.
        resolve(false)
        return await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
                self.continuation = continuation
                self.pending = request
                let timeout = self.timeout
                self.timeoutTask = Task { [weak self] in
                    try? await Task.sleep(for: timeout)
                    guard !Task.isCancelled else { return }
                    self?.resolve(false)
                }
            }
        } onCancel: { [weak self] in
            let requestID = request.id
            Task { @MainActor in
                self?.resolve(false, for: requestID)
            }
        }
    }

    /// Answers the visible prompt. Passing an id ignores the answer when the
    /// prompt has already changed.
    func resolve(_ approved: Bool, for requestID: String? = nil) {
        if let requestID, pending?.id != requestID {
            return
        }
        timeoutTask?.cancel()
        timeoutTask = nil
        pending = nil
        let waiting = continuation
        continuation = nil
        waiting?.resume(returning: approved)
    }

    /// Denies an unanswered prompt, for example when the user starts a new request.
    func denyPending() {
        resolve(false)
    }
}
