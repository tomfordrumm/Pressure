import XCTest
@testable import PressureCore

final class DiagnosticLogTests: XCTestCase {
    func testActualAssessmentAndUnavailableReadingsArePreserved() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let log = DiagnosticLog(directory: directory)
        let snapshot = Snapshot(generation: 1, timestamp: 10, cpu: .value(23), gpu: .value(41), memory: .value(100), totalMemory: 200,
                                swap: .unavailable("denied"), pressure: .value(.warning), thermal: 0, apps: [],
                                unreadableProcesses: 2, unattributedProcesses: 3, enumerationFailed: false, duration: 0.02)
        var evaluator = LoadEvaluator()
        log.record(snapshot, assessment: evaluator.evaluate(snapshot, now: 10), now: 10)
        let data = try Data(contentsOf: directory.appendingPathComponent("diagnostics.jsonl"))
        let row = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(row["score"] as? Int, 6)
        XCTAssertEqual(row["factor"] as? String, "memory")
        XCTAssertEqual(row["smoothedCPUPercent"] as? Double, 23)
        XCTAssertEqual(row["gpuPercent"] as? Double, 41)
        XCTAssertEqual(row["smoothedGPUPercent"] as? Double, 41)
        XCTAssertTrue(row["gpuError"] is NSNull)
        XCTAssertEqual(row["policyVersion"] as? Int, 2)
        XCTAssertEqual(row["schemaVersion"] as? Int, 2)
        XCTAssertTrue(row["swapBytes"] is NSNull)
        XCTAssertEqual(row["swapError"] as? String, "denied")
    }
    func testRotationAndExpiryBoundStorage() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let start = Date()
        let log = DiagnosticLog(directory: directory, maxBytes: 1024, started: start, duration: 10)
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
        for _ in 0..<30 { log.event("sample", date: start) }
        log.event("sample", date: start.addingTimeInterval(11))
        let current = directory.appendingPathComponent("diagnostics.jsonl")
        let before = try Data(contentsOf: current)
        log.event("shouldNotWrite", date: start.addingTimeInterval(12))
        XCTAssertEqual(try Data(contentsOf: current), before)
        XCTAssertTrue(String(decoding: before, as: UTF8.self).contains("expired"))
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        XCTAssertEqual(files.count, 2)
        for file in files { XCTAssertLessThanOrEqual(try Data(contentsOf: file).count, 1024) }
    }
}
