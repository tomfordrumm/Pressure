import Foundation

public enum Reading<T> {
    case value(T)
    case unavailable(String)
    public var value: T? { if case .value(let value) = self { return value }; return nil }
}
public enum MemoryPressure: Int32 { case normal = 1, warning = 2, critical = 4 }
public struct ProcessID: Hashable {
    public let pid: Int32
    public let startSeconds, startMicroseconds: UInt64
    public init(pid: Int32, startSeconds: UInt64, startMicroseconds: UInt64 = 0) {
        self.pid = pid; self.startSeconds = startSeconds; self.startMicroseconds = startMicroseconds
    }
}
public struct ProcessRecord {
    public let id: ProcessID
    public let parent: Int32
    public let uid: UInt32
    public let path: String?
    public let cpuNanoseconds: UInt64?
    public let footprint: UInt64?
    public init(id: ProcessID, parent: Int32, uid: UInt32, path: String?, cpuNanoseconds: UInt64?, footprint: UInt64?) {
        self.id = id; self.parent = parent; self.uid = uid; self.path = path
        self.cpuNanoseconds = cpuNanoseconds; self.footprint = footprint
    }
}
public struct AppRoot {
    public let pid: Int32
    public let bundlePath: String
    public let name: String
    public let bundleID: String
    public init(pid: Int32, bundlePath: String, name: String, bundleID: String) {
        self.pid = pid; self.bundlePath = bundlePath; self.name = name; self.bundleID = bundleID
    }
}
public struct AppReading {
    public let root: AppRoot
    public let identity: ProcessID?
    public let members: [ProcessID]
    public let cpu: Double?
    public let footprint: UInt64?
    public let incomplete: Bool
    public var gpu: Double? = nil
}
public struct Snapshot {
    public let generation: UInt64
    public let timestamp: TimeInterval
    public let cpu: Reading<Double>
    public let gpu: Reading<Double>
    public let memory: Reading<UInt64>
    public let totalMemory: UInt64
    public let swap: Reading<UInt64>
    public let pressure: Reading<MemoryPressure>
    public let thermal: Int
    public let apps: [AppReading]
    public let unreadableProcesses: Int
    public let unattributedProcesses: Int
    public let enumerationFailed: Bool
    public let duration: TimeInterval
    public func isStale(now: TimeInterval) -> Bool { !now.isFinite || !timestamp.isFinite || now < timestamp || now - timestamp > LoadPolicy.staleAfter }
}

public struct CPUTicks {
    public let user, system, idle, nice: UInt64
    public init(user: UInt64, system: UInt64, idle: UInt64, nice: UInt64 = 0) {
        self.user = user; self.system = system; self.idle = idle; self.nice = nice
    }
    public func percent(since old: CPUTicks) -> Double? {
        let current = [user, system, idle, nice], previous = [old.user, old.system, old.idle, old.nice]
        guard zip(current, previous).allSatisfy({ $0 >= $1 }) else { return nil }
        let delta = zip(current, previous).map { Double($0 - $1) }
        let total = delta.reduce(0, +)
        return total > 0 ? (delta[0] + delta[1] + delta[3]) / total * 100 : nil
    }
}

public func processCPU(current: ProcessRecord, previous: ProcessRecord?, elapsed: TimeInterval, cores: Int) -> Double? {
    guard let previous, current.id == previous.id, elapsed > 0, elapsed <= LoadPolicy.staleAfter, cores > 0,
          let now = current.cpuNanoseconds, let old = previous.cpuNanoseconds, now >= old else { return nil }
    let value = Double(now - old) / 1_000_000_000 / elapsed / Double(cores) * 100
    return value.isFinite && value <= 100.5 ? min(value, 100) : nil
}
