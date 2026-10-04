import Foundation
import IOKit

struct GPUClientID: Hashable {
    let registry: UInt64
    let api: String
    let index: Int
}
typealias GPUCounters = [GPUClientID: UInt64]

enum ProcessGPU {
    static func rate(current: GPUCounters?, previous: GPUCounters?, elapsed: TimeInterval) -> Double? {
        guard let current, let previous, elapsed > 0, elapsed <= LoadPolicy.staleAfter,
              Set(current.keys) == Set(previous.keys) else { return nil }
        var nanoseconds = 0.0
        for (client, value) in current {
            guard let old = previous[client], value >= old else { return nil }
            nanoseconds += Double(value - old)
        }
        let result = nanoseconds / 1_000_000_000 / elapsed * 100
        return result.isFinite ? result : nil // Concurrent queues can exceed 100%; do not silently clamp.
    }
    static func pid(_ creator: String) -> Int32? {
        guard creator.hasPrefix("pid "), let comma = creator.firstIndex(of: ","),
              let pid = Int32(creator[creator.index(creator.startIndex,offsetBy:4)..<comma]), pid > 0 else { return nil }
        return pid
    }
    static func counters(_ rows: [[String: Any]], registry: UInt64) -> GPUCounters? {
        var result: GPUCounters = [:]
        for (index,row) in rows.enumerated() {
            guard let api = row["API"] as? String, !api.isEmpty,
                  let number = row["accumulatedGPUTime"] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite,
                  number.doubleValue >= 0, number.doubleValue < Double(Int64.max),
                  number.doubleValue.rounded() == number.doubleValue else { return nil }
            result[GPUClientID(registry:registry,api:api,index:index)] = number.uint64Value
        }
        return result
    }

    /// Only complete, supported AGX scans permit an absent client to mean zero AGX GPU time.
    static func sample(processes: [ProcessID]) -> [ProcessID: GPUCounters]? {
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,IOServiceMatching("IOAccelerator"),&accelerators) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(accelerators) }
        let identities = Dictionary(processes.map { ($0.pid,$0) },uniquingKeysWith:{first,_ in first})
        var result = Dictionary(processes.map { ($0,GPUCounters()) },uniquingKeysWith:{first,_ in first})
        var found = false
        while case let accelerator = IOIteratorNext(accelerators), accelerator != 0 {
            defer { IOObjectRelease(accelerator) }
            var name = [CChar](repeating:0,count:128)
            guard IOObjectGetClass(accelerator,&name) == KERN_SUCCESS else { return nil }
            let className = String(cString:name)
            guard className.hasPrefix("AGXAccelerator") else { return nil }
            found = true
            var children: io_iterator_t = 0
            guard IORegistryEntryCreateIterator(accelerator,kIOServicePlane,IOOptionBits(kIORegistryIterateRecursively),&children) == KERN_SUCCESS else { return nil }
            defer { IOObjectRelease(children) }
            while case let child = IOIteratorNext(children), child != 0 {
                defer { IOObjectRelease(child) }
                guard IOObjectConformsTo(child,"AGXDeviceUserClient") != 0 else { continue }
                guard let creator = IORegistryEntryCreateCFProperty(child,"IOUserClientCreator" as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() as? String,
                      let pid = pid(creator) else { return nil }
                guard let identity = identities[pid], result[identity] != nil else { continue }
                var registry: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(child,&registry) == KERN_SUCCESS,
                      let rows = IORegistryEntryCreateCFProperty(child,"AppUsage" as CFString,kCFAllocatorDefault,0)?.takeRetainedValue() as? [[String:Any]],
                      let counters = counters(rows,registry:registry) else {
                    result.removeValue(forKey:identity); continue
                }
                result[identity]?.merge(counters,uniquingKeysWith:{first,_ in first})
            }
            guard IOIteratorIsValid(children) != 0 else { return nil }
        }
        return found && IOIteratorIsValid(accelerators) != 0 ? result : nil
    }
}
