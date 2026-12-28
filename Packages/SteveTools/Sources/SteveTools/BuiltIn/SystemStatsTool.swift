#if os(macOS)
import Foundation
import SteveCore

/// Reads macOS system statistics (CPU, memory, battery, network) for the
/// menubar HUD and quick status queries.
public struct SystemStatsTool: SteveTool {
    public let id = "system_stats"
    public let name = "system_stats"
    public let description = "Reads macOS system statistics. Actions: cpu_usage (current CPU percentage), memory_usage (used/total memory), battery_level (battery percentage and charging state), network_interfaces (active interfaces and speeds), all_stats (combined summary)."

    public var parametersSchema: ToolJSONSchema {
        .object(
            properties: [
                "action": .string(
                    "The system stats action to run.",
                    enumValues: ["cpu_usage", "memory_usage", "battery_level", "network_interfaces", "all_stats"]
                )
            ],
            required: ["action"]
        )
    }

    public func execute(arguments: [String: SendableValue]) async throws -> ToolOutput {
        let action = try arguments.requiredString("action").lowercased()
        switch action {
        case "cpu_usage":
            return cpuUsage()
        case "memory_usage":
            return memoryUsage()
        case "battery_level":
            return batteryLevel()
        case "network_interfaces":
            return networkInterfaces()
        case "all_stats":
            return allStats()
        default:
            return .failure("Unknown system stats action '\(action)'. Use cpu_usage, memory_usage, battery_level, network_interfaces, or all_stats.")
        }
    }

    // MARK: - CPU

    private func cpuUsage() -> ToolOutput {
        var usage: Double = 0
        #if canImport(Mach)
        var load = host_cpu_load_info()
        var count = Mach.msg_type_t(MemoryLayout<host_cpu_load_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &load) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(count)) {
                host_statistics(mach_host_self(), HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        if result == KERN_SUCCESS {
            let total = Double(load.cpu_ticks.0 + load.cpu_ticks.1 + load.cpu_ticks.2 + load.cpu_ticks.3)
            let idle = Double(load.cpu_ticks.3)
            usage = total > 0 ? (1.0 - idle / total) * 100 : 0
        }
        #endif
        let pct = String(format: "%.0f", max(0, min(100, usage)))
        return .success(
            "CPU usage: \(pct)%",
            metadata: ["cpuPercent": pct]
        )
    }

    // MARK: - Memory

    private func memoryUsage() -> ToolOutput {
        var used: Int64 = 0
        var total: Int64 = 0
        #if canImport(Mach)
        var size = MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<natural_t>.size
        var stat = vm_statistics64_data_t()
        withUnsafeMutablePointer(to: &stat) {
            $0.withMemoryRebound(to: natural_t.self, capacity: Int(size)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &size)
            }
        }
        let pageSize = Int64(vm_page_size)
        used = Int64(stat.active_count + stat.inactive_count + stat.speculative_count) * pageSize
        total = Int64(ProcessInfo.processInfo.physicalMemory)
        #endif
        let usedGB = Double(used) / (1024 * 1024 * 1024)
        let totalGB = Double(total) / (1024 * 1024 * 1024)
        let pct = total > 0 ? (Double(used) / Double(total)) * 100 : 0
        return .success(
            "Memory: \(String(format: "%.1f", usedGB)) / \(String(format: "%.1f", totalGB)) GB (\(String(format: "%.0f", pct))%)",
            metadata: ["usedGB": String(format: "%.1f", usedGB), "totalGB": String(format: "%.1f", totalGB), "percent": String(format: "%.0f", pct)]
        )
    }

    // MARK: - Battery

    private func batteryLevel() -> ToolOutput {
        var percent: Double = 0
        var isCharging = false
        #if canImport(IOKit)
        let powerSources = IOPSCopyPowerSourcesInfo().takeRetainedValue() as CFDictionary
        let sourceList = IOPSCopyPowerSourcesList(powerSources).takeRetainedValue() as [CFTypeRef]
        for source in sourceList {
            if let info = IOPSGetPowerSourceDescription(powerSources, source).takeUnretainedValue() as? [String: Any] {
                if let capacity = info[kIOPSCurrentCapacityKey] as? Double {
                    percent = capacity
                }
                if let isChargingKey = info[kIOPSIsChargingKey] as? Bool {
                    isCharging = isChargingKey
                }
            }
        }
        #endif
        let status = isCharging ? "charging" : "not charging"
        return .success(
            "Battery: \(String(format: "%.0f", percent))% (\(status))",
            metadata: ["batteryPercent": String(format: "%.0f", percent), "isCharging": isCharging ? "true" : "false"]
        )
    }

    // MARK: - Network

    private func networkInterfaces() -> ToolOutput {
        var lines: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0 else {
            return .failure("Could not enumerate network interfaces.")
        }
        var first = ifaddr
        while let ptr = first {
            let flags = Int32(ptr.pointee.ifa_flags)
            let addr = ptr.pointee.ifa_addr
            let name = String(cString: ptr.pointee.ifa_name)
            if addr != nil, flags & Int32(IFF_UP) != 0, flags & Int32(IFF_LOOPBACK) == 0 {
                var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                getnameinfo(addr, socklen_t(ptr.pointee.ifa_addr.pointee.sa_len),
                            &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST)
                let address = String(cString: hostname)
                lines.append("\(name): \(address)")
            }
            first = ptr.pointee.ifa_next
        }
        freeifaddrs(ifaddr)
        return .success(
            lines.isEmpty ? "No active network interfaces." : lines.joined(separator: "\n"),
            metadata: ["interfaceCount": String(lines.count)]
        )
    }

    // MARK: - All stats

    private func allStats() -> ToolOutput {
        let cpu = cpuUsage()
        let memory = memoryUsage()
        let battery = batteryLevel()
        let network = networkInterfaces()
        return .success(
            "\(cpu.content)\n\(memory.content)\n\(battery.content)\n\(network.content)",
            metadata: [
                "cpuPercent": cpu.metadata["cpuPercent"] ?? "",
                "usedGB": memory.metadata["usedGB"] ?? "",
                "totalGB": memory.metadata["totalGB"] ?? "",
                "batteryPercent": battery.metadata["batteryPercent"] ?? "",
                "isCharging": battery.metadata["isCharging"] ?? "",
            ]
        )
    }
}

// MARK: - Mach imports

#if canImport(Mach)
import Mach
#endif

#endif