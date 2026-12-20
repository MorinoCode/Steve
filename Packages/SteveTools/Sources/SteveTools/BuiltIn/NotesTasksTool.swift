import Foundation
import SteveCore

/// One saved note.
public struct SteveNote: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var text: String
    public let createdAt: Date

    public init(id: String = UUID().uuidString, text: String, createdAt: Date = Date()) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
    }
}

/// One task in the user's task list.
public struct SteveTaskItem: Codable, Hashable, Sendable, Identifiable {
    public let id: String
    public var text: String
    public let createdAt: Date
    public var isDone: Bool

    public init(
        id: String = UUID().uuidString,
        text: String,
        createdAt: Date = Date(),
        isDone: Bool = false
    ) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.isDone = isDone
    }
}

/// Stores notes and tasks on this device in UserDefaults.
public actor NotesTaskStore {
    public static let shared = NotesTaskStore()

    private let defaults: UserDefaults
    private let notesKey: String
    private let tasksKey: String
    private var notes: [SteveNote] = []
    private var tasks: [SteveTaskItem] = []
    private var loaded = false

    public init(
        suiteName: String? = nil,
        notesKey: String = "steve.notes.v1",
        tasksKey: String = "steve.tasks.v1"
    ) {
        if let suiteName, let suiteDefaults = UserDefaults(suiteName: suiteName) {
            self.defaults = suiteDefaults
        } else {
            self.defaults = .standard
        }
        self.notesKey = notesKey
        self.tasksKey = tasksKey
    }

    public func addNote(_ text: String) -> SteveNote {
        loadIfNeeded()
        let note = SteveNote(text: text)
        notes.append(note)
        saveNotes()
        return note
    }

    public func listNotes() -> [SteveNote] {
        loadIfNeeded()
        return notes.sorted { $0.createdAt > $1.createdAt }
    }

    public func findNotes(matching query: String) -> [SteveNote] {
        loadIfNeeded()
        let needle = query.lowercased()
        let exact = notes.filter { $0.text.lowercased() == needle }
        if !exact.isEmpty { return exact.sorted { $0.createdAt > $1.createdAt } }
        return notes.filter { $0.text.lowercased().contains(needle) }.sorted { $0.createdAt > $1.createdAt }
    }

    public func deleteNote(id: String) -> SteveNote? {
        loadIfNeeded()
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = notes.remove(at: index)
        saveNotes()
        return removed
    }

    public func addTask(_ text: String) -> SteveTaskItem {
        loadIfNeeded()
        let task = SteveTaskItem(text: text)
        tasks.append(task)
        saveTasks()
        return task
    }

    public func listTasks() -> [SteveTaskItem] {
        loadIfNeeded()
        return tasks.filter { !$0.isDone } + tasks.filter { $0.isDone }
    }

    public func findTasks(matching query: String, includeDone: Bool = true) -> [SteveTaskItem] {
        loadIfNeeded()
        let pool = includeDone ? tasks : tasks.filter { !$0.isDone }
        let needle = query.lowercased()
        let exact = pool.filter { $0.text.lowercased() == needle }
        if !exact.isEmpty { return exact }
        return pool.filter { $0.text.lowercased().contains(needle) }
    }

    public func completeTask(id: String) -> SteveTaskItem? {
        loadIfNeeded()
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
        tasks[index].isDone = true
        let updated = tasks[index]
        saveTasks()
        return updated
    }

    public func deleteTask(id: String) -> SteveTaskItem? {
        loadIfNeeded()
        guard let index = tasks.firstIndex(where: { $0.id == id }) else { return nil }
        let removed = tasks.remove(at: index)
        saveTasks()
        return removed
    }

    // MARK: - Private

    private func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        if let data = defaults.data(forKey: notesKey),
           let decoded = try? JSONDecoder().decode([SteveNote].self, from: data) {
            notes = decoded
        }
        if let data = defaults.data(forKey: tasksKey),
           let decoded = try? JSONDecoder().decode([SteveTaskItem].self, from: data) {
            tasks = decoded
        }
    }

    private func saveNotes() {
        if let data = try? JSONEncoder().encode(notes) {
            defaults.set(data, forKey: notesKey)
        }
    }

    private func saveTasks() {
        if let data = try? JSONEncoder().encode(tasks) {
            defaults.set(data, forKey: tasksKey)
        }
    }
}

/// Keeps the user's quick notes and task list: add, list, complete, and delete.
public struct NotesTasksTool: SteveTool {
    public let id = "notes_tasks"
    public let name = "notes_tasks"
    public let description = "Keep the user's quick notes and task list on this device. Actions: add_note (text), list_notes, delete_note (text or id), add_task (text), list_tasks, complete_task (text or id), delete_task (text or id). Use when the user asks to write something down, save a note, show notes, add a task or to-do, show the task list, mark a task done, or delete a note or task."
    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "Action to perform.",
                    enumValues: ["add_note", "list_notes", "delete_note", "add_task", "list_tasks", "complete_task", "delete_task"]
                ),
                "text": .string("Note or task text. For delete/complete, the words to match."),
                "id": .string("Optional id of a note or task."),
            ],
            required: ["action"]
        )
    }

    private let store: NotesTaskStore

    public init(store: NotesTaskStore = .shared) {
        self.store = store
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "add_note":
            return await addNote(arguments)
        case "list_notes":
            return await listNotes()
        case "delete_note":
            return await deleteNote(arguments)
        case "add_task":
            return await addTask(arguments)
        case "list_tasks":
            return await listTasks()
        case "complete_task":
            return await completeTask(arguments)
        case "delete_task":
            return await deleteTask(arguments)
        default:
            return .failure("Unknown notes action '\(action)'. Use add_note, list_notes, delete_note, add_task, list_tasks, complete_task, or delete_task.")
        }
    }

    private func textArgument(_ arguments: [String: SendableValue]) -> String? {
        arguments.optionalString("text")
            ?? arguments.optionalString("title")
            ?? arguments.optionalString("query")
            ?? arguments.optionalString("item")
    }

    private func addNote(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard let raw = textArgument(arguments) else {
            return .failure("Tell me what to write in the note.")
        }
        guard raw.count <= 500 else {
            return .failure("That note is too long. Keep notes under 500 characters.")
        }
        let note = await store.addNote(raw)
        return .success("Saved note '\(note.text)'.", metadata: ["id": note.id])
    }

    private func listNotes() async -> ToolOutput {
        let notes = await store.listNotes()
        guard !notes.isEmpty else {
            return .success("You have no notes yet.", metadata: ["count": "0", "items": ""])
        }
        let lines = notes.map { "• \($0.text.replacingOccurrences(of: "\n", with: " "))" }
        return .success(
            "Your notes:\n" + lines.joined(separator: "\n"),
            metadata: ["count": String(notes.count), "items": lines.joined(separator: "\n")]
        )
    }

    private func deleteNote(_ arguments: [String: SendableValue]) async -> ToolOutput {
        if let id = arguments.optionalString("id") {
            guard let removed = await store.deleteNote(id: id) else {
                return .failure("I couldn't find a note with that id.")
            }
            return .success("Deleted note '\(removed.text)'.", metadata: ["id": removed.id])
        }
        guard let query = textArgument(arguments) else {
            return .failure("Tell me which note to delete.")
        }
        let matches = await store.findNotes(matching: query)
        guard !matches.isEmpty else {
            return .failure("I couldn't find a note matching '\(query)'.")
        }
        guard matches.count == 1 else {
            return .failure("More than one note matches '\(query)'. Say the full note text.")
        }
        guard let removed = await store.deleteNote(id: matches[0].id) else {
            return .failure("I couldn't delete that note.")
        }
        return .success("Deleted note '\(removed.text)'.", metadata: ["id": removed.id])
    }

    private func addTask(_ arguments: [String: SendableValue]) async -> ToolOutput {
        guard let raw = textArgument(arguments) else {
            return .failure("Tell me what task to add.")
        }
        guard raw.count <= 500 else {
            return .failure("That task is too long. Keep tasks under 500 characters.")
        }
        let task = await store.addTask(raw)
        return .success("Added task '\(task.text)'.", metadata: ["id": task.id])
    }

    private func listTasks() async -> ToolOutput {
        let tasks = await store.listTasks()
        guard !tasks.isEmpty else {
            return .success("Your task list is empty.", metadata: ["count": "0", "open": "0", "items": ""])
        }
        let contentLines = tasks.map { "• [\($0.isDone ? "x" : " ")] \($0.text)" }
        let itemLines = tasks.map { "\($0.isDone ? "✓" : "•") \($0.text)" }
        let openCount = tasks.filter { !$0.isDone }.count
        return .success(
            "Your tasks:\n" + contentLines.joined(separator: "\n"),
            metadata: [
                "count": String(tasks.count),
                "open": String(openCount),
                "items": itemLines.joined(separator: "\n"),
            ]
        )
    }

    private func completeTask(_ arguments: [String: SendableValue]) async -> ToolOutput {
        if let id = arguments.optionalString("id") {
            guard let updated = await store.completeTask(id: id) else {
                return .failure("I couldn't find a task with that id.")
            }
            return .success("Marked task '\(updated.text)' as done.", metadata: ["id": updated.id, "text": updated.text])
        }
        guard let query = textArgument(arguments) else {
            return .failure("Tell me which task is done.")
        }
        let openMatches = await store.findTasks(matching: query, includeDone: false)
        if openMatches.isEmpty {
            let allMatches = await store.findTasks(matching: query, includeDone: true)
            if let alreadyDone = allMatches.first(where: { $0.isDone }) {
                return .success("Task '\(alreadyDone.text)' is already done.", metadata: ["id": alreadyDone.id, "text": alreadyDone.text])
            }
            return .failure("I couldn't find an open task matching '\(query)'.")
        }
        guard openMatches.count == 1 else {
            return .failure("More than one task matches '\(query)'. Say the full task text.")
        }
        guard let updated = await store.completeTask(id: openMatches[0].id) else {
            return .failure("I couldn't update that task.")
        }
        return .success("Marked task '\(updated.text)' as done.", metadata: ["id": updated.id, "text": updated.text])
    }

    private func deleteTask(_ arguments: [String: SendableValue]) async -> ToolOutput {
        if let id = arguments.optionalString("id") {
            guard let removed = await store.deleteTask(id: id) else {
                return .failure("I couldn't find a task with that id.")
            }
            return .success("Deleted task '\(removed.text)'.", metadata: ["id": removed.id])
        }
        guard let query = textArgument(arguments) else {
            return .failure("Tell me which task to delete.")
        }
        let matches = await store.findTasks(matching: query)
        guard !matches.isEmpty else {
            return .failure("I couldn't find a task matching '\(query)'.")
        }
        guard matches.count == 1 else {
            return .failure("More than one task matches '\(query)'. Say the full task text.")
        }
        guard let removed = await store.deleteTask(id: matches[0].id) else {
            return .failure("I couldn't delete that task.")
        }
        return .success("Deleted task '\(removed.text)'.", metadata: ["id": removed.id])
    }
}
