import XCTest

@testable import PressureCore

final class LeaderboardTests: XCTestCase {
  func testNoAnchorNoPreJoinAndSeasonSplit() {
    var b = LeaderboardBatcher()
    XCTAssertTrue(
      b.append(ObservedInterval(start: 0, end: 2, track: .load), device: "test").isEmpty)
    let monday = ISO8601DateFormatter().date(from: "2026-10-05T00:00:00Z")!.timeIntervalSince1970
    b.setAnchor(server: Int64(monday * 1000) - 3000, uptime: 10)
    XCTAssertTrue(
      b.append(ObservedInterval(start: 8, end: 10, track: .load), device: "test").isEmpty)
    let sealed = b.append(ObservedInterval(start: 10, end: 16, track: .load), device: "test")
    XCTAssertEqual(sealed.count, 1)
    XCTAssertEqual(sealed[0].load, 3000)
    XCTAssertEqual(b.current?.load, 3000)
    XCTAssertEqual(sealed[0].end, Int64(monday * 1000))
    XCTAssertEqual(b.current?.start, Int64(monday * 1000))
  }
  func testGapsSleepAndBoundedOfflineWindow() {
    var b = LeaderboardBatcher()
    b.setAnchor(server: 1_000_000_000, uptime: 0)
    _ = b.append(ObservedInterval(start: 0, end: 2, track: .idle), device: "test")
    _ = b.append(ObservedInterval(start: 100, end: 102, track: .load), device: "test")
    let first = b.interrupt()
    XCTAssertEqual(first?.idle, 2000)
    XCTAssertEqual(first?.load, 2000)
    XCTAssertTrue(
      b.append(ObservedInterval(start: 102, end: 104, track: .load), device: "test").isEmpty)
    XCTAssertNil(b.current)
    b.setAnchor(server: 1_000_000_000, uptime: 0)
    _ = b.append(ObservedInterval(start: 172800, end: 172802, track: .load), device: "test")
    XCTAssertNil(b.current)
  }
  func testSparseObservationFlushAndAnchorRefresh() {
    var b = LeaderboardBatcher()
    b.setAnchor(server: 1_000_000_000, uptime: 0)
    _ = b.append(ObservedInterval(start: 0, end: 2, track: .idle), device: "test")
    XCTAssertNil(b.sealIfAged(now: 899))
    XCTAssertEqual(b.sealIfAged(now: 900)?.idle, 2000)
    XCTAssertFalse(b.needsAnchor(now: 3599))
    XCTAssertTrue(b.needsAnchor(now: 3600))
    let invalid = LeaderboardPacket(
      device: UUID().uuidString, id: UUID().uuidString, start: Int64.min, end: Int64.max, load: 0,
      idle: 0)
    XCTAssertFalse(invalid.isValid)
  }
  func testBatchMaximumAndStableRetries() throws {
    var b = LeaderboardBatcher()
    b.setAnchor(server: 1_000_000_000, uptime: 0)
    var packets: [LeaderboardPacket] = []
    for t in stride(from: 0.0, to: 2000.0, by: 2) {
      packets += b.append(ObservedInterval(start: t, end: t + 2, track: .load), device: "test")
    }
    if let last = b.seal() { packets.append(last) }
    XCTAssertEqual(packets.reduce(0) { $0 + $1.load }, 2_000_000)
    XCTAssertTrue(packets.allSatisfy { $0.end - $0.start <= 900000 })
    let encoded = try JSONEncoder().encode(packets)
    XCTAssertEqual(try JSONDecoder().decode([LeaderboardPacket].self, from: encoded), packets)
  }
  func testContinuousTwoHourOfflineAndReanchorNeverOverlap() {
    var batcher = LeaderboardBatcher()
    let server: Int64 = 1_791_158_400_000
    let device = UUID().uuidString
    batcher.setAnchor(server: server, uptime: 0)
    var packets: [LeaderboardPacket] = []
    for t in stride(from: 0.0, to: 7200.0, by: 6) {
      // An advisory refresh being due must not invalidate the anchor.
      if t >= 3600 { XCTAssertTrue(batcher.needsAnchor(now: t)) }
      packets += batcher.append(.init(start: t, end: t + 6, track: .load), device: device)
    }
    XCTAssertTrue(batcher.canRecord(now: 7200))
    XCTAssertFalse(batcher.setAnchor(server: server + 7_199_000, uptime: 7200))
    XCTAssertTrue(batcher.setAnchor(server: server + 7_200_000, uptime: 7200))
    packets += batcher.append(.init(start: 7200, end: 7206, track: .idle), device: device)
    // Replayed or overlapping intervals must never create another packet.
    packets += batcher.append(.init(start: 7200, end: 7206, track: .idle), device: device)
    packets += batcher.append(.init(start: 7204, end: 7210, track: .idle), device: device)
    if let last = batcher.seal() { packets.append(last) }
    XCTAssertEqual(packets.reduce(0) { $0 + $1.load }, 7_200_000)
    XCTAssertEqual(packets.reduce(0) { $0 + $1.idle }, 6000)
    XCTAssertTrue(packets.allSatisfy(\.isValid))
    XCTAssertTrue(zip(packets, packets.dropFirst()).allSatisfy { $0.end <= $1.start })
  }

  func testInvalidObservationsAndAnchorExpiryDoNotInventTime() {
    var batcher = LeaderboardBatcher()
    let device = UUID().uuidString
    batcher.setAnchor(server: 1_791_158_400_000, uptime: 0)
    for interval in [
      ObservedInterval(start: 0, end: 60, track: .load),
      .init(start: .nan, end: 2, track: .load),
      .init(start: 0, end: .infinity, track: .load),
      .init(start: 2, end: 1, track: .load),
    ] {
      XCTAssertTrue(batcher.append(interval, device: device).isEmpty)
      XCTAssertNil(batcher.current)
    }
    XCTAssertTrue(batcher.canRecord(now: 172800))
    XCTAssertFalse(batcher.canRecord(now: 172800.001))
    XCTAssertFalse(batcher.canRecord(now: -1))
    _ = batcher.append(.init(start: 172798, end: 172800, track: .idle), device: device)
    _ = batcher.append(.init(start: 172800, end: 172802, track: .load), device: device)
    XCTAssertEqual(batcher.current?.idle, 2000)
    XCTAssertEqual(batcher.current?.load, 0)
  }
}
