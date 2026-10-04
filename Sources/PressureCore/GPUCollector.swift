import Foundation
import IOKit

/// Driver statistics are optional. Never turn a missing device or property into idle GPU.
enum GPUCollector {
    static func sample() -> Reading<Double> {
        var iterator: io_iterator_t = 0
        let status = IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &iterator)
        guard status == KERN_SUCCESS else { return .unavailable("IOKit:\(status)") }
        defer { IOObjectRelease(iterator) }
        var devices: [Reading<Double>] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            guard let property = IORegistryEntryCreateCFProperty(service, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue(),
                  let statistics = property as? [String: Any] else {
                devices.append(.unavailable("GPU:statisticsUnavailable")); continue
            }
            devices.append(utilization(statistics))
        }
        return maximum(devices)
    }

    static func utilization(_ statistics: [String: Any]) -> Reading<Double> {
        // Primary key verified on AGX; alternate key is driver-specific, source-backed for Intel/AMD.
        guard let raw = statistics["Device Utilization %"] ?? statistics["GPU Activity(%)"],
              let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return .unavailable("GPU:utilizationUnavailable")
        }
        let percent = number.doubleValue
        guard percent.isFinite, (0...100).contains(percent) else { return .unavailable("GPU:invalidPercent") }
        return .value(percent)
    }

    static func maximum(_ devices: [Reading<Double>]) -> Reading<Double> {
        guard !devices.isEmpty else { return .unavailable("GPU:noDevices") }
        var maximum = 0.0
        for device in devices {
            guard let percent = device.value, percent.isFinite, (0...100).contains(percent) else {
                return .unavailable("GPU:incompleteDevices")
            }
            maximum = max(maximum, percent)
        }
        return .value(maximum)
    }
}
