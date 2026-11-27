import XCTest
import AppKit
@testable import PressureCore
@testable import PressureUI

final class SystemHistoryTests: XCTestCase {
    @MainActor
    func testAccessibleHistoryDistinguishesPercentagesCategoriesAndMissingData() {
        _ = NSApplication.shared
        var history = SystemHistory()
        history.record(sample(1,2,pressure:.normal),now:2)
        history.record(sample(2,4,pressure:.warning),now:4)
        let language = InterfaceLanguage(russian:false)
        let cpu = HistoryChart(tint:.systemBlue,language:language,value:{$0.cpu})
        cpu.update(history.samples,now:7,label:"CPU history")
        XCTAssertTrue((cpu.accessibilityValue() as? String)?.contains("50.0%") == true)
        let pressure = HistoryChart(tint:.systemGreen,category:.memoryPressure,language:language,value:{ HistoryPlot.pressureLevel($0.pressure) })
        pressure.update(history.samples,now:7,label:"Memory pressure history")
        let description = pressure.accessibilityValue() as? String ?? ""
        XCTAssertTrue(description.contains("normal 1"))
        XCTAssertTrue(description.contains("elevated 1"))
        XCTAssertFalse(description.contains("%"))
        cpu.update([],now:7,label:"CPU history")
        XCTAssertEqual(cpu.accessibilityValue() as? String,"No available measurements yet.")
    }
    private func sample(_ generation:UInt64,_ time:TimeInterval,cpu:Double = 50,gpu:Double = 20,
                        memory:UInt64 = 8,pressure:MemoryPressure = .normal,thermal:Int = 0) -> Snapshot {
        Snapshot(generation:generation,timestamp:time,cpu:.value(cpu),gpu:.value(gpu),memory:.value(memory),
                 totalMemory:16,swap:.value(0),pressure:.value(pressure),thermal:thermal,apps:[],
                 unreadableProcesses:0,unattributedProcesses:0,enumerationFailed:false,duration:0)
    }
    @MainActor
    func testThermalHistoryKeepsFourCategoriesAndBreaksAtInvalidStates() {
        _ = NSApplication.shared
        var history = SystemHistory()
        for (index,thermal) in [0,1,2,3,99,0].enumerated() {
            let time = Double(index * 2 + 2)
            history.record(sample(UInt64(index + 1),time,thermal:thermal),now:time)
        }
        XCTAssertEqual(history.samples.compactMap(\.thermal),[0,1,2,3,0])
        XCTAssertNil(history.samples[4].thermal)
        let paths = HistoryPlot.segments(history.samples,now:12,value:{ HistoryPlot.thermalLevel($0.thermal) })
        XCTAssertEqual(paths.map(\.count),[4,1])
        XCTAssertEqual(paths[0].map(\.y),[0.125,0.375,0.625,0.875])
        XCTAssertNil(HistoryPlot.thermalLevel(-1))
        XCTAssertNil(HistoryPlot.thermalLevel(4))
        let chart = HistoryChart(tint:.systemGreen,category:.thermal,language:InterfaceLanguage(russian:false),value:{ HistoryPlot.thermalLevel($0.thermal) })
        chart.update(history.samples,now:15,label:"Thermal history")
        let summary = chart.accessibilityValue() as? String ?? ""
        XCTAssertTrue(summary.contains("Normal 2"))
        for category in ["Elevated 1","High 1","Critical 1"] { XCTAssertTrue(summary.contains(category)) }
        XCTAssertFalse(summary.contains("%")); XCTAssertFalse(summary.contains("°"))
        history.prune(now:82)
        XCTAssertTrue(history.samples.isEmpty)
        history.record(sample(7,84,thermal:3),now:84)
        history.reset()
        XCTAssertTrue(history.samples.isEmpty)
    }
    func testWindowCapacityDuplicatesAndExpiryWithoutNewSamples() {
        var history = SystemHistory()
        for generation in 1...300 { history.record(sample(UInt64(generation),Double(generation*2)),now:Double(generation*2)) }
        XCTAssertEqual(history.samples.count,35)
        XCTAssertEqual(history.samples.first?.timestamp,532)
        history.record(sample(300,600),now:600)
        history.record(sample(300,602),now:602)
        XCTAssertEqual(history.samples.last?.timestamp,600)
        XCTAssertLessThanOrEqual(history.samples.count,SystemHistory.capacity)
        history.prune(now:670)
        XCTAssertTrue(history.samples.isEmpty,"No new sample is needed to expire old history")
        for generation in 1...100 { history.record(sample(UInt64(generation),700 + Double(generation)/100),now:701) }
        XCTAssertEqual(history.samples.count,SystemHistory.capacity)
    }
    func testUnavailableChannelsNeverBecomeZeroAndPressureIsIndependent() {
        var history = SystemHistory()
        history.record(sample(1,2,cpu:.nan,gpu:101,memory:17,pressure:.warning),now:2)
        XCTAssertNil(history.samples[0].cpu)
        XCTAssertNil(history.samples[0].gpu)
        XCTAssertNil(history.samples[0].memoryFraction)
        XCTAssertEqual(history.samples[0].pressure,.warning)
        history.record(sample(2,4,cpu:0,gpu:0,memory:0,pressure:.critical),now:4)
        XCTAssertEqual(history.samples[1].cpu,0)
        XCTAssertEqual(history.samples[1].memoryFraction,0)
        XCTAssertEqual(history.samples[1].pressure,.critical,"RAM usage never determines pressure")
    }
    func testSleepResetAndStaleSamplesCannotReviveHistory() {
        var history = SystemHistory()
        history.record(sample(1,2),now:2)
        history.reset()
        history.record(sample(1,2),now:20)
        XCTAssertTrue(history.samples.isEmpty)
        history.record(sample(1,22),now:22)
        XCTAssertEqual(history.samples.count,1)
        history.prune(now:.nan)
        XCTAssertTrue(history.samples.isEmpty)
    }
    func testPlotUsesElapsedTimeAndBreaksAtUnknownValuesAndGaps() {
        var history = SystemHistory()
        for (generation,time,cpu) in [(1,2.0,20.0),(2,4.0,Double.nan),(3,6.0,30.0),(4,16.0,40.0)] {
            history.record(sample(UInt64(generation),time,cpu:cpu),now:time)
        }
        let paths = HistoryPlot.segments(history.samples,now:16,value:{$0.cpu})
        XCTAssertEqual(paths.count,3)
        XCTAssertEqual(paths.map(\.count),[1,1,1],"A gap is not a fabricated connecting line")
        XCTAssertEqual(paths[0][0].x,46.0/60,accuracy:0.00001)
        XCTAssertEqual(paths[2][0].x,1)
        XCTAssertTrue(HistoryPlot.segments(history.samples,now:100,value:{$0.cpu}).isEmpty)
        XCTAssertEqual(HistoryPlot.pressureLevel(.normal),0.15)
        XCTAssertEqual(HistoryPlot.pressureLevel(.warning),0.5)
        XCTAssertNil(HistoryPlot.pressureLevel(nil))
    }
}
