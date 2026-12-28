#if os(macOS)
import Foundation
import SteveCore

/// Records and replays macOS workflows. A workflow is a named sequence of
/// steps, each referencing a Steve tool call (for example computer_use.click,
/// computer_use.type, read_screen). Use this to teach Steve repetitive
/// multi-step tasks on your Mac.
public struct WorkflowRecorderTool: SteveTool {
    public let id = "workflow_recorder"
    public let name = "workflow_recorder"
    public let description = "Record and replay macOS workflows. Actions: create_workflow (name), add_step (workflowName, toolName, arguments as JSON string, description), list_workflows, run_workflow (workflowName), delete_workflow (workflowName). Running a workflow executes each step in order through the normal tool approval system."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The workflow recorder action to run.",
                    enumValues: ["create_workflow", "add_step", "list_workflows", "run_workflow", "delete_workflow"]
                ),
                "workflowName": .string("Name of the workflow."),
                "toolName": .string("Steve tool name for this step (for example computer_use, read_screen, timer)."),
                "arguments": .string("Tool arguments as a JSON string, for example {\"x\": 100, \"y\": 200}."),
                "description": .string("Human-readable description of this step.")
            ],
            required: ["action"]
        )
    }

    private let store: WorkflowStore
    private let tools: [any SteveTool]

    public init(store: WorkflowStore = .shared, tools: [any SteveTool] = []) {
        self.store = store
        self.tools = tools
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "create_workflow":
            return createWorkflow(arguments)
        case "add_step":
            return addStep(arguments)
        case "list_workflows":
            return listWorkflows()
        case "run_workflow":
            return try await runWorkflow(arguments)
        case "delete_workflow":
            return deleteWorkflow(arguments)
        default:
            return .failure("Unknown workflow recorder action '\(action)'. Use create_workflow, add_step, list_workflows, run_workflow, or delete_workflow.")
        }
    }

    private func createWorkflow(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let name = arguments.optionalString("workflowName"),
              !name.isEmpty else {
            return .failure("create_workflow needs a non-empty workflowName.")
        }
        guard let _ = store.createWorkflow(name: name) else {
            return .failure("A workflow named '\(name)' already exists.")
        }
        return .success("Workflow '\(name)' created.", metadata: ["name": name])
    }

    private func addStep(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let workflowName = arguments.optionalString("workflowName"),
              !workflowName.isEmpty else {
            return .failure("add_step needs a non-empty workflowName.")
        }
        guard let toolName = arguments.optionalString("toolName"),
              !toolName.isEmpty else {
            return .failure("add_step needs a non-empty toolName.")
        }
        // Verify the tool exists.
        guard tools.contains(where: { $0.name == toolName || $0.id == toolName }) else {
            return .failure("Tool '\(toolName)' not found. Available tools: \(tools.map(\.name).joined(separator: ", ")).")
        }
        let description = arguments.optionalString("description") ?? ""
        let argumentsJSON = arguments.optionalString("arguments") ?? "{}"

        // Parse arguments JSON into [String: String]
        var stepArguments: [String: String] = [:]
        if let data = argumentsJSON.data(using: .utf8),
           let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            for (key, value) in json {
                stepArguments[key] = "\(value)"
            }
        }

        guard let workflow = store.workflow(named: workflowName) else {
            return .failure("Workflow '\(workflowName)' not found.")
        }
        guard let _ = store.addStep(
            to: workflow.id,
            toolName: toolName,
            arguments: stepArguments,
            description: description
        ) else {
            return .failure("Could not add step to workflow '\(workflowName)'.")
        }
        return .success(
            "Added step to workflow '\(workflowName)': \(description.isEmpty ? toolName : description).",
            metadata: ["workflow": workflowName, "tool": toolName]
        )
    }

    private func listWorkflows() -> ToolOutput {
        let workflows = store.allWorkflows
        guard !workflows.isEmpty else {
            return .success("No workflows saved yet. Create one with create_workflow.", metadata: ["count": "0"])
        }
        var lines: [String] = ["Saved workflows:"]
        for (index, workflow) in workflows.enumerated() {
            lines.append("\(index + 1). \(workflow.name) (\(workflow.steps.count) step\(workflow.steps.count == 1 ? "" : "s"))")
        }
        return .success(
            lines.joined(separator: "\n"),
            metadata: ["count": String(workflows.count)]
        )
    }

    private func runWorkflow(_ arguments: [String: SendableValue]) async throws -> ToolOutput {
        guard let workflowName = arguments.optionalString("workflowName"),
              !workflowName.isEmpty else {
            return .failure("run_workflow needs a non-empty workflowName.")
        }
        guard let workflow = store.workflow(named: workflowName) else {
            return .failure("Workflow '\(workflowName)' not found.")
        }
        guard !workflow.steps.isEmpty else {
            return .success("Workflow '\(workflowName)' has no steps.", metadata: ["name": workflowName])
        }

        var results: [String] = []
        for step in workflow.steps {
            results.append("Step: \(step.description.isEmpty ? step.toolName : step.description)")

            // Look up the tool.
            guard let tool = tools.first(where: { $0.name == step.toolName || $0.id == step.toolName }) else {
                results.append("  ❌ Tool '\(step.toolName)' not found.")
                return .success(
                    "Workflow '\(workflowName)' stopped at step '\(step.description)': tool '\(step.toolName)' not found.",
                    metadata: ["workflow": workflowName, "failedStep": step.description, "completedSteps": String(results.count - 1)]
                )
            }

            // Parse step arguments back into SendableValue.
            var toolArgs: [String: SendableValue] = [:]
            for (key, value) in step.arguments {
                toolArgs[key] = .string(value)
            }

            do {
                let result = try await tool.execute(arguments: toolArgs)
                if result.isError {
                    results.append("  ❌ \(result.content)")
                    return .success(
                        "Workflow '\(workflowName)' stopped at step '\(step.description)': \(result.content)",
                        metadata: ["workflow": workflowName, "failedStep": step.description, "completedSteps": String(results.count - 1)]
                    )
                } else {
                    results.append("  ✅ \(result.content)")
                }
            } catch {
                results.append("  ❌ \(error.localizedDescription)")
                return .success(
                    "Workflow '\(workflowName)' stopped at step '\(step.description)': \(error.localizedDescription)",
                    metadata: ["workflow": workflowName, "failedStep": step.description, "completedSteps": String(results.count - 1)]
                )
            }
        }
        return .success(
            "Workflow '\(workflowName)' completed: \(workflow.steps.count) step\(workflow.steps.count == 1 ? "" : "s").",
            metadata: ["workflow": workflowName, "steps": String(workflow.steps.count), "results": results.joined(separator: "\n")]
        )
    }

    private func deleteWorkflow(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard let workflowName = arguments.optionalString("workflowName"),
              !workflowName.isEmpty else {
            return .failure("delete_workflow needs a non-empty workflowName.")
        }
        guard let workflow = store.workflow(named: workflowName) else {
            return .failure("Workflow '\(workflowName)' not found.")
        }
        guard store.deleteWorkflow(id: workflow.id) else {
            return .failure("Could not delete workflow '\(workflowName)'.")
        }
        return .success("Deleted workflow '\(workflowName)'.", metadata: ["name": workflowName])
    }
}
#endif