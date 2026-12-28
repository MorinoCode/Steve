#if os(macOS)
import AppKit
import CoreGraphics
import Foundation
import SteveCore

/// macOS window management tool. Lists, moves, tiles, and minimizes windows
/// using public macOS APIs. All actions require Accessibility permission.
public struct WindowManagerTool: SteveTool {
    public let id = "window_manager"
    public let name = "window_manager"
    public let description = "Manage macOS windows. Actions: list_windows (show open windows with titles and apps), move_window (move the front window to a corner or center), tile_windows (tile open windows side by side), minimize_all (minimize all windows of the front app), restore_all (restore minimized windows of the front app). Requires Accessibility permission."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The window management action to run.",
                    enumValues: ["list_windows", "move_window", "tile_windows", "minimize_all", "restore_all"]
                ),
                "position": .string("For move_window: top_left, top_right, bottom_left, bottom_right, or center."),
                "app": .string("Optional app name to filter list_windows or target for minimize_all/restore_all.")
            ],
            required: ["action"]
        )
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "list_windows":
            return listWindows(arguments)
        case "move_window":
            return moveWindow(arguments)
        case "tile_windows":
            return tileWindows()
        case "minimize_all":
            return minimizeAll(arguments)
        case "restore_all":
            return restoreAll(arguments)
        default:
            return .failure("Unknown window manager action '\(action)'. Use list_windows, move_window, tile_windows, minimize_all, or restore_all.")
        }
    }

    // MARK: - List windows

    private func listWindows(_ arguments: [String: SendableValue]) -> ToolOutput {
        let filterApp = arguments.optionalString("app")?.lowercased()
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return .failure("Could not enumerate windows.")
        }

        var lines: [String] = []
        for info in windowList {
            guard let ownerName = info[kCGWindowOwnerName as String] as? String,
                  let windowName = info[kCGWindowName as String] as? String,
                  !windowName.isEmpty else { continue }
            if let filterApp, !ownerName.lowercased().contains(filterApp) { continue }

            let bounds = info[kCGWindowBounds as String] as? [String: CGFloat] ?? [:]
            let x = Int(bounds["X"] ?? 0)
            let y = Int(bounds["Y"] ?? 0)
            let w = Int(bounds["Width"] ?? 0)
            let h = Int(bounds["Height"] ?? 0)
            let pid = info[kCGWindowOwnerPID as String] as? Int32 ?? 0
            lines.append("\(ownerName) — “\(windowName)” [\(x),\(y),\(w)x\(h)] (pid \(pid))")
        }

        if lines.isEmpty {
            return .success("No matching windows found.", metadata: ["count": "0"])
        }
        return .success(
            "Open windows:\n" + lines.joined(separator: "\n"),
            metadata: ["count": String(lines.count)]
        )
    }

    // MARK: - Move window

    private func moveWindow(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard MacComputerUsePermissions.hasControlAccess else {
            return .failure("Accessibility permission is required to move windows. Enable it in System Settings → Privacy & Security → Accessibility.")
        }
        let positionRaw = (arguments.optionalString("position") ?? "center").lowercased()
        guard let position = WindowPosition(rawValue: positionRaw) else {
            return .failure("Unknown position '\(positionRaw)'. Use top_left, top_right, bottom_left, bottom_right, or center.")
        }

        guard let frontApp = NSWorkspace.shared.frontmostApplication,
              let frontWindow = frontApp.windows.first(where: { $0.isVisible && !$0.isMinimized }) else {
            return .failure("No visible front window to move.")
        }

        guard let screen = frontWindow.screen ?? NSScreen.main else {
            return .failure("No screen available.")
        }
        let screenFrame = screen.visibleFrame

        let windowSize = frontWindow.frame.size
        let margin: CGFloat = 20
        let halfW = (screenFrame.width - 2 * margin) / 2
        let halfH = (screenFrame.height - 2 * margin) / 2

        let origin: CGPoint
        switch position {
        case .topLeft:
            origin = CGPoint(x: screenFrame.minX + margin, y: screenFrame.maxY - margin - windowSize.height)
        case .topRight:
            origin = CGPoint(x: screenFrame.maxX - margin - windowSize.width, y: screenFrame.maxY - margin - windowSize.height)
        case .bottomLeft:
            origin = CGPoint(x: screenFrame.minX + margin, y: screenFrame.minY + margin)
        case .bottomRight:
            origin = CGPoint(x: screenFrame.maxX - margin - windowSize.width, y: screenFrame.minY + margin)
        case .center:
            origin = CGPoint(
                x: screenFrame.midX - windowSize.width / 2,
                y: screenFrame.midY - windowSize.height / 2
            )
        }

        let newFrame = NSRect(origin: origin, size: windowSize)
        frontWindow.setFrame(newFrame, display: true, animate: true)

        return .success(
            "Moved front window to \(position.title).",
            metadata: ["position": position.rawValue, "app": frontApp.localizedName ?? ""]
        )
    }

    // MARK: - Tile windows

    private func tileWindows() -> ToolOutput {
        guard MacComputerUsePermissions.hasControlAccess else {
            return .failure("Accessibility permission is required to tile windows.")
        }
        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            return .failure("No front app found.")
        }
        let windows = frontApp.windows.filter { $0.isVisible && !$0.isMinimized }
        guard windows.count >= 2 else {
            return .success("Need at least 2 open windows to tile. Currently \(windows.count).", metadata: ["count": String(windows.count)])
        }

        guard let screen = NSScreen.main else {
            return .failure("No screen available.")
        }
        let screenFrame = screen.visibleFrame
        let margin: CGFloat = 20
        let usableW = screenFrame.width - 2 * margin
        let usableH = screenFrame.height - 2 * margin
        let cols = Int(sqrt(Double(windows.count)))
        let rows = (windows.count + cols - 1) / cols
        let cellW = usableW / CGFloat(cols)
        let cellH = usableH / CGFloat(rows)

        for (index, window) in windows.enumerated() {
            let col = index % cols
            let row = index / cols
            let origin = CGPoint(
                x: screenFrame.minX + margin + CGFloat(col) * cellW,
                y: screenFrame.maxY - margin - CGFloat(row + 1) * cellH
            )
            let size = CGSize(width: cellW, height: cellH)
            window.setFrame(NSRect(origin: origin, size: size), display: true, animate: false)
        }

        return .success(
            "Tiled \(windows.count) windows across the screen.",
            metadata: ["count": String(windows.count)]
        )
    }

    // MARK: - Minimize / Restore

    private func minimizeAll(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard MacComputerUsePermissions.hasControlAccess else {
            return .failure("Accessibility permission is required to minimize windows.")
        }
        let appName = arguments.optionalString("app")
        let windows: [NSWindow]
        if let appName {
            windows = NSWorkspace.shared.runningApplications
                .filter { $0.localizedName?.lowercased() == appName.lowercased() }
                .flatMap { $0.windows.filter { $0.isVisible && !$0.isMinimized } }
        } else {
            windows = NSWorkspace.shared.frontmostApplication?.windows.filter { $0.isVisible && !$0.isMinimized } ?? []
        }
        guard !windows.isEmpty else {
            return .success("No visible windows to minimize.", metadata: ["count": "0"])
        }
        for window in windows {
            window.miniaturize(nil)
        }
        return .success("Minimized \(windows.count) window(s).", metadata: ["count": String(windows.count)])
    }

    private func restoreAll(_ arguments: [String: SendableValue]) -> ToolOutput {
        guard MacComputerUsePermissions.hasControlAccess else {
            return .failure("Accessibility permission is required to restore windows.")
        }
        let appName = arguments.optionalString("app")
        let windows: [NSWindow]
        if let appName {
            windows = NSWorkspace.shared.runningApplications
                .filter { $0.localizedName?.lowercased() == appName.lowercased() }
                .flatMap { $0.windows.filter { $0.isMiniaturized } }
        } else {
            windows = NSWorkspace.shared.frontmostApplication?.windows.filter { $0.isMiniaturized } ?? []
        }
        guard !windows.isEmpty else {
            return .success("No minimized windows to restore.", metadata: ["count": "0"])
        }
        for window in windows {
            window.deminiaturize(nil)
        }
        return .success("Restored \(windows.count) window(s).", metadata: ["count": String(windows.count)])
    }
}

/// Window position for move_window.
public enum WindowPosition: String, CaseIterable, Hashable, Sendable {
    case topLeft = "top_left"
    case topRight = "top_right"
    case bottomLeft = "bottom_left"
    case bottomRight = "bottom_right"
    case center = "center"

    public var title: String {
        switch self {
        case .topLeft: return "Top Left"
        case .topRight: return "Top Right"
        case .bottomLeft: return "Bottom Left"
        case .bottomRight: return "Bottom Right"
        case .center: return "Center"
        }
    }
}
#endif