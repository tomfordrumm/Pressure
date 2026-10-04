import XCTest
import CPressure
@testable import PressureCore

final class MetricsTests: XCTestCase {
    private func process(_ pid: Int32, _ start: UInt64 = 1, parent: Int32 = 1, path: String? = "/Apps/Browser.app/Contents/MacOS/Browser", cpu: UInt64? = 1_000_000_000, memory: UInt64? = 1024) -> ProcessRecord {
        ProcessRecord(id: ProcessID(pid: pid, startSeconds: start), parent: parent, uid: 501, path: path, cpuNanoseconds: cpu, footprint: memory)
    }
    private let root = AppRoot(pid: 10, bundlePath: "/Apps/Browser.app", name: "Browser", bundleID: "test.browser")
    func testMachTicksConversionOnAppleSiliconAndIntel() {
        // Live CP-01: getrusage 0.074575 seconds corresponded to 1,789,515 ticks at 125/3.
        XCTAssertEqual(pm_ticks_to_ns(1_789_515, 125, 3), 74_563_125)
        XCTAssertEqual(pm_ticks_to_ns(74_563_125, 1, 1), 74_563_125)
        XCTAssertEqual(pm_ticks_to_ns(UInt64.max, 125, 3), UInt64.max)
    }
    func testPIDReuseMissingCounterAndWakeDiscardCPU() {
        let old = process(10)
        XCTAssertNil(processCPU(current: process(10, 2), previous: old, elapsed: 2, cores: 8))
        XCTAssertNil(processCPU(current: process(10, cpu: nil), previous: old, elapsed: 2, cores: 8))
        XCTAssertNil(processCPU(current: process(10, cpu: 0), previous: old, elapsed: 2, cores: 8))
        XCTAssertNil(processCPU(current: process(10), previous: old, elapsed: 7, cores: 8))
        XCTAssertEqual(processCPU(current: process(10, cpu: 3_000_000_000), previous: old, elapsed: 2, cores: 8), 12.5)
    }
    func testSystemCounterResetAndInitialBaseline() {
        XCTAssertNil(CPUTicks(user: 1, system: 1, idle: 1).percent(since: CPUTicks(user: 2, system: 2, idle: 2)))
        XCTAssertNil(CPUTicks(user: 1, system: 1, idle: 1).percent(since: CPUTicks(user: 1, system: 1, idle: 1)))
        XCTAssertEqual(CPUTicks(user: 20, system: 10, idle: 70).percent(since: CPUTicks(user: 0, system: 0, idle: 0)), 30)
    }
    func testNestedHelpersReparentingAndPathBoundary() {
        let main = process(10), helper = process(11, 2, parent: 1, path: "/Apps/Browser.app/Contents/Frameworks/Helper.app/Contents/MacOS/Helper")
        let child = process(12, 3, parent: 10, path: "/usr/bin/worker")
        let lookalike = process(13, path: "/Apps/Browser.app.other/Contents/MacOS/Browser")
        let mapping = Grouping.assignments(processes: [main, helper, child, lookalike], roots: [root])
        XCTAssertEqual(mapping[helper.id], 10); XCTAssertEqual(mapping[child.id], 10)
        XCTAssertNil(mapping[lookalike.id]); XCTAssertEqual(mapping.count, 3)
    }
    func testConflictingAncestryAndReusedParentAreNotGuessed() {
        let secondRoot = AppRoot(pid: 20, bundlePath: "/Apps/Other.app", name: "Other", bundleID: "test.other")
        let other = process(20, path: "/Apps/Other.app/Contents/MacOS/Other")
        let conflict = process(11, 2, parent: 20)
        let orphan = process(12, 1, parent: 10, path: "/usr/bin/worker")
        let mapping = Grouping.assignments(processes: [process(10, 5), other, conflict, orphan], roots: [root, secondRoot])
        XCTAssertNil(mapping[conflict.id]); XCTAssertNil(mapping[orphan.id])
    }
    func testPartialReadDoesNotBecomeZeroOrOldTotal() {
        let main = process(10), denied = process(11, 2, parent: 10, cpu: nil, memory: nil)
        let result = Grouping.aggregate(processes: [main, denied], previous: [main.id:main], roots: [root], elapsed: 2, cores: 8, enumerationIncomplete: false)[0]
        XCTAssertTrue(result.incomplete); XCTAssertNil(result.cpu); XCTAssertNil(result.footprint)
        let missing = Grouping.aggregate(processes: [], previous: [main.id:main], roots: [root], elapsed: 2, cores: 8, enumerationIncomplete: false)[0]
        XCTAssertTrue(missing.incomplete); XCTAssertNil(missing.identity); XCTAssertNil(missing.footprint)
    }
    func testCollectorResetRestartsBaseline() {
        let collector = Collector()
        _ = collector.sample(roots: [])
        collector.reset()
        XCTAssertNil(collector.sample(roots: []).cpu.value)
    }
}
