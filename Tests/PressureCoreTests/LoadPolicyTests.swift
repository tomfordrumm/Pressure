import XCTest
@testable import PressureCore

final class LoadPolicyTests: XCTestCase {
    private func snapshot(_ cpu: Double? = 20, pressure: MemoryPressure? = .normal, gpu: Double? = 0, thermal: Int = 0, time: Double = 10, generation: UInt64 = 1, swap: UInt64? = 0) -> Snapshot {
        Snapshot(generation: generation, timestamp: time, cpu: cpu.map(Reading.value) ?? .unavailable("baseline"), gpu: gpu.map(Reading.value) ?? .unavailable("unsupported"), memory: .value(100), totalMemory: 200,
                 swap: swap.map(Reading.value) ?? .unavailable("denied"), pressure: pressure.map(Reading.value) ?? .unavailable("denied"),
                 thermal: thermal, apps: [], unreadableProcesses: 0, unattributedProcesses: 0, enumerationFailed: false, duration: 0.01)
    }
    func testRoundedColorBoundariesAndNoSwapPenalty() {
        for (cpu, expected, zone) in [(0.0,0,LoadZone.normal),(44.9,4,.normal),(45,5,.elevated),(74.9,7,.elevated),(75,8,.high),(100,10,.high)] {
            var evaluator = LoadEvaluator()
            let result = evaluator.evaluate(snapshot(cpu, swap: 40_000_000_000), now: 10)
            XCTAssertEqual(result?.score, expected); XCTAssertEqual(result?.zone, zone)
        }
        var evaluator = LoadEvaluator()
        XCTAssertEqual(evaluator.evaluate(snapshot(0, swap: nil), now: 10)?.score, 0)
    }
    func testPressureThermalAndTiePriority() {
        for (pressure,thermal,cpu,factor,score) in [
            (MemoryPressure.warning,0,60.0,LoadFactor.memory,6),
            (.warning,2,60,.thermal,7),
            (.normal,2,70,.thermal,7),(.critical,3,100,.memory,10),
            (.normal,3,20,.thermal,10),(.normal,1,20,.thermal,4)] {
            var evaluator = LoadEvaluator()
            let result = evaluator.evaluate(snapshot(cpu,pressure: pressure,thermal: thermal),now:10)
            XCTAssertEqual(result?.factor,factor); XCTAssertEqual(result?.score,score)
        }
    }
    func testSmoothingUsesTimeAndRepeatedRenderDoesNotAdvanceIt() {
        var evaluator = LoadEvaluator()
        _ = evaluator.evaluate(snapshot(0),now:10)
        let next = snapshot(100,time:12,generation:2)
        let score = evaluator.evaluate(next,now:12)!
        XCTAssertEqual(score.smoothedCPU,100*(1-exp(-0.2)),accuracy:0.00001)
        XCTAssertEqual(evaluator.evaluate(next,now:13)?.smoothedCPU,score.smoothedCPU)
        XCTAssertEqual(evaluator.evaluate(snapshot(100,time:16,generation:3),now:16)!.smoothedCPU,100*(1-exp(-0.6)),accuracy:0.00001)
    }
    func testMissingStaleAndWakeResetSmoothing() {
        var evaluator = LoadEvaluator()
        _ = evaluator.evaluate(snapshot(100),now:10)
        XCTAssertNil(evaluator.evaluate(snapshot(nil,time:12,generation:2),now:12))
        XCTAssertEqual(evaluator.evaluate(snapshot(0,time:14,generation:3),now:14)?.score,0)
        XCTAssertNil(evaluator.evaluate(snapshot(100,pressure:nil),now:10))
        XCTAssertNil(evaluator.evaluate(snapshot(100,thermal:99),now:10))
        XCTAssertNil(evaluator.evaluate(snapshot(.nan),now:10))
        XCTAssertNil(evaluator.evaluate(snapshot(100),now:17))
        XCTAssertNil(evaluator.evaluate(snapshot(100),now:9))
        _ = evaluator.evaluate(snapshot(100),now:10)
        XCTAssertEqual(evaluator.evaluate(snapshot(0,time:30,generation:2),now:30)?.score,0)
        evaluator.reset()
        XCTAssertEqual(evaluator.evaluate(snapshot(0),now:10)?.score,0)
    }
    private func app(_ id: Int32, cpu: Double?, memory: UInt64?) -> AppReading {
        AppReading(root: AppRoot(pid:id,bundlePath:"/app/\(id).app",name:"Same name",bundleID:"test.\(id)"),identity:ProcessID(pid:id,startSeconds:1),members:[],cpu:cpu,footprint:memory,incomplete:cpu == nil || memory == nil)
    }
    func testTopFiveUnknownValuesSecondaryKeyAndStableTies() {
        let apps = [app(1,cpu:nil,memory:1000),app(2,cpu:0,memory:nil),app(3,cpu:20,memory:10),app(4,cpu:20,memory:20),app(5,cpu:20,memory:20),app(6,cpu:10,memory:90)]
        XCTAssertEqual(AppRanking.top(apps,assessment:nil).map(\.root.pid),[4,5,3,6,2])
        var evaluator = LoadEvaluator()
        let memory = evaluator.evaluate(snapshot(20,pressure:.warning),now:10)
        XCTAssertEqual(AppRanking.top(apps,assessment:memory).map(\.root.pid),[1,6,4,5,3])
        XCTAssertEqual(AppRanking.top(apps.reversed(),assessment:nil).map(\.root.pid),[4,5,3,6,2])
        XCTAssertEqual(AppRanking.top([],assessment:nil).count,0)
        XCTAssertEqual(AppRanking.top([apps[0]],assessment:nil).count,1)
        let withoutExited = apps.filter { $0.root.pid != 4 }
        XCTAssertFalse(AppRanking.top(withoutExited,assessment:nil).contains { $0.root.pid == 4 })
    }
    func testThermalAndNormalZonesRankByCPU() {
        var evaluator = LoadEvaluator()
        XCTAssertEqual(AppRanking.factor(for:evaluator.evaluate(snapshot(0,thermal:3),now:10)),.cpu)
        evaluator.reset()
        XCTAssertEqual(AppRanking.factor(for:evaluator.evaluate(snapshot(0),now:10)),.cpu)
    }
    func testGPUCanDriveLoadAndHasDeclaredTiePriority() {
        for (gpu, expected) in [(44.9,4), (45,5), (74.9,7), (75,8), (100,10)] {
            var evaluator = LoadEvaluator()
            let result = evaluator.evaluate(snapshot(5, gpu:gpu),now:10)
            XCTAssertEqual(result?.score,expected)
            XCTAssertEqual(result?.factor,.gpu)
            XCTAssertEqual(AppRanking.factor(for:result),.cpu)
        }
        var evaluator = LoadEvaluator()
        XCTAssertEqual(evaluator.evaluate(snapshot(60,pressure:.warning,gpu:60),now:10)?.factor,.memory)
        evaluator.reset()
        XCTAssertEqual(evaluator.evaluate(snapshot(70,gpu:70,thermal:2),now:10)?.factor,.thermal)
        evaluator.reset()
        XCTAssertEqual(evaluator.evaluate(snapshot(80,gpu:80),now:10)?.factor,.gpu)
        evaluator.reset()
        XCTAssertEqual(evaluator.evaluate(snapshot(90,gpu:80),now:10)?.factor,.cpu)
    }
    func testGPUSmoothingMissingDataAndWake() {
        var evaluator = LoadEvaluator()
        _ = evaluator.evaluate(snapshot(0,gpu:0),now:10)
        let next = snapshot(0,gpu:100,time:12,generation:2)
        let result = evaluator.evaluate(next,now:12)!
        XCTAssertEqual(result.smoothedGPU,100*(1-exp(-0.2)),accuracy:0.00001)
        XCTAssertEqual(evaluator.evaluate(next,now:13)?.smoothedGPU,result.smoothedGPU)
        for gpu: Double? in [nil,.nan,.infinity,-1,101] {
            XCTAssertNil(evaluator.evaluate(snapshot(0,gpu:gpu,time:14,generation:3),now:14))
            XCTAssertEqual(evaluator.evaluate(snapshot(0,gpu:20,time:16,generation:4),now:16)?.smoothedGPU,20)
        }
        XCTAssertEqual(evaluator.evaluate(snapshot(0,gpu:80,time:30,generation:5),now:30)?.smoothedGPU,80)
        evaluator.reset()
        XCTAssertEqual(evaluator.evaluate(snapshot(0,gpu:0),now:10)?.score,0)
    }
}
