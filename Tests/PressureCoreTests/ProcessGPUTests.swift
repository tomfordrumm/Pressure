import XCTest
@testable import PressureCore

final class ProcessGPUTests: XCTestCase {
    private let client = GPUClientID(registry:1,api:"Metal",index:0)
    func testObservedNanosecondDeltaAndOverlappingQueues() {
        // Live own-process probe: counter grew by 3,223,958 for three short Metal commands.
        XCTAssertEqual(ProcessGPU.rate(current:[client:3_223_958],previous:[client:0],elapsed:2)!,0.1611979,accuracy:0.000001)
        XCTAssertEqual(ProcessGPU.rate(current:[:],previous:[:],elapsed:2),0)
        let second = GPUClientID(registry:2,api:"GL/CL",index:0)
        XCTAssertEqual(ProcessGPU.rate(current:[client:2_000_000_000,second:1_000_000_000],previous:[client:0,second:0],elapsed:2),150)
    }
    func testNewGoneResetMissingAndSleepAreNotSpikes() {
        XCTAssertNil(ProcessGPU.rate(current:[client:100],previous:nil,elapsed:2))
        XCTAssertNil(ProcessGPU.rate(current:nil,previous:[:],elapsed:2))
        XCTAssertNil(ProcessGPU.rate(current:[client:100],previous:[:],elapsed:2))
        XCTAssertNil(ProcessGPU.rate(current:[:],previous:[client:100],elapsed:2))
        XCTAssertNil(ProcessGPU.rate(current:[client:10],previous:[client:100],elapsed:2))
        for elapsed in [0,-1,7,Double.nan] { XCTAssertNil(ProcessGPU.rate(current:[:],previous:[:],elapsed:elapsed)) }
        let old = ProcessID(pid:10,startSeconds:1), restarted = ProcessID(pid:10,startSeconds:2)
        let previous: [ProcessID: GPUCounters] = [old:[client:0]]
        XCTAssertNil(ProcessGPU.rate(current:[client:100],previous:previous[restarted],elapsed:2))
    }
    func testDriverShapeAndCreatorParsingDoNotInventValues() {
        XCTAssertEqual(ProcessGPU.pid("pid 10, example"),10)
        for value in ["10","pid -1, example","pid 0, example","pid x, example"] { XCTAssertNil(ProcessGPU.pid(value)) }
        XCTAssertEqual(ProcessGPU.counters([["API":"Metal","accumulatedGPUTime":3_223_958]],registry:1)?[client],3_223_958)
        for value: Any in [true,"123",-1,Double.nan,1.5] {
            XCTAssertNil(ProcessGPU.counters([["API":"Metal","accumulatedGPUTime":value]],registry:1))
        }
        XCTAssertNil(ProcessGPU.counters([["API":"Metal"]],registry:1))
    }
    func testExplicitResourceRankingDoesNotFollowOverallScore() {
        func app(_ id:Int32, cpu:Double, gpu:Double?, memory:UInt64) -> AppReading {
            var app = AppReading(root:AppRoot(pid:id,bundlePath:"/app/\(id)",name:"App",bundleID:"test.\(id)"),identity:ProcessID(pid:id,startSeconds:1),members:[],cpu:cpu,footprint:memory,incomplete:false)
            app.gpu = gpu; return app
        }
        let apps = [app(1,cpu:30,gpu:1,memory:1),app(2,cpu:20,gpu:150,memory:2),app(3,cpu:10,gpu:nil,memory:3)]
        XCTAssertEqual(AppRanking.top(apps,by:.cpu).map(\.root.pid),[1,2,3])
        XCTAssertEqual(AppRanking.top(apps,by:.memory).map(\.root.pid),[3,2,1])
        XCTAssertEqual(AppRanking.top(apps,by:.gpu).map(\.root.pid),[2,1])
        XCTAssertTrue(AppRanking.top([apps[2]],by:.gpu).isEmpty)
    }
}
