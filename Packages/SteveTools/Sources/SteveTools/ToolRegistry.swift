import Foundation
import SteveCore

/// Central registry of tool plugins. Tools are registered by id, looked up by
/// function name or id, can be enabled/disabled, and every execution is wrapped
/// into a `ToolResult` with friendly error messages.
public actor ToolRegistry {
    private var toolsByID: [String: any SteveTool] = [:]
    private var idByName: [String: String] = [:]
    private var disabledIDs: Set<String> = []
    private let logger = SteveLog.logger(.tools)

    public init(tools: [any SteveTool] = []) {
        for tool in tools {
            toolsByID[tool.id] = tool
            idByName[tool.name.lowercased()] = tool.id
            idByName[tool.id.lowercased()] = tool.id
        }
    }

    public func register(_ tool: any SteveTool) {
        toolsByID[tool.id] = tool
        idByName[tool.name.lowercased()] = tool.id
        idByName[tool.id.lowercased()] = tool.id
    }

    public func unregister(id: String) {
        if let tool = toolsByID.removeValue(forKey: id) {
            if idByName[tool.name.lowercased()] == id {
                idByName.removeValue(forKey: tool.name.lowercased())
            }
            if idByName[id.lowercased()] == id {
                idByName.removeValue(forKey: id.lowercased())
            }
        }
        disabledIDs.remove(id)
    }

    public func setEnabled(_ enabled: Bool, for id: String) {
        if enabled {
            disabledIDs.remove(id)
        } else {
            disabledIDs.insert(id)
        }
    }

    public func isEnabled(_ id: String) -> Bool {
        toolsByID[id] != nil && !disabledIDs.contains(id)
    }

    public func disabledToolIDs() -> [String] {
        disabledIDs.sorted()
    }

    public func allTools() -> [any SteveTool] {
        toolsByID.values.sorted { $0.id < $1.id }
    }

    public func enabledTools() -> [any SteveTool] {
        allTools().filter { !disabledIDs.contains($0.id) }
    }

    /// Tool descriptors for enabled tools, sent to LLM providers.
    public func descriptors() -> [ToolDescriptor] {
        enabledTools().map(\.descriptor)
    }

    public func tool(forIDOrName key: String) -> (any SteveTool)? {
        let lower = key.lowercased()
        if let id = idByName[lower], let tool = toolsByID[id] {
            return tool
        }
        return toolsByID[key] ?? toolsByID[lower]
    }

    /// Executes a tool call, mapping all errors to `ToolOutput.failure`.
    public func execute(_ call: ToolCall) async -> ToolResult {
        let clock = ContinuousClock()
        let start = clock.now

        guard let tool = tool(forIDOrName: call.name) else {
            let output = ToolOutput.failure("Unknown tool '\(call.name)'.")
            return ToolResult(toolID: call.name, toolName: call.name, argumentsJSON: call.argumentsJSON, output: output, duration: 0)
        }

        guard !disabledIDs.contains(tool.id) else {
            let output = ToolOutput.failure("The '\(tool.id)' plugin is turned off in Settings.")
            return ToolResult(toolID: tool.id, toolName: tool.name, argumentsJSON: call.argumentsJSON, output: output, duration: 0)
        }

        let arguments = call.arguments
        let output: ToolOutput
        do {
            output = try await tool.execute(arguments: arguments)
        } catch let error as ToolExecutionError {
            output = ToolOutput.failure(error.localizedDescription)
        } catch {
            logger.error("Tool \(tool.id, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            output = ToolOutput.failure("The \(tool.id) tool failed: \(error.localizedDescription)")
        }

        let elapsed = start.duration(to: clock.now)
        let seconds = Double(elapsed.components.seconds) + Double(elapsed.components.attoseconds) / 1e18
        return ToolResult(
            toolID: tool.id,
            toolName: tool.name,
            argumentsJSON: call.argumentsJSON,
            output: output,
            duration: seconds
        )
    }

    public func execute(toolID: String, arguments: [String: SendableValue]) async -> ToolResult {
        await execute(ToolCall(name: toolID, arguments: arguments))
    }
}
