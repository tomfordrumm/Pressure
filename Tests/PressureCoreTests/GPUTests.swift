import XCTest
@testable import PressureCore

final class GPUTests: XCTestCase {
    func testDriverValuesAndUnsupportedStatistics() {
        // AGX live probe on 2026-09-30 returned 57, 52 and 62 through this numeric key.
        for percent in [0, 57, 52, 62, 100] {
            XCTAssertEqual(GPUCollector.utilization(["Device Utilization %": percent]).value, Double(percent))
        }
        // Alternate driver key is based on the Stats source, not a live Intel/AMD check.
        XCTAssertEqual(GPUCollector.utilization(["GPU Activity(%)": 25]).value, 25)
        for value: Any in [true, "57", -1, 101, Double.nan, Double.infinity] {
            XCTAssertNil(GPUCollector.utilization(["Device Utilization %": value]).value)
        }
        XCTAssertNil(GPUCollector.utilization([:]).value)
    }

    func testMultipleDevicesUseMaximumAndNeverHideUnknownDevices() {
        XCTAssertEqual(GPUCollector.maximum([.value(30), .value(80)]).value, 80)
        XCTAssertEqual(GPUCollector.maximum([.value(0), .value(0)]).value, 0)
        XCTAssertNil(GPUCollector.maximum([]).value)
        XCTAssertNil(GPUCollector.maximum([.value(30), .unavailable("unsupported")]).value)
        XCTAssertNil(GPUCollector.maximum([.value(.nan)]).value)
    }
}
