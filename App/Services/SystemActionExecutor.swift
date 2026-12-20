import Foundation
import SteveCore
import SteveTools
#if os(iOS)
import UIKit
import MessageUI
#elseif os(macOS)
import AppKit
#endif

/// App-side `ActionExecutor` that uses native compose sheets on iOS and the
/// system share service on macOS, with URL-scheme fallbacks.
@MainActor
final class SystemActionExecutor: ActionExecutor {
    #if os(iOS)
    private var composeDelegate: ComposeDelegate?
    #endif

    func openApplication(named name: String) async -> ActionResult {
        await DefaultURLSchemeOpener().openApplication(named: name)
    }

    func openURL(_ url: URL) async -> ActionResult {
        await DefaultURLSchemeOpener().open(url: url)
    }

    func composeEmail(to recipients: [String], subject: String, body: String) async -> ActionResult {
        #if os(iOS)
        guard MFMailComposeViewController.canSendMail() else {
            return await URLSchemeActionExecutor().composeEmail(to: recipients, subject: subject, body: body)
        }
        let controller = MFMailComposeViewController()
        controller.setToRecipients(recipients)
        controller.setSubject(subject)
        if !body.isEmpty {
            controller.setMessageBody(body, isHTML: false)
        }
        let delegate = ComposeDelegate { [weak self] in
            self?.composeDelegate = nil
        }
        controller.mailComposeDelegate = delegate
        composeDelegate = delegate
        guard let presenter = Self.topViewController() else {
            composeDelegate = nil
            return .failure("No window is available to show the email draft.")
        }
        presenter.present(controller, animated: true)
        return .success("Opened an email draft for you to review and send.")
        #elseif os(macOS)
        if let service = NSSharingService(named: .composeEmail) {
            service.recipients = recipients
            service.subject = subject
            let items: [Any] = [body]
            if service.canPerform(withItems: items) {
                service.perform(withItems: items)
                return .success("Opened an email draft for you to review and send.")
            }
        }
        return await URLSchemeActionExecutor().composeEmail(to: recipients, subject: subject, body: body)
        #else
        return await URLSchemeActionExecutor().composeEmail(to: recipients, subject: subject, body: body)
        #endif
    }

    func composeMessage(to recipients: [String], body: String) async -> ActionResult {
        #if os(iOS)
        guard MFMessageComposeViewController.canSendText() else {
            return await URLSchemeActionExecutor().composeMessage(to: recipients, body: body)
        }
        let controller = MFMessageComposeViewController()
        controller.recipients = recipients
        controller.body = body
        let delegate = ComposeDelegate { [weak self] in
            self?.composeDelegate = nil
        }
        controller.messageComposeDelegate = delegate
        composeDelegate = delegate
        guard let presenter = Self.topViewController() else {
            composeDelegate = nil
            return .failure("No window is available to show the message draft.")
        }
        presenter.present(controller, animated: true)
        return .success("Opened a message draft for you to review and send.")
        #else
        // macOS uses the default Messages app through the sms: URL scheme.
        return await URLSchemeActionExecutor().composeMessage(to: recipients, body: body)
        #endif
    }

    #if os(iOS)
    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let windows = scenes.flatMap(\.windows)
        let window = windows.first(where: \.isKeyWindow) ?? windows.first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        return top
    }
    #endif
}

#if os(iOS)
/// Keeps the compose controller delegate alive until the sheet is dismissed.
private final class ComposeDelegate: NSObject, MFMailComposeViewControllerDelegate, MFMessageComposeViewControllerDelegate {
    private let onFinish: @MainActor () -> Void

    init(onFinish: @escaping @MainActor () -> Void) {
        self.onFinish = onFinish
    }

    func mailComposeController(_ controller: MFMailComposeViewController, didFinishWith result: MFMailComposeResult, error: Error?) {
        MainActor.assumeIsolated { [onFinish] in
            controller.dismiss(animated: true)
            onFinish()
        }
    }

    func messageComposeViewController(_ controller: MFMessageComposeViewController, didFinishWith result: MessageComposeResult) {
        MainActor.assumeIsolated { [onFinish] in
            controller.dismiss(animated: true)
            onFinish()
        }
    }
}
#endif
