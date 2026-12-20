import SwiftUI
import UIKit
import SteveCore

/// iOS Share Sheet extension. It loads shared text, links, or images, stores the
/// content in the shared App Group queue, and asks the user to send it to Steve.
/// The main app consumes the queue when it becomes active.
@MainActor
final class ShareViewController: UIViewController {
    private let model = ShareViewModel()
    private var hostingController: UIHostingController<ShareView>?

    override func viewDidLoad() {
        super.viewDidLoad()
        let root = ShareView(
            model: model,
            onSend: { [weak self] in self?.sendToSteve() },
            onCancel: { [weak self] in self?.cancel() }
        )
        let hosting = UIHostingController(rootView: root)
        hosting.view.backgroundColor = .clear
        addChild(hosting)
        hosting.view.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hosting.view)
        NSLayoutConstraint.activate([
            hosting.view.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            hosting.view.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hosting.view.topAnchor.constraint(equalTo: view.topAnchor),
            hosting.view.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        hosting.didMove(toParent: self)
        hostingController = hosting

        let context = extensionContext
        Task { [weak model] in
            guard let model else { return }
            let result = await SharedContentLoader.load(from: context)
            model.apply(result)
        }
    }

    private func sendToSteve() {
        guard let item = model.item else { return }
        SteveSharedStorage.enqueueIngest(item)
        // iOS does not let a Share extension open its containing app:
        // `NSExtensionContext.open` is only honored for Today widgets, and
        // responder-chain workarounds are rejected by App Review. Queue the
        // item and let the user open Steve, who consumes it on activation.
        extensionContext?.completeRequest(returningItems: nil)
    }

    private func cancel() {
        extensionContext?.cancelRequest(withError: NSError(domain: "com.steve.assistant.share", code: NSUserCancelledError))
    }
}

/// Observable state for the share sheet UI.
@MainActor
@Observable
final class ShareViewModel {
    var isLoading = true
    var item: SharedIngestItem?
    var previewTitle = "Preparing…"
    var previewText = ""
    var kindLabel = ""
    var errorMessage: String?

    var canSend: Bool {
        !isLoading && item != nil
    }

    func apply(_ result: SharedContentLoader.Result) {
        isLoading = false
        switch result {
        case .success(let loaded):
            item = loaded
            switch loaded.kind {
            case .text:
                kindLabel = "Text"
                previewTitle = "Text"
                previewText = String((loaded.text ?? "").prefix(600))
            case .link:
                kindLabel = "Link"
                previewTitle = "Link"
                previewText = loaded.urlString ?? ""
            case .image:
                kindLabel = "Image"
                previewTitle = "Image"
                previewText = "Steve will look at this image on your device."
            }
        case .failure(let failure):
            errorMessage = failure.message
            previewTitle = "Nothing to send"
            previewText = failure.message
        }
    }
}

/// Small dark share sheet that matches Steve's style.
struct ShareView: View {
    @Bindable var model: ShareViewModel
    let onSend: () -> Void
    let onCancel: () -> Void

    private let background = Color(red: 0.055, green: 0.06, blue: 0.11)
    private let panel = Color(red: 0.10, green: 0.11, blue: 0.18)
    private let accent = Color(red: 0.55, green: 0.36, blue: 0.96)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles")
                    .foregroundStyle(accent)
                Text("Send to Steve")
                    .font(.headline)
                    .foregroundStyle(.white)
                Spacer()
                if !model.kindLabel.isEmpty {
                    Text(model.kindLabel)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(panel))
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(model.previewTitle)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
                if model.isLoading {
                    ProgressView()
                        .tint(.white)
                } else {
                    Text(model.previewText)
                        .font(.footnote)
                        .foregroundStyle(Color.white.opacity(0.72))
                        .lineLimit(8)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(panel))
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.08), lineWidth: 1)
            )

            if let error = model.errorMessage, model.item == nil {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(Color.red.opacity(0.9))
                    .fixedSize(horizontal: false, vertical: true)
            }

            Text("Tap Send, then open Steve to finish.")
                .font(.caption)
                .foregroundStyle(Color.white.opacity(0.6))

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                Button("Cancel", action: onCancel)
                    .buttonStyle(.bordered)
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("share.cancel")
                Button("Send to Steve", action: onSend)
                    .buttonStyle(.borderedProminent)
                    .tint(accent)
                    .disabled(!model.canSend)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("share.send")
            }
        }
        .padding(20)
        .frame(maxWidth: 420)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(background.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }
}
