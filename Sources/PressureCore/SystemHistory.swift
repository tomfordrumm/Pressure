import Foundation

/// System metrics only. No process identities, persistence or network representation.
public struct SystemHistorySample {
    public let timestamp: TimeInterval
    public let cpu: Double?
    public let gpu: Double?
    public let memoryFraction: Double?
    public let pressure: MemoryPressure?
    public let thermal: Int?
}

public struct SystemHistory {
    public static let duration: TimeInterval = 60
    public static let presentationDelay: TimeInterval = 3
    public static let retentionDuration = duration + presentationDelay + LoadPolicy.staleAfter
    public static let capacity = Int(ceil(retentionDuration / LoadPolicy.interval)) + 1
    public private(set) var samples: [SystemHistorySample] = []
    private var lastGeneration: UInt64?
    public init() {}
    public mutating func reset() { samples.removeAll(keepingCapacity:true); lastGeneration = nil }
    public mutating func prune(now:TimeInterval) {
        guard now.isFinite else { reset(); return }
        samples.removeAll { $0.timestamp < now - Self.retentionDuration || $0.timestamp > now }
    }
    public mutating func record(_ snapshot:Snapshot,now:TimeInterval) {
        prune(now:now)
        guard !snapshot.isStale(now:now) else { return }
        if let last = samples.last {
            if snapshot.timestamp == last.timestamp { return }
            if snapshot.timestamp < last.timestamp { reset() }
            else if lastGeneration == snapshot.generation { return }
        }
        func percent(_ reading:Reading<Double>) -> Double? {
            guard let value = reading.value, value.isFinite, (0...100).contains(value) else { return nil }
            return value / 100
        }
        let memory = snapshot.memory.value.flatMap { value -> Double? in
            guard snapshot.totalMemory > 0, value <= snapshot.totalMemory else { return nil }
            return Double(value) / Double(snapshot.totalMemory)
        }
        samples.append(SystemHistorySample(timestamp:snapshot.timestamp,cpu:percent(snapshot.cpu),
                                           gpu:percent(snapshot.gpu),memoryFraction:memory,pressure:snapshot.pressure.value,
                                           thermal:(0...3).contains(snapshot.thermal) ? snapshot.thermal : nil))
        lastGeneration = snapshot.generation
        samples.removeAll { $0.timestamp < now - Self.retentionDuration }
        if samples.count > Self.capacity { samples.removeFirst(samples.count - Self.capacity) }
    }
}
