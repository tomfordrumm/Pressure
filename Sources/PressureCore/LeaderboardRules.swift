import Darwin
import Foundation

public struct HardwareClass: Codable, Equatable {
  public let ramBytes: UInt64
  public let chip: String
  public static let version = 1
  public init(ramBytes: UInt64, chip: String) {
    self.ramBytes = ramBytes
    self.chip = chip
  }
  public var category: String? {
    let family: String
    if chip.range(of: "^Apple M[1-5]( Pro| Max| Ultra)?$", options: .regularExpression) != nil {
      family =
        chip.hasSuffix("Pro")
        ? "apple-pro"
        : (chip.hasSuffix("Max") || chip.hasSuffix("Ultra")) ? "apple-max-ultra" : "apple-base"
    } else if chip.hasPrefix("Intel(R)") {
      family = "intel"
    } else {
      return nil
    }
    guard ramBytes >= 4 * 1_073_741_824, ramBytes <= 2_048 * 1_073_741_824 else { return nil }
    return family + "-"
      + (ramBytes <= 16 * 1_073_741_824
        ? "small" : ramBytes <= 48 * 1_073_741_824 ? "medium" : "large")
  }
  public static func current() -> HardwareClass {
    var size = 0
    guard sysctlbyname("machdep.cpu.brand_string", nil, &size, nil, 0) == 0, size > 0, size < 512
    else { return HardwareClass(ramBytes: ProcessInfo.processInfo.physicalMemory, chip: "") }
    var bytes = [CChar](repeating: 0, count: size)
    guard sysctlbyname("machdep.cpu.brand_string", &bytes, &size, nil, 0) == 0 else {
      return HardwareClass(ramBytes: ProcessInfo.processInfo.physicalMemory, chip: "")
    }
    return HardwareClass(
      ramBytes: ProcessInfo.processInfo.physicalMemory, chip: String(cString: bytes))
  }
}
public enum LeaderboardRules {
  public static let offlineWindow: Double = 48 * 3600
  public static func seasonStart(_ date: Date) -> Date {
    var calendar = Calendar(identifier: .iso8601)
    calendar.timeZone = TimeZone(secondsFromGMT: 0)!
    return calendar.dateInterval(of: .weekOfYear, for: date)!.start
  }
}
