import Foundation

/// D-003, version 2. Sampling and score parameters have one owner.
public enum LoadPolicy {
    public static let version = 2
    public static let interval: TimeInterval = 2
    public static let staleAfter: TimeInterval = 3 * interval
    public static let cpuTimeConstant: TimeInterval = 10
    public static let gpuTimeConstant: TimeInterval = 10
    public static let topCount = 5
}
public enum LoadZone { case normal, elevated, high }
public enum LoadFactor { case cpu, gpu, memory, thermal }
public struct LoadAssessment {
    public let score: Int
    public let zone: LoadZone
    public let factor: LoadFactor
    public let smoothedCPU: Double
    public let smoothedGPU: Double
}

/// Consumes each snapshot once; presenting the panel must never advance smoothing.
public struct LoadEvaluator {
    private var lastGeneration: UInt64?
    private var lastTimestamp: TimeInterval?
    private var filteredCPU: Double?
    private var filteredGPU: Double?
    private var cached: LoadAssessment?
    public init() {}
    public mutating func reset() {
        lastGeneration = nil; lastTimestamp = nil; filteredCPU = nil; filteredGPU = nil; cached = nil
    }
    public mutating func evaluate(_ snapshot: Snapshot, now: TimeInterval) -> LoadAssessment? {
        guard !snapshot.isStale(now: now), let cpu = snapshot.cpu.value,
              cpu.isFinite, (0...100).contains(cpu), let gpu = snapshot.gpu.value,
              gpu.isFinite, (0...100).contains(gpu), let pressure = snapshot.pressure.value,
              (0...3).contains(snapshot.thermal) else { reset(); return nil }
        if lastGeneration == snapshot.generation, lastTimestamp == snapshot.timestamp { return cached }
        let elapsed = lastTimestamp.map { snapshot.timestamp - $0 }
        if let elapsed, elapsed > 0, elapsed <= LoadPolicy.staleAfter, let previous = filteredCPU, let previousGPU = filteredGPU {
            filteredCPU = previous + (1 - exp(-elapsed / LoadPolicy.cpuTimeConstant)) * (cpu - previous)
            filteredGPU = previousGPU + (1 - exp(-elapsed / LoadPolicy.gpuTimeConstant)) * (gpu - previousGPU)
        } else { filteredCPU = cpu; filteredGPU = gpu }
        lastGeneration = snapshot.generation; lastTimestamp = snapshot.timestamp
        let memoryScore: Double
        switch pressure { case .normal: memoryScore = 0; case .warning: memoryScore = 6; case .critical: memoryScore = 10 }
        let thermalScore = [0.0, 4, 7, 10][snapshot.thermal]
        let cpuScore = filteredCPU! / 10
        let gpuScore = filteredGPU! / 10
        // Strict comparison preserves the declared tie priority: memory > thermal > GPU > CPU.
        var factor = LoadFactor.memory, maximum = memoryScore
        if thermalScore > maximum { factor = .thermal; maximum = thermalScore }
        if gpuScore > maximum { factor = .gpu; maximum = gpuScore }
        if cpuScore > maximum { factor = .cpu; maximum = cpuScore }
        let score = min(10, max(0, Int(maximum.rounded())))
        let zone: LoadZone = score <= 4 ? .normal : score <= 7 ? .elevated : .high
        let result = LoadAssessment(score: score, zone: zone, factor: factor, smoothedCPU: filteredCPU!, smoothedGPU: filteredGPU!)
        cached = result
        return result
    }
}

public enum AppSort: Int { case memory, cpu, gpu }
public enum AppRanking {
    public static func factor(for assessment: LoadAssessment?) -> LoadFactor {
        guard let assessment, assessment.zone != .normal else { return .cpu }
        return assessment.factor == .memory ? .memory : .cpu
    }
    public static func top(_ apps: [AppReading], assessment: LoadAssessment?) -> [AppReading] {
        top(apps, by:factor(for:assessment) == .memory ? .memory : .cpu)
    }
    public static func top(_ apps: [AppReading], by mode: AppSort) -> [AppReading] {
        func compare<T: Comparable>(_ a: T?, _ b: T?) -> Int {
            switch (a,b) {
            case let (a?,b?): return a == b ? 0 : a > b ? -1 : 1
            case (_?,nil): return -1
            case (nil,_?): return 1
            case (nil,nil): return 0
            }
        }
        func cpu(_ app: AppReading) -> Double? {
            guard let value = app.cpu, value.isFinite, value >= 0 else { return nil }; return value
        }
        func gpu(_ app: AppReading) -> Double? {
            guard let value = app.gpu, value.isFinite, value >= 0 else { return nil }; return value
        }
        let candidates = mode == .gpu ? apps.filter { gpu($0) != nil } : apps
        return Array(candidates.sorted { a,b in
            let memoryOrder = compare(a.footprint, b.footprint), cpuOrder = compare(cpu(a), cpu(b))
            let primary = mode == .memory ? memoryOrder : mode == .gpu ? compare(gpu(a),gpu(b)) : cpuOrder
            if primary != 0 { return primary < 0 }
            let secondary = mode == .memory ? cpuOrder : memoryOrder
            if secondary != 0 { return secondary < 0 }
            if a.root.bundlePath != b.root.bundlePath { return a.root.bundlePath < b.root.bundlePath }
            if a.root.bundleID != b.root.bundleID { return a.root.bundleID < b.root.bundleID }
            if a.root.pid != b.root.pid { return a.root.pid < b.root.pid }
            let aStart = a.identity?.startSeconds ?? 0, bStart = b.identity?.startSeconds ?? 0
            if aStart != bStart { return aStart < bStart }
            return (a.identity?.startMicroseconds ?? 0) < (b.identity?.startMicroseconds ?? 0)
        }.prefix(LoadPolicy.topCount))
    }
}
