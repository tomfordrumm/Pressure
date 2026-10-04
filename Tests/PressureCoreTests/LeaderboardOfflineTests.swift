import XCTest

@testable import PressureCore
@testable import PressureUI

@MainActor
final class LeaderboardOfflineTests: XCTestCase {
  private let server: Int64 = 1_791_158_400_000  // Monday UTC

  private func drain(_ controller: LeaderboardController) async {
    for _ in 0..<10_000 {
      if !controller.isRefreshing { return }
      await Task.yield()
    }
    XCTFail("Refresh did not finish")
  }

  private func read(_ controller: LeaderboardController, _ directory: URL) throws
    -> LeaderboardOutbox
  {
    controller.flush()
    return try JSONDecoder().decode(
      LeaderboardOutbox.self,
      from: Data(contentsOf: directory.appendingPathComponent("leaderboard-outbox.json")))
  }

  func testControllerOfflineBeyondHourReconnectAndLostAcknowledgement() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var clock = 0.0
    var online = false
    var loseAcknowledgement = true
    var attempts: [LeaderboardPacket] = []
    var accepted: [String: LeaderboardPacket] = [:]
    var state = LeaderboardOutbox(device: UUID().uuidString, hardware: .current())
    state.participating = true
    let controller = LeaderboardController(
      directory: directory, state: state, token: "test-only",
      now: { clock },
      request: { [self] path, body, _ in
        guard online else { throw URLError(.notConnectedToInternet) }
        if path.contains("health") { return ["serverTime": server + Int64(clock * 1000)] }
        if path.contains("submit") {
          let packet = try JSONDecoder().decode(
            LeaderboardPacket.self,
            from: JSONSerialization.data(withJSONObject: body!))
          attempts.append(packet)
          if let prior = accepted[packet.id] { XCTAssertEqual(prior, packet) }
          accepted[packet.id] = packet
          if loseAcknowledgement {
            loseAcknowledgement = false
            throw URLError(.networkConnectionLost)
          }
        }
        return ["rows": [], "serverTime": server + Int64(clock * 1000)]
      })
    controller.setAnchor(["serverTime": server])
    controller.accept(.init(start: 0, end: 2, track: .load))
    clock = 3601
    controller.refresh()
    await drain(controller)
    controller.accept(.init(start: 3601, end: 3603, track: .load))
    clock = 7201
    controller.refresh()
    await drain(controller)
    controller.accept(.init(start: 7201, end: 7203, track: .idle))
    let offline = try read(controller, directory)
    XCTAssertEqual(
      (offline.packets + [offline.draft].compactMap { $0 }).reduce(0) { $0 + $1.load + $1.idle },
      6000)

    clock = 8103
    online = true
    controller.refresh()  // Server writes, response is lost.
    await drain(controller)
    let failed = try read(controller, directory)
    XCTAssertEqual(failed.packets.count, 3)
    for _ in 0..<3 {
      controller.refresh()
      await drain(controller)
    }
    XCTAssertEqual(attempts[0], attempts[1])
    XCTAssertEqual(accepted.count, 3)
    XCTAssertEqual(accepted.values.reduce(0) { $0 + $1.load + $1.idle }, 6000)
    XCTAssertTrue(try read(controller, directory).packets.isEmpty)
    let ordered = accepted.values.sorted { $0.start < $1.start }
    XCTAssertTrue(zip(ordered, ordered.dropFirst()).allSatisfy { $0.end <= $1.start })
    XCTAssertTrue(ordered.allSatisfy(\.isValid))
  }

  func testExpiryPrunesBacklogAndSleepRestartRequireFreshAnchor() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var clock = 0.0
    var state = LeaderboardOutbox(device: UUID().uuidString, hardware: .current())
    state.participating = true
    let offline: (String, [String: Any]?, String?) async throws -> [String: Any] = { _, _, _ in
      throw URLError(.notConnectedToInternet)
    }
    let controller = LeaderboardController(
      directory: directory, state: state, token: "test-only", now: { clock }, request: offline)
    controller.setAnchor(["serverTime": server])
    controller.accept(.init(start: 0, end: 2, track: .load))
    clock = 172800
    controller.accept(.init(start: clock - 2, end: clock, track: .idle))
    clock += 2
    controller.accept(.init(start: clock - 2, end: clock, track: .load))
    var saved = try read(controller, directory)
    XCTAssertEqual(saved.packets.reduce(0) { $0 + $1.load }, 2000)
    XCTAssertEqual(saved.draft?.idle, 2000)
    XCTAssertEqual(saved.draft?.load, 0)
    controller.setAnchor(["serverTime": server + Int64(clock * 1000)])
    controller.accept(.init(start: clock, end: clock + 2, track: .idle))
    saved = try read(controller, directory)
    XCTAssertTrue(saved.packets.isEmpty)  // The oldest packet passed the 48h send window.
    XCTAssertEqual(saved.draft?.idle, 4000)
    controller.interrupt()  // Sleep: no baseline or anchor survives.
    controller.accept(.init(start: clock + 2, end: clock + 4, track: .load))
    saved = try read(controller, directory)
    XCTAssertNil(saved.draft)
    XCTAssertEqual(saved.packets.reduce(0) { $0 + $1.idle }, 4000)
    let restarted = LeaderboardController(
      directory: directory, state: saved, token: "test-only", now: { clock }, request: offline)
    restarted.accept(.init(start: clock + 4, end: clock + 6, track: .load))
    restarted.refresh()
    await drain(restarted)
    XCTAssertEqual(try read(restarted, directory).packets, saved.packets)
  }

  func testInFlightHealthCannotRestoreAnchorAfterSleep() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    var state = LeaderboardOutbox(device: UUID().uuidString, hardware: .current())
    state.participating = true
    var response: CheckedContinuation<[String: Any], Error>?
    let controller = LeaderboardController(
      directory: directory, state: state, token: "test-only", now: { 4000 },
      request: { _, _, _ in
        try await withCheckedThrowingContinuation { response = $0 }
      })
    controller.refresh()
    while response == nil { await Task.yield() }
    controller.interrupt()
    response?.resume(returning: ["serverTime": server])
    await drain(controller)
    controller.accept(.init(start: 4000, end: 4002, track: .load))
    let saved = try read(controller, directory)
    XCTAssertNil(saved.draft)
    XCTAssertTrue(saved.packets.isEmpty)
  }

  func testNoConsentNeverRecordsOrCallsTransport() throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    let state = LeaderboardOutbox(device: UUID().uuidString, hardware: .current())
    let controller = LeaderboardController(
      directory: directory, state: state, token: "test-only", now: { 0 },
      request: { _, _, _ in
        XCTFail("No consent must mean no request")
        return [:]
      })
    controller.setAnchor(["serverTime": server])
    controller.accept(.init(start: 0, end: 2, track: .load))
    controller.refresh()
    XCTAssertFalse(controller.pending)
    XCTAssertFalse(controller.isRefreshing)
    XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
  }
  func testIsolatedSessionCanJoinAndLeaveWithoutProductionCredentials() async throws {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: directory) }
    let state = LeaderboardOutbox(device: UUID().uuidString, hardware: .current())
    var calls: [String] = []
    let controller = LeaderboardController(
      directory: directory, state: state, token: nil, now: { 0 },
      request: { [self] path, _, token in
        calls.append(path)
        if path.contains("auth/login") { return ["token": "local-test-session"] }
        XCTAssertEqual(token, "local-test-session")
        return [
          "serverTime": server, "category": state.hardware.category!,
          "recoveryCode": "test-recovery", "rows": [],
        ]
      })
    controller.join(
      email: "local@example.invalid", password: "fixture-only", nickname: "Fixture", register: false
    )
    await drain(controller)
    XCTAssertTrue(controller.participating)
    XCTAssertEqual(controller.recoveryCode, "test-recovery")
    controller.leave()
    for _ in 0..<1000 {
      if calls.contains("/api/auth/logout") { break }
      await Task.yield()
    }
    XCTAssertTrue(calls.contains("/index.php?action=leave"))
    XCTAssertTrue(calls.contains("/api/auth/logout"))
    XCTAssertFalse(controller.participating)
    XCTAssertEqual(controller.recoveryCode, "")
  }
}
