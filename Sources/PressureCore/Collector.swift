import AppKit
import CPressure
import Darwin

/// Single-owner collector: call only on one serial worker queue.
public final class Collector {
    private var previousTicks: CPUTicks?
    private var previousTime: TimeInterval?
    private var previousProcesses: [ProcessID: ProcessRecord] = [:]
    private var generation: UInt64 = 0
    private var previousGPU: [ProcessID: GPUCounters]?
    private var previousGPUTime: TimeInterval?
    public init() {}
    public func reset() { previousTicks = nil; previousTime = nil; previousProcesses = [:]; previousGPU = nil; previousGPUTime = nil }
    public static var now: TimeInterval { ProcessInfo.processInfo.systemUptime }

    public static func isCurrentUserProcess(_ pid: Int32) -> Bool {
        var process = PMProcess()
        return pm_process(pid, &process) == 0 && process.uid == getuid()
    }

    public static func appRoots() -> [AppRoot] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, !app.isTerminated, let url = app.bundleURL else { return nil }
            return AppRoot(pid: app.processIdentifier, bundlePath: url.resolvingSymlinksInPath().standardizedFileURL.path,
                           name: app.localizedName ?? url.deletingPathExtension().lastPathComponent, bundleID: app.bundleIdentifier ?? "")
        }
    }
    public func sample(roots: [AppRoot]) -> Snapshot {
        let start = Self.now
        if let old = previousTime, start - old > LoadPolicy.staleAfter || start <= old { reset() }
        let raw = pm_system()
        let ticks = CPUTicks(user: raw.user, system: raw.system, idle: raw.idle, nice: raw.nice)
        let percent = raw.cpu_error == 0 ? previousTicks.flatMap { ticks.percent(since: $0) } : nil
        let cpu: Reading<Double> = percent.map { .value($0) } ?? .unavailable(raw.cpu_error == 0 ? "baseline" : "Mach:\(raw.cpu_error)")
        previousTicks = raw.cpu_error == 0 ? ticks : nil
        let pressure: Reading<MemoryPressure>
        if raw.pressure_error == 0, let level = MemoryPressure(rawValue: raw.pressure) { pressure = .value(level) }
        else { pressure = .unavailable("sysctl:\(raw.pressure_error), value:\(raw.pressure)") }
        var pids = [Int32](repeating: 0, count: 1024)
        var count: Int32 = 0
        // Bounded growth detects a truncated enumeration instead of silently accepting it.
        for attempt in 0..<6 {
            count = pm_pids(&pids, Int32(pids.count))
            if count < pids.count || attempt == 5 { break }
            pids = [Int32](repeating: 0, count: pids.count * 2)
        }
        let enumerationFailed = count < 0 || count >= pids.count
        var records: [ProcessRecord] = []
        var unreadable = 0
        if !enumerationFailed {
            for pid in Set(pids.prefix(Int(count))) where pid > 0 {
                var item = PMProcess()
                let error = pm_process(pid, &item)
                if error != 0 { if error != EACCES { unreadable += 1 }; continue }
                let path = withUnsafePointer(to: &item.path) { pointer in
                    pointer.withMemoryRebound(to: CChar.self, capacity: 4096) { String(cString: $0) }
                }
                records.append(ProcessRecord(id: ProcessID(pid: pid, startSeconds: item.start_sec, startMicroseconds: item.start_usec),
                    parent: item.parent, uid: item.uid,
                    path: item.path_error == 0 ? URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path : nil,
                    cpuNanoseconds: item.metrics_error == 0 ? item.cpu_ns : nil,
                    footprint: item.metrics_error == 0 ? item.footprint : nil))
            }
        }
        let elapsed = previousTime.map { start - $0 } ?? 0
        var apps = Grouping.aggregate(processes: records, previous: previousProcesses, roots: roots, elapsed: elapsed,
                                     cores: ProcessInfo.processInfo.activeProcessorCount, enumerationIncomplete: enumerationFailed)
        let gpuAt = Self.now
        let processGPU = enumerationFailed ? nil : ProcessGPU.sample(processes:records.map(\.id))
        let gpuElapsed = previousGPUTime.map { gpuAt - $0 } ?? 0
        for index in apps.indices where !apps[index].incomplete && !apps[index].members.isEmpty {
            let values = apps[index].members.map { ProcessGPU.rate(current:processGPU?[$0],previous:previousGPU?[$0],elapsed:gpuElapsed) }
            if values.allSatisfy({ $0 != nil }) { apps[index].gpu = values.compactMap { $0 }.reduce(0,+) }
        }
        previousGPU = processGPU; previousGPUTime = gpuAt
        let mapped = Grouping.assignments(processes: records, roots: roots)
        previousProcesses = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        previousTime = start; generation += 1
        let gpu = GPUCollector.sample()
        return Snapshot(generation: generation, timestamp: start, cpu: cpu, gpu: gpu,
            memory: raw.memory_error == 0 ? .value(raw.used_bytes) : .unavailable("Mach/sysctl:\(raw.memory_error)"),
            totalMemory: raw.total_bytes,
            swap: raw.swap_error == 0 ? .value(raw.swap_bytes) : .unavailable("sysctl:\(raw.swap_error)"),
            pressure: pressure, thermal: ProcessInfo.processInfo.thermalState.rawValue, apps: apps,
            unreadableProcesses: unreadable, unattributedProcesses: records.count - mapped.count,
            enumerationFailed: enumerationFailed, duration: Self.now - start)
    }
}
