import Foundation

/// One step in a recorded workflow. References a Steve tool call that can be
/// replayed later.
public struct WorkflowStep: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var toolName: String
    public var arguments: [String: String]
    public var description: String
    public var order: Int

    public init(
        id: UUID = UUID(),
        toolName: String,
        arguments: [String: String] = [:],
        description: String,
        order: Int
    ) {
        self.id = id
        self.toolName = toolName
        self.arguments = arguments
        self.description = description
        self.order = order
    }
}

/// A recorded workflow: a named sequence of steps that can be replayed.
public struct Workflow: Codable, Hashable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var steps: [WorkflowStep]
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        name: String,
        steps: [WorkflowStep] = [],
        createdAt: Date = Date(),
        updatedAt: Date? = nil
    ) {
        self.id = id
        self.name = name
        self.steps = steps.sorted { $0.order < $1.order }
        self.createdAt = createdAt
        self.updatedAt = updatedAt ?? createdAt
    }
}

/// Local storage for recorded workflows. Workflows stay on this device.
public final class WorkflowStore: @unchecked Sendable {
    public static let shared = WorkflowStore()

    private static let workflowsKey = "steve.workflows.v1"
    private static let maxWorkflows = 50

    private let defaults: UserDefaults?
    private let lock = NSLock()
    private var memoryWorkflows: [Workflow] = []

    public init(suiteName: String? = nil, inMemory: Bool = false) {
        if inMemory {
            self.defaults = nil
        } else if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
    }

    /// All saved workflows, sorted by name.
    public var allWorkflows: [Workflow] {
        lock.lock()
        defer { lock.unlock() }
        return readWorkflowsLocked().sorted { $0.name < $1.name }
    }

    /// Creates a new empty workflow.
    @discardableResult
    public func createWorkflow(name: String) -> Workflow? {
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        lock.lock()
        guard !readWorkflowsLocked().contains(where: { $0.name.lowercased() == trimmed.lowercased() }) else {
            lock.unlock()
            return nil
        }
        let workflow = Workflow(name: trimmed)
        var workflows = readWorkflowsLocked()
        workflows.append(workflow)
        writeWorkflowsLocked(workflows)
        lock.unlock()
        postChanged()
        return workflow
    }

    /// Adds a step to a workflow.
    @discardableResult
    public func addStep(
        to workflowID: UUID,
        toolName: String,
        arguments: [String: String],
        description: String
    ) -> WorkflowStep? {
        lock.lock()
        var workflows = readWorkflowsLocked()
        guard let index = workflows.firstIndex(where: { $0.id == workflowID }) else {
            lock.unlock()
            return nil
        }
        let order = workflows[index].steps.count
        let step = WorkflowStep(toolName: toolName, arguments: arguments, description: description, order: order)
        workflows[index].steps.append(step)
        workflows[index].updatedAt = Date()
        writeWorkflowsLocked(workflows)
        lock.unlock()
        postChanged()
        return step
    }

    /// Deletes a workflow by ID.
    @discardableResult
    public func deleteWorkflow(id: UUID) -> Bool {
        lock.lock()
        var workflows = readWorkflowsLocked()
        guard let index = workflows.firstIndex(where: { $0.id == id }) else {
            lock.unlock()
            return false
        }
        workflows.remove(at: index)
        writeWorkflowsLocked(workflows)
        lock.unlock()
        postChanged()
        return true
    }

    /// Deletes all workflows and returns how many were removed.
    @discardableResult
    public func deleteAll() -> Int {
        lock.lock()
        let count = readWorkflowsLocked().count
        guard count > 0 else {
            lock.unlock()
            return 0
        }
        writeWorkflowsLocked([])
        lock.unlock()
        postChanged()
        return count
    }

    /// Finds a workflow by name (case-insensitive).
    public func workflow(named name: String) -> Workflow? {
        lock.lock()
        defer { lock.unlock() }
        return readWorkflowsLocked().first { $0.name.lowercased() == name.lowercased() }
    }

    // MARK: - Private

    private func readWorkflowsLocked() -> [Workflow] {
        guard let defaults else { return memoryWorkflows }
        guard let data = defaults.data(forKey: workflowsKey),
              let workflows = try? JSONDecoder().decode([Workflow].self, from: data) else {
            return memoryWorkflows
        }
        return workflows
    }

    private func writeWorkflowsLocked(_ workflows: [Workflow]) {
        guard let defaults else {
            memoryWorkflows = workflows
            return
        }
        if let data = try? JSONEncoder().encode(workflows) {
            defaults.set(data, forKey: workflowsKey)
        }
    }

    private func postChanged() {
        NotificationCenter.default.post(name: .steveWorkflowStoreChanged, object: nil)
    }
}

public extension Notification.Name {
    /// Posted when workflows are added, updated, or deleted.
    static let steveWorkflowStoreChanged = Notification.Name("com.steve.assistant.workflowStoreChanged")
}
