import Foundation
import OSLog

/// Temporary S002 calibration log. The app owns a serial utility queue for all calls.
public final class DiagnosticLog {
    private let directory: URL
    private let maxBytes: Int
    private let deadline: Date
    private let session = UUID().uuidString
    private var stopped = false
    private let errors = Logger(subsystem: "local.pressure.development", category: "diagnostics")

    public init(directory: URL, maxBytes: Int = 64 * 1024 * 1024, started: Date = Date(), duration: TimeInterval = 86400) {
        self.directory = directory; self.maxBytes = maxBytes
        deadline = started.addingTimeInterval(duration)
    }

    public func record(_ snapshot: Snapshot, assessment: LoadAssessment?, now: TimeInterval, date: Date = Date()) {
        var fields: [String: Any] = [
            "event": "sample", "generation": snapshot.generation, "uptime": snapshot.timestamp,
            "ageSeconds": now - snapshot.timestamp, "stale": snapshot.isStale(now: now),
            "cpuPercent": value(snapshot.cpu), "memoryBytes": value(snapshot.memory),
            "gpuPercent": value(snapshot.gpu),
            "totalMemoryBytes": snapshot.totalMemory, "swapBytes": value(snapshot.swap),
            "memoryPressure": snapshot.pressure.value.map { String(describing: $0) } as Any? ?? NSNull(),
            "thermalState": snapshot.thermal, "durationMs": snapshot.duration * 1000,
            "unreadableProcesses": snapshot.unreadableProcesses,
            "unattributedProcesses": snapshot.unattributedProcesses, "enumerationFailed": snapshot.enumerationFailed,
            "smoothedCPUPercent": assessment?.smoothedCPU as Any? ?? NSNull(),
            "smoothedGPUPercent": assessment?.smoothedGPU as Any? ?? NSNull(),
            "score": assessment?.score as Any? ?? NSNull(),
            "factor": assessment.map { String(describing: $0.factor) } as Any? ?? NSNull(),
            "zone": assessment.map { String(describing: $0.zone) } as Any? ?? NSNull()
        ]
        fields["cpuError"] = error(snapshot.cpu)
        fields["gpuError"] = error(snapshot.gpu)
        fields["memoryError"] = error(snapshot.memory)
        fields["swapError"] = error(snapshot.swap)
        fields["pressureError"] = error(snapshot.pressure)
        append(fields, date: date)
    }

    public func event(_ name: String, date: Date = Date()) { append(["event": name], date: date) }

    private func value<T>(_ reading: Reading<T>) -> Any { reading.value as Any? ?? NSNull() }
    private func error<T>(_ reading: Reading<T>) -> Any {
        if case .unavailable(let reason) = reading { return reason }; return NSNull()
    }
    private func append(_ fields: [String: Any], date: Date) {
        guard !stopped else { return }
        var row = fields
        if date >= deadline { row = ["event": "expired"]; stopped = true }
        row["timestamp"] = ISO8601DateFormatter().string(from: date)
        row["session"] = session
        row["schemaVersion"] = 2
        row["policyVersion"] = LoadPolicy.version
        row["appVersion"] = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "development"
        do {
            var data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
            data.append(0x0A)
            guard data.count <= maxBytes else { throw CocoaError(.fileWriteOutOfSpace) }
            let fm = FileManager.default
            try fm.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let current = directory.appendingPathComponent("diagnostics.jsonl")
            let previous = directory.appendingPathComponent("diagnostics.previous.jsonl")
            let size = (try? fm.attributesOfItem(atPath: current.path)[.size] as? NSNumber)?.intValue ?? 0
            if size + data.count > maxBytes {
                if fm.fileExists(atPath: previous.path) { try fm.removeItem(at: previous) }
                try fm.moveItem(at: current, to: previous)
            }
            if !fm.fileExists(atPath: current.path) {
                guard fm.createFile(atPath: current.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            let handle = try FileHandle(forWritingTo: current)
            defer { try? handle.close() }
            try handle.seekToEnd(); try handle.write(contentsOf: data)
        } catch {
            stopped = true
            errors.error("Diagnostic logging stopped: \(error.localizedDescription, privacy: .public)")
        }
    }
}
