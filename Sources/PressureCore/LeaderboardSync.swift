import Foundation
import Security

public enum PressureKeychain {
  private static let service = "local.pressure.leaderboard.v1"
  public static func read(_ account: String) -> String? {
    let q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: account, kSecReturnData as String: true,
      kSecMatchLimit as String: kSecMatchLimitOne,
    ]
    var result: CFTypeRef?
    guard SecItemCopyMatching(q as CFDictionary, &result) == errSecSuccess,
      let data = result as? Data
    else { return nil }
    return String(data: data, encoding: .utf8)
  }
  public static func write(_ value: String?, account: String) throws {
    let q: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    guard let value else {
      let status = SecItemDelete(q as CFDictionary)
      if status != errSecSuccess && status != errSecItemNotFound {
        throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
      }
      return
    }
    let data = Data(value.utf8)
    let status = SecItemUpdate(q as CFDictionary, [kSecValueData as String: data] as CFDictionary)
    if status == errSecItemNotFound {
      var add = q
      add[kSecValueData as String] = data
      add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
      let result = SecItemAdd(add as CFDictionary, nil)
      if result != errSecSuccess { throw NSError(domain: NSOSStatusErrorDomain, code: Int(result)) }
    } else if status != errSecSuccess {
      throw NSError(domain: NSOSStatusErrorDomain, code: Int(status))
    }
  }
}
public struct LeaderboardPacket: Codable, Equatable {
  public var device: String
  public var id = UUID().uuidString.lowercased()
  public var start, end, load, idle: Int64
  public var ruleVersion = 1, policyVersion = 2, classificationVersion = 1
  public var isValid: Bool {
    UUID(uuidString: device) != nil && UUID(uuidString: id) != nil && start >= 0
      && end <= 4_102_444_800_000 && end > start && end - start <= 900000 && load >= 0 && idle >= 0
      && load <= 900000 && idle <= 900000 && load + idle <= end - start && ruleVersion == 1
      && policyVersion == 2 && classificationVersion == 1
  }
}
public struct LeaderboardOutbox: Codable {
  public var schemaVersion = 1
  public var participating = false
  public var device: String
  public var nickname = ""
  public var category = ""
  public var hardware: HardwareClass
  public var packets: [LeaderboardPacket] = []
  public var draft: LeaderboardPacket?
  public var rejectedCount: Int?
  public var lastRejection: String?
  public init(device: String, hardware: HardwareClass) {
    self.device = device
    self.hardware = hardware
  }
}
public struct LeaderboardBatcher {
  private var anchor: (server: Int64, uptime: Double)?
  private var lastObservedEnd: Double?
  private var lastServerEnd: Int64?
  public private(set) var current: LeaderboardPacket?
  public init() {}
  public func needsAnchor(now: Double) -> Bool {
    anchor.map { now - $0.uptime >= 3600 || now < $0.uptime } ?? true
  }
  public mutating func sealIfAged(now: Double) -> LeaderboardPacket? {
    guard let anchor, let current,
      Double(anchor.server) / 1000 + now - anchor.uptime - Double(current.start) / 1000 >= 900
    else { return nil }
    return seal()
  }
  public func canRecord(now: Double) -> Bool {
    guard let anchor, now.isFinite else { return false }
    return now >= anchor.uptime && now - anchor.uptime <= LeaderboardRules.offlineWindow
  }
  // A failed refresh leaves the old anchor intact. Never move already stamped time backwards.
  @discardableResult
  public mutating func setAnchor(server: Int64, uptime: Double) -> Bool {
    guard uptime.isFinite, server >= 0, server <= 4_102_444_800_000,
      server >= (lastServerEnd ?? 0)
    else { return false }
    anchor = (server, uptime)
    return true
  }
  public mutating func interrupt() -> LeaderboardPacket? {
    defer {
      current = nil
      anchor = nil
      lastObservedEnd = nil
    }
    return current
  }
  public mutating func seal() -> LeaderboardPacket? {
    defer { current = nil }
    return current
  }
  public mutating func append(_ interval: ObservedInterval, device: String) -> [LeaderboardPacket] {
    guard let anchor, interval.start.isFinite, interval.end.isFinite,
      interval.end > interval.start, interval.end - interval.start <= 6,
      interval.start >= anchor.uptime, canRecord(now: interval.end),
      interval.start >= (lastObservedEnd ?? interval.start)
    else { return [] }
    let start = anchor.server + Int64(((interval.start - anchor.uptime) * 1000).rounded(.up))
    let end = anchor.server + Int64(((interval.end - anchor.uptime) * 1000).rounded(.down))
    guard end > start, start >= (lastServerEnd ?? start) else { return [] }
    lastObservedEnd = interval.end
    lastServerEnd = end
    var out: [LeaderboardPacket] = []
    var position = start
    while position < end {
      let boundary =
        Int64(
          LeaderboardRules.seasonStart(Date(timeIntervalSince1970: Double(position) / 1000))
            .timeIntervalSince1970 * 1000) + 604_800_000
      let stop = min(end, boundary)
      if let c = current,
        position < c.end || stop - c.start > 900000
          || Int64(
            LeaderboardRules.seasonStart(Date(timeIntervalSince1970: Double(c.start) / 1000))
              .timeIntervalSince1970 * 1000) != boundary - 604_800_000
      {
        out.append(c)
        current = nil
      }
      if current == nil {
        current = LeaderboardPacket(device: device, start: position, end: stop, load: 0, idle: 0)
      }
      current!.end = stop
      if interval.track == .load {
        current!.load += stop - position
      } else {
        current!.idle += stop - position
      }
      if stop == boundary || current!.end - current!.start >= 898000 {
        out.append(current!)
        current = nil
      }
      position = stop
    }
    return out
  }
}
public enum PressureAPI {
  public static let base = URL(string: "https://pressure-api.yhub.net")!
  public struct Failure: Error {
    public let status: Int
    public let code: String
    public init(status: Int, code: String) {
      self.status = status
      self.code = code
    }
  }
  public static func request(_ path: String, body: [String: Any]? = nil, token: String? = nil)
    async throws -> [String: Any]
  {
    var request = URLRequest(url: URL(string: path, relativeTo: base)!.absoluteURL)
    request.timeoutInterval = 20
    request.httpMethod = body == nil ? "GET" : "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    if let token { request.setValue("Bearer " + token, forHTTPHeaderField: "Authorization") }
    if let body { request.httpBody = try JSONSerialization.data(withJSONObject: body) }
    let (data, response) = try await URLSession.shared.data(for: request)
    guard let http = response as? HTTPURLResponse else { throw Failure(status: 0, code: "network") }
    let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    guard (200..<300).contains(http.statusCode) else {
      throw Failure(
        status: http.statusCode, code: json["error"] as? String ?? "platform_unavailable")
    }
    return json
  }
}
