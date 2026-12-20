import Foundation
import Testing
import SteveCore
import SteveTools
@testable import SteveAI

@Suite("Computer use approval policy")
struct ComputerUseApprovalPolicyTests {
    private func call(_ action: String, extra: [String: SendableValue] = [:]) -> ToolCall {
        var arguments = extra
        arguments["action"] = .string(action)
        return ToolCall(name: "computer_use", arguments: arguments)
    }

    @Test("Per-action approval stays the default when no session is active")
    func defaultBehaviorUnchanged() {
        let policy = ToolApprovalPolicy(asksBeforeActions: true, computerUseJournal: nil)
        let click = call("click", extra: ["x": .number(120), "y": .number(240)])
        let request = policy.approvalRequest(for: click)
        #expect(request?.title == "Click on screen")
        #expect(request?.details.contains { $0.label == "Position" && $0.value == "x=120, y=240" } == true)
        #expect(policy.approvalRequest(for: call("read_screen")) == nil)
        #expect(policy.approvalRequest(for: call("describe_screen")) == nil)
        #expect(policy.approvalRequest(for: call("history")) == nil)
        #expect(policy.approvalRequest(for: call("wait")) == nil)
    }

    @Test("Active session skips approval only for changing computer-use actions")
    func activeSessionScope() {
        let session = ComputerUseSession()
        let journal = ComputerUseJournal()
        let policy = ToolApprovalPolicy(
            asksBeforeActions: true,
            computerUseSession: session,
            computerUseJournal: journal
        )
        session.start(duration: 300)

        #expect(policy.approvalRequest(for: call("click", extra: ["x": .number(10), "y": .number(20)])) == nil)
        #expect(policy.approvalRequest(for: call("double_click", extra: ["x": .number(10), "y": .number(20)])) == nil)
        #expect(policy.approvalRequest(for: call("type", extra: ["text": .string("hello")])) == nil)
        #expect(policy.approvalRequest(for: call("key", extra: ["key": .string("cmd+l")])) == nil)
        #expect(policy.approvalRequest(for: call("scroll", extra: ["amount": .number(-300)])) == nil)
        #expect(policy.approvalRequest(for: call("read_screen")) == nil)

        // The session never unlocks other side-effect tools.
        let event = ToolCall(
            name: "calendar",
            arguments: [
                "action": .string("create_event"),
                "title": .string("Dentist"),
                "start": .string("2026-12-18 10:00"),
            ]
        )
        #expect(policy.approvalRequest(for: event)?.title == "Create calendar event")

        session.stop()
        let clickRequest = policy.approvalRequest(for: call("click", extra: ["x": .number(10), "y": .number(20)]))
        #expect(clickRequest?.title == "Click on screen")
    }

    @Test("Expired session does not skip approval")
    func expiredSession() {
        let session = ComputerUseSession()
        let journal = ComputerUseJournal()
        let start = Date().addingTimeInterval(-600)
        session.start(duration: 60, now: start)
        #expect(!session.isActive())

        let policy = ToolApprovalPolicy(
            asksBeforeActions: true,
            computerUseSession: session,
            computerUseJournal: journal
        )
        #expect(policy.approvalRequest(for: call("type", extra: ["text": .string("hello")]))?.title == "Type text on your Mac")
    }

    @Test("Approval prompt adds front app and nearest OCR line from the journal")
    func journalContextInPrompt() {
        let journal = ComputerUseJournal()
        journal.updateScreen(
            frontmostApp: "Safari",
            width: 1440,
            height: 900,
            lines: [
                ComputerUseScreenLine(centerX: 100, centerY: 100, text: "File"),
                ComputerUseScreenLine(centerX: 302, centerY: 240, text: "Search the web"),
            ]
        )
        let policy = ToolApprovalPolicy(
            asksBeforeActions: true,
            computerUseSession: nil,
            computerUseJournal: journal
        )
        let click = policy.approvalRequest(for: call("click", extra: ["x": .number(300), "y": .number(240)]))
        #expect(click?.details.contains { $0.label == "Active app" && $0.value == "Safari" } == true)
        let target = click?.details.first { $0.label == "Screen target" }?.value
        #expect(target?.contains("Search the web") == true)
        #expect(target?.contains("x=302, y=240") == true)

        // A far click still shows the front app but no unrelated OCR target.
        let farClick = policy.approvalRequest(for: call("click", extra: ["x": .number(1200), "y": .number(850)]))
        #expect(farClick?.details.contains { $0.label == "Active app" && $0.value == "Safari" } == true)
        #expect(farClick?.details.contains { $0.label == "Screen target" } == false)

        let type = policy.approvalRequest(for: call("type", extra: ["text": .string("hello")]))
        #expect(type?.details.contains { $0.label == "Active app" && $0.value == "Safari" } == true)
        #expect(type?.details.contains { $0.label == "Target" && $0.value == "The focused field in the front app" } == true)

        let scroll = policy.approvalRequest(for: call("scroll", extra: ["amount": .number(200), "x": .number(304), "y": .number(242)]))
        #expect(scroll?.details.contains { $0.label == "Screen target" && $0.value.contains("Search the web") } == true)
    }

    @Test("Journal context is optional and omitted when nil")
    func noJournalNoExtraDetails() {
        let policy = ToolApprovalPolicy(asksBeforeActions: true, computerUseSession: nil, computerUseJournal: nil)
        let click = policy.approvalRequest(for: call("click", extra: ["x": .number(100), "y": .number(200)]))
        #expect(click?.details.contains { $0.label == "Active app" } == false)
        #expect(click?.details.contains { $0.label == "Screen target" } == false)
    }
}
