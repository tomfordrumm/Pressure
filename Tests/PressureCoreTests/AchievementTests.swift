import XCTest

@testable import PressureCore

final class AchievementTests: XCTestCase {
  func sample(_ t: Double, _ g: UInt64, _ score: Int?) -> (Snapshot, LoadAssessment?) {
    let s = Snapshot(
      generation: g, timestamp: t, cpu: .value(10), gpu: .value(0), memory: .value(1),
      totalMemory: 2, swap: .value(0), pressure: .value(.normal), thermal: 0, apps: [],
      unreadableProcesses: 0, unattributedProcesses: 0, enumerationFailed: false, duration: 0.01)
    return (
      s,
      score.map {
        LoadAssessment(
          score: $0, zone: $0 >= 8 ? .high : .normal, factor: .cpu, smoothedCPU: 10, smoothedGPU: 0)
      }
    )
  }
  @discardableResult func feed(
    _ a: inout AchievementAccumulator, _ t: Double, _ g: UInt64, _ score: Int?,
    date: Date = Date(timeIntervalSince1970: 100), version: Int = 2
  ) -> [AchievementAward] {
    let (s, v) = sample(t, g, score)
    return a.consume(s, assessment: v, now: t, date: date, version: version).1
  }
  func testOnlyEligiblePairsAndDuplicateGeneration() {
    for score in 0...10 {
      var a = AchievementAccumulator()
      feed(&a, 0, 1, score)
      feed(&a, 2, 2, score)
      feed(&a, 4, 2, score)
      feed(&a, 1, 1, score)
      XCTAssertEqual(a.progress.loadSeconds, score >= 8 ? 2 : 0)
      XCTAssertEqual(a.progress.idleSeconds, score == 1 ? 2 : 0)
    }
  }
  func testSleepGapsUnknownAndClockChanges() {
    var a = AchievementAccumulator()
    feed(&a, 0, 1, 8)
    feed(&a, 2, 2, 8)
    a.interrupt()
    feed(&a, 4, 3, 8)
    feed(&a, 1000, 4, 8)
    feed(&a, 1002, 5, nil)
    feed(&a, 1004, 6, 8)
    feed(&a, 1006, 7, 8, date: Date(timeIntervalSince1970: -1_000_000))
    feed(&a, 1008, 8, 8, date: Date(timeIntervalSince1970: 9_999_999_999))
    XCTAssertEqual(a.progress.loadSeconds, 6)
    feed(&a, 1010, 9, 8, version: 3)
    XCTAssertEqual(a.progress.loadSeconds, 6)
    let (s, v) = sample(1012, 10, 8)
    _ = a.consume(s, assessment: v, now: 1019)
    XCTAssertFalse(a.reliable)
    feed(&a, 1014, 11, 8)
    XCTAssertEqual(a.progress.loadSeconds, 6)
  }
  func testEveryThresholdAndSingleIssueAfterRestart() throws {
    var a = AchievementAccumulator()
    var generation: UInt64 = 0
    var t = 0.0
    var awards: [AchievementAward] = []
    // Test clocks only. No real load, real history, network, or production store.
    for score in [8, 1] {
      a.interrupt()
      for _ in 0...300000 {
        generation += 1
        awards += feed(&a, t, generation, score)
        t += 6
      }
    }
    XCTAssertEqual(awards.count, 12)
    XCTAssertEqual(Set(awards.map(\.id)).count, 12)
    XCTAssertEqual(a.progress.loadSeconds, 500 * 3600)
    XCTAssertEqual(a.progress.idleSeconds, 500 * 3600)
    var restarted = AchievementAccumulator(progress: a.progress)
    XCTAssertEqual(feed(&restarted, 0, 1, 8).count, 0)
    XCTAssertEqual(feed(&restarted, 2, 2, 8).count, 0)
    XCTAssertEqual(restarted.progress.awards, awards)
  }
  func testSafeStoreRecoveryAndMigration() throws {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: dir) }
    let store = ProgressStore(directory: dir)
    var p = try store.load()
    p.schemaVersion = 1
    p.loadSeconds = 3600
    p.awards = [
      AchievementAward(
        id: "historical-id", ruleVersion: 1, earnedAt: Date(timeIntervalSince1970: 10))
    ]
    try store.save(p)
    p.loadSeconds = 3602
    try store.save(p)
    let loaded = try ProgressStore(directory: dir).load()
    XCTAssertEqual(loaded.schemaVersion, 2)
    XCTAssertEqual(loaded.awards, p.awards)
    try Data("broken".utf8).write(to: store.file)
    let broken = ProgressStore(directory: dir)
    XCTAssertThrowsError(try broken.load())
    XCTAssertThrowsError(try broken.save(AchievementProgress()))
    XCTAssertEqual(try broken.restoreBackup().loadSeconds, 3600)
    XCTAssertTrue(
      try FileManager.default.contentsOfDirectory(atPath: dir.path).contains {
        $0.hasPrefix("achievements.damaged-")
      })
    try FileManager.default.removeItem(at: store.file)
    XCTAssertThrowsError(try ProgressStore(directory: dir).load())
  }
  func testCategoriesAndSeasonBoundaries() {
    XCTAssertEqual(
      HardwareClass(ramBytes: 16 * 1_073_741_824, chip: "Apple M1 Pro").category, "apple-pro-small")
    XCTAssertEqual(
      HardwareClass(ramBytes: 96 * 1_073_741_824, chip: "Apple M3 Max").category,
      "apple-max-ultra-large")
    XCTAssertNil(HardwareClass(ramBytes: 16 * 1_073_741_824, chip: "Apple M999").category)
    let parser = ISO8601DateFormatter()
    let monday = parser.date(from: "2026-10-05T00:00:00Z")!
    XCTAssertEqual(LeaderboardRules.seasonStart(monday), monday)
    XCTAssertEqual(
      LeaderboardRules.seasonStart(monday.addingTimeInterval(-0.001)),
      monday.addingTimeInterval(-604800))
  }
}
