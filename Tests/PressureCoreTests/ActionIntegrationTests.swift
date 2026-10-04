import XCTest
import AppKit
@testable import PressureCore

/// Opt in only with the disposable app produced by build-action-fixture.sh.
@MainActor
final class ActionIntegrationTests: XCTestCase {
    func testRealNormalCancelledAndForcedExit() async throws {
        guard let path = ProcessInfo.processInfo.environment["PRESSURE_ACTION_FIXTURE"] else {
            throw XCTSkip("Disposable fixture not requested")
        }
        let bundle = try XCTUnwrap(Bundle(path:path))
        XCTAssertEqual(bundle.bundleIdentifier,"local.pressure.action-fixture")
        guard bundle.bundleIdentifier == "local.pressure.action-fixture" else { return }
        func launch(document: Bool) async throws -> NSRunningApplication {
            let config = NSWorkspace.OpenConfiguration()
            config.createsNewApplicationInstance = true
            config.arguments = document ? ["--document","--auto-cancel"] : []
            let app = try await NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:path),configuration:config)
            try await Task.sleep(nanoseconds:500_000_000)
            return app
        }
        func target(_ app: NSRunningApplication) throws -> AppTerminationTarget {
            let snapshot = Collector().sample(roots:Collector.appRoots())
            let reading = try XCTUnwrap(snapshot.apps.first { $0.root.pid == app.processIdentifier })
            return AppTerminationTarget(reading)
        }
        func waitForExit(_ session: TerminationSession) async throws {
            for _ in 0..<50 {
                try await Task.sleep(nanoseconds:100_000_000)
                session.poll(now:Collector.now)
                if session.state == .exited { return }
            }
            XCTFail("The controlled fixture did not exit")
        }
        let normal = try await launch(document:false)
        defer { if !normal.isTerminated { normal.forceTerminate() } }
        let old = try target(normal)
        XCTAssertEqual(old.validate(),.valid)
        let action = TerminationSession(handle:old)
        action.request(force:false,now:Collector.now)
        XCTAssertEqual(action.state,.requested)
        try await waitForExit(action)
        let document = try await launch(document:true)
        defer { if !document.isTerminated { document.forceTerminate() } }
        XCTAssertEqual(old.validate(),.exited,"Old retained instance must never address the restarted app")
        let current = try target(document)
        let cancelled = TerminationSession(handle:current)
        cancelled.request(force:false,now:Collector.now)
        XCTAssertEqual(cancelled.state,.requested)
        try await Task.sleep(nanoseconds:1_500_000_000)
        XCTAssertFalse(document.isTerminated,"Cancelling the fixture's save dialog must keep it open")
        cancelled.poll(now:Collector.now+10)
        XCTAssertEqual(cancelled.state,.stillRunning)
        let forced = TerminationSession(handle:current)
        forced.request(force:true,now:Collector.now)
        XCTAssertEqual(forced.state,.requested)
        try await waitForExit(forced)
    }
}
