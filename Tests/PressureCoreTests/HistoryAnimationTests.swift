import XCTest
import AppKit
@testable import PressureCore
@testable import PressureUI

@MainActor
final class HistoryAnimationTests: XCTestCase {
    private func sample(_ generation:UInt64,_ time:TimeInterval,cpu:Double = 50,thermal:Int = 0) -> Snapshot {
        Snapshot(generation:generation,timestamp:time,cpu:.value(cpu),gpu:.value(20),memory:.value(8),totalMemory:16,
                 swap:.value(0),pressure:.value(.warning),thermal:thermal,apps:[],unreadableProcesses:0,
                 unattributedProcesses:0,enumerationFailed:false,duration:0)
    }
    private func matureHistory() -> SystemHistory {
        var history = SystemHistory()
        for index in 0...50 { history.record(sample(UInt64(index+1),Double(index*2),cpu:Double(index % 10)*10),now:Double(index*2)) }
        return history
    }
    func testTimelineMovesBetweenTicksAndNeverRewindsOnRepeatedRender() {
        var clock = HistoryMotionClock()
        clock.update(now:60,uptime:100,continuous:false)
        XCTAssertEqual(clock.time(at:101)-SystemHistory.presentationDelay,58,accuracy:0.0001)
        let beforeTick = clock.time(at:102)
        clock.update(now:62,uptime:102,continuous:true)
        XCTAssertEqual(clock.time(at:102),beforeTick,accuracy:0.0001)
        clock.update(now:60,uptime:103,continuous:true)
        XCTAssertEqual(clock.time(at:103),63)
        clock.update(now:0,uptime:104,continuous:false)
        XCTAssertEqual(clock.time(at:104),0)
    }
    func testNewPacketDoesNotMoveEitherBoundaryOrRestartTheVisibleCurve() throws {
        _ = NSApplication.shared
        var history = matureHistory()
        let chart = HistoryChart(tint:.systemBlue,value:{$0.cpu})
        chart.update(history.samples,now:100,label:"CPU"); chart.setMotionEnabled(true)
        // A packet for t=102 arrives 400 ms late. The buffered frontier is still t=99.4.
        chart.presentFrame(at:99.4)
        let before = chart.presentedSegments
        history.record(sample(52,102,cpu:65),now:102.4)
        chart.update(history.samples,now:102.4,label:"CPU")
        XCTAssertEqual(chart.presentationTime,99.4)
        XCTAssertEqual(chart.presentedSegments,before,"Receiving the next sample must not move/reveal any visible old pixels")
        let path = try XCTUnwrap(chart.presentedSegments.last)
        XCTAssertEqual(path.first?.x,0)
        XCTAssertEqual(path.last?.x,1)
        chart.presentFrame(at:99.5)
        let next = try XCTUnwrap(chart.presentedSegments.last)
        XCTAssertEqual(next.first?.x,0); XCTAssertEqual(next.last?.x,1)
        XCTAssertNotEqual(next.last?.y,path.last?.y,"The frontier evolves between packets")
    }
    func testFlatThermalHasNoLeftOrRightHoleAcrossHundredsOfFrames() throws {
        _ = NSApplication.shared
        var history = matureHistory()
        let chart = HistoryChart(tint:.systemGreen,category:.thermal,value:{HistoryPlot.thermalLevel($0.thermal)})
        chart.update(history.samples,now:100,label:"Thermal"); chart.setMotionEnabled(true)
        for tick in 0..<10 {
            let now = Double(100 + tick*2)
            if tick > 0 {
                history.record(sample(UInt64(51+tick),now),now:now)
                chart.update(history.samples,now:now,label:"Thermal")
            }
            for frame in 0..<60 {
                chart.presentFrame(at:now + Double(frame)/30 - SystemHistory.presentationDelay)
                let path = try XCTUnwrap(chart.presentedSegments.first)
                XCTAssertEqual(path.first?.x,0,"Keep the predecessor until its edge leaves the viewport")
                XCTAssertEqual(path.last?.x,1,"A known future neighbor must feed the right edge continuously")
                XCTAssertTrue(path.allSatisfy { $0.y == 0.125 })
            }
        }
    }
    func testClippingInterpolatesOnlyContinuousValuesAndKeepsCategorySteps() throws {
        var history = SystemHistory()
        history.record(sample(1,0,cpu:0,thermal:0),now:0)
        history.record(sample(2,2,cpu:100,thermal:3),now:2)
        let continuous = try XCTUnwrap(HistoryPlot.segments(history.samples,now:1,value:{$0.cpu}).first)
        XCTAssertEqual(continuous.last,NSPoint(x:1,y:0.5))
        let stepped = try XCTUnwrap(HistoryPlot.segments(history.samples,now:1,stepped:true,value:{HistoryPlot.thermalLevel($0.thermal)}).first)
        XCTAssertEqual(stepped.last,NSPoint(x:1,y:0.125))
        let atChange = try XCTUnwrap(HistoryPlot.segments(history.samples,now:2,stepped:true,value:{HistoryPlot.thermalLevel($0.thermal)}).first)
        XCTAssertEqual(atChange.last?.y,0.875)
        XCTAssertEqual(history.samples.compactMap(\.cpu),[0,1],"Clipped pixels are never written back as samples")
    }
    func testBoundaryNeighborsDoNotBridgeUnknownsOrExtrapolate() throws {
        var history = SystemHistory()
        history.record(sample(1,0,cpu:20),now:0); history.record(sample(2,4,cpu:80),now:4)
        let leftCut = try XCTUnwrap(HistoryPlot.segments(history.samples,now:62,value:{$0.cpu}).first)
        XCTAssertEqual(leftCut.first,NSPoint(x:0,y:0.5))
        XCTAssertLessThan(try XCTUnwrap(leftCut.last?.x),1,"Never extend a value into unknown future time")
        var missing = SystemHistory()
        missing.record(sample(1,0,cpu:20),now:0)
        missing.record(sample(2,2,cpu:.nan),now:2)
        missing.record(sample(3,4,cpu:80),now:4)
        let paths = HistoryPlot.segments(missing.samples,now:62,value:{$0.cpu})
        XCTAssertEqual(paths.map(\.count),[1])
        XCTAssertGreaterThan(try XCTUnwrap(paths.first?.first?.x),0,"A genuine gap remains a gap")
    }
    func testFrameChangesOnlyPresentationAndReducedMotionFreezesIt() {
        _ = NSApplication.shared
        let history = matureHistory()
        let chart = HistoryChart(tint:.systemBlue,value:{$0.cpu})
        chart.frame = NSRect(x:0,y:0,width:240,height:40)
        chart.update(history.samples,now:100,label:"CPU"); chart.setMotionEnabled(true)
        let recorded = chart.samples.map(\.timestamp), accessibility = chart.accessibilityValue() as? String
        let ink = (chart.inkLayer.sublayers ?? []).map(ObjectIdentifier.init)
        for index in 0..<60 { chart.presentFrame(at:97 + Double(index)/30) }
        XCTAssertEqual((chart.inkLayer.sublayers ?? []).map(ObjectIdentifier.init),ink,"Frames must reuse cached paths")
        XCTAssertNil(chart.inkLayer.animationKeys(),"Incoming packets must not restart Core Animation sequences")
        XCTAssertEqual(chart.markerLayer.position.x,238,accuracy:0.001,"The frontier stays pinned to the right edge")
        XCTAssertEqual(chart.samples.map(\.timestamp),recorded)
        XCTAssertEqual(chart.accessibilityValue() as? String,accessibility,"Frames do not mutate or announce AX data")
        chart.setMotionEnabled(false)
        let stopped = chart.presentationTime
        chart.presentFrame(at:110)
        XCTAssertEqual(chart.presentationTime,stopped)
        XCTAssertEqual(stopped,97)
        XCTAssertTrue(chart.markerLayer.isHidden)
    }
    func testPanelOwnsOneSharedDisplayLinkAndStopsItWhenHiddenSleepingOrStale() throws {
        _ = NSApplication.shared
        let panel = LoadPanel(), data = sample(1,2)
        var history = SystemHistory(); history.record(data,now:2)
        panel.render(data,assessment:nil,now:2,history:history.samples)
        func charts(_ view:NSView) -> [HistoryChart] { (view as? HistoryChart).map { [$0] } ?? view.subviews.flatMap(charts) }
        let all = charts(panel.view)
        XCTAssertEqual(all.count,5); XCTAssertNil(panel.chartDisplayLink)
        panel.viewDidAppear()
        let allowed = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        XCTAssertEqual(panel.chartDisplayLink != nil,allowed)
        XCTAssertTrue(all.allSatisfy { $0.motionEnabled == allowed })
        XCTAssertEqual(Set(all.map(\.presentationTime)).count,1,"All charts share a single frame timestamp")
        panel.render(data,assessment:nil,now:2,sleeping:true,history:history.samples)
        XCTAssertNil(panel.chartDisplayLink); XCTAssertTrue(all.allSatisfy { !$0.motionEnabled })
        panel.render(data,assessment:nil,now:20,history:history.samples)
        XCTAssertNil(panel.chartDisplayLink)
        panel.viewDidDisappear(); XCTAssertNil(panel.chartDisplayLink)
    }
    func testVisibleDisplayLinkActuallyAdvancesBetweenMeasurementPackets() async throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["PRESSURE_TEST_DESKTOP"] == "1", "Requires a visible desktop")
        _ = NSApplication.shared
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            throw XCTSkip("The user's Reduce Motion setting intentionally disables display-link animation")
        }
        let panel = LoadPanel()
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:LoadPanel.size),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false; window.contentViewController = panel
        let history = matureHistory()
        panel.render(sample(51,100),assessment:nil,now:100,history:history.samples)
        window.center()
        window.level = .floating
        window.orderFrontRegardless()
        panel.viewDidAppear()
        defer { panel.viewDidDisappear(); window.close() }
        XCTAssertNotNil(panel.chartDisplayLink)
        func charts(_ view:NSView) -> [HistoryChart] { (view as? HistoryChart).map { [$0] } ?? view.subviews.flatMap(charts) }
        let all = charts(panel.view)
        let before = try XCTUnwrap(all.first?.presentationTime)
        try await Task.sleep(nanoseconds:250_000_000)
        let after = try XCTUnwrap(all.first?.presentationTime)
        XCTAssertGreaterThan(after-before,0.05,"The real NSView display link must produce frames without another render/sample")
        XCTAssertLessThan(after-before,1)
        XCTAssertEqual(Set(all.map(\.presentationTime)).count,1)
        XCTAssertTrue(all.allSatisfy { $0.samples.last?.timestamp == 100 },"No measurement packet arrived during the frames")
    }
}
