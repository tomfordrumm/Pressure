import Foundation

public enum Grouping {
    static func contains(_ path: String, in bundle: String) -> Bool { path.hasPrefix(bundle + "/") }
    public static func assignments(processes: [ProcessRecord], roots: [AppRoot]) -> [ProcessID: Int32] {
        let byPID = Dictionary(processes.map { ($0.id.pid, $0) }, uniquingKeysWith: { first, _ in first })
        let validRoots = roots.filter { root in
            guard let process = byPID[root.pid], let path = process.path else { return false }
            return contains(path, in: root.bundlePath)
        }
        var result: [ProcessID: Int32] = [:]
        for process in processes {
            var candidates = Set<Int32>()
            if let path = process.path {
                for root in validRoots where contains(path, in: root.bundlePath) { candidates.insert(root.pid) }
            }
            var cursor = process
            var visited = Set<Int32>()
            while visited.insert(cursor.id.pid).inserted {
                for root in validRoots where root.pid == cursor.id.pid { candidates.insert(root.pid) }
                guard let parent = byPID[cursor.parent], parent.uid == process.uid,
                      parent.id.startSeconds < cursor.id.startSeconds ||
                        (parent.id.startSeconds == cursor.id.startSeconds && parent.id.startMicroseconds <= cursor.id.startMicroseconds)
                else { break }
                cursor = parent
            }
            // Conflicting path/ancestry or multiple running copies are not guessed.
            if candidates.count == 1 { result[process.id] = candidates.first! }
        }
        return result
    }

    public static func aggregate(processes: [ProcessRecord], previous: [ProcessID: ProcessRecord], roots: [AppRoot], elapsed: TimeInterval, cores: Int, enumerationIncomplete: Bool) -> [AppReading] {
        let mapping = assignments(processes: processes, roots: roots)
        return roots.map { root in
            let members = processes.filter { mapping[$0.id] == root.pid }
            let cpu = members.map { processCPU(current: $0, previous: previous[$0.id], elapsed: elapsed, cores: cores) }
            let memory = members.compactMap(\.footprint)
            let rootIdentity = members.first { $0.id.pid == root.pid }?.id
            let incomplete = enumerationIncomplete || rootIdentity == nil || members.contains { $0.path == nil || $0.footprint == nil }
            // Never present a lower bound as a complete sum.
            let totalCPU: Double? = !incomplete && !members.isEmpty && cpu.allSatisfy { $0 != nil } ? cpu.compactMap { $0 }.reduce(0, +) : nil
            let totalMemory: UInt64? = !incomplete && !members.isEmpty && memory.count == members.count ? memory.reduce(0, +) : nil
            return AppReading(root: root, identity: rootIdentity, members: members.map(\.id), cpu: totalCPU, footprint: totalMemory, incomplete: incomplete)
        }
    }
}
