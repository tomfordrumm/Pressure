import XCTest
@testable import PressureCore

final class ActionTests: XCTestCase {
    final class Handle: TerminationHandle {
        var validity: TargetValidity = .valid
        var hasExited = false
        var accepted = true
        var calls: [Bool] = []
        func validate() -> TargetValidity { validity }
        func request(force: Bool) -> Bool { calls.append(force); return accepted }
    }
    func testRequestIsNotExitAndCancellationNeverEscalates() {
        let handle = Handle()
        let action = TerminationSession(handle:handle)
        action.request(force:false,now:0)
        XCTAssertEqual(action.state,.requested)
        action.poll(now:10)
        XCTAssertEqual(action.state,.stillRunning)
        XCTAssertEqual(handle.calls,[false])
        handle.hasExited = true; action.poll(now:12)
        XCTAssertEqual(action.state,.exited)
    }
    func testChangedGoneForbiddenAndUnreadableTargetsNeverReceiveRequest() {
        for validity in [TargetValidity.changed,.exited,.forbidden,.unavailable] {
            let handle = Handle()
            let session = TerminationSession(handle:handle)
            handle.validity = validity // change while the confirmation is open
            session.request(force:true,now:0)
            XCTAssertEqual(session.state,.invalid(validity)); XCTAssertTrue(handle.calls.isEmpty)
        }
    }
    func testProtectedAndMissingIdentityAreNotEligible() {
        func reading(pid: Int32 = 99999, bundle: String = "test.app", path: String = "/Applications/Test.app", identified: Bool = true) -> AppReading {
            AppReading(root:AppRoot(pid:pid,bundlePath:path,name:"Test",bundleID:bundle),
                       identity:identified ? ProcessID(pid:pid,startSeconds:1) : nil,members:[],cpu:nil,footprint:nil,incomplete:true)
        }
        XCTAssertFalse(AppTerminationTarget.isEligible(reading(bundle:"com.apple.finder")))
        XCTAssertFalse(AppTerminationTarget.isEligible(reading(pid:ProcessInfo.processInfo.processIdentifier)))
        XCTAssertFalse(AppTerminationTarget.isEligible(reading(path:"/System/Library/CoreServices/Test.app")))
        XCTAssertFalse(AppTerminationTarget.isEligible(reading(identified:false)))
        XCTAssertTrue(AppTerminationTarget.isEligible(reading()),"Missing metrics alone do not forbid a verified target")
    }
    func testForceAndRefusalAreExplicit() {
        let handle = Handle(), other = Handle()
        let session = TerminationSession(handle:handle)
        session.request(force:true,now:0)
        XCTAssertEqual(handle.calls,[true]); XCTAssertTrue(other.calls.isEmpty)
        handle.accepted = false
        let rejected = TerminationSession(handle:handle)
        rejected.request(force:false,now:1)
        XCTAssertEqual(rejected.state,.rejected)
    }
}
