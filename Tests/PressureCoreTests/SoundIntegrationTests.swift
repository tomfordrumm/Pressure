import XCTest
import AppKit
@testable import PressureCore
@testable import PressureUI

@MainActor
final class SoundIntegrationTests: XCTestCase {
    func testRealLaunchRoutingAndBundledPlayback() async throws {
        guard let fixture = ProcessInfo.processInfo.environment["PRESSURE_ACTION_FIXTURE"],
              let resources = ProcessInfo.processInfo.environment["PRESSURE_SOUND_RESOURCES"] else {
            throw XCTSkip("Disposable fixture and sound resources not requested")
        }
        guard Bundle(path:fixture)?.bundleIdentifier == "local.pressure.action-fixture" else { XCTFail("Wrong fixture"); return }
        let suite = "PressureSoundIntegration.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName:suite)!
        defer { defaults.removePersistentDomain(forName:suite) }
        let settings = SoundSettings(defaults:defaults)
        var time = 0.0
        var events: [SoundEvent] = []
        let controller = SoundController(settings:settings,clock:{time},resourceURL:{ pack,event in
            URL(fileURLWithPath:resources).appendingPathComponent("\(pack.rawValue)-\(event.rawValue).wav")
        },onEvent:{events.append($0)})
        for t in stride(from:0,through:70,by:2) { time = Double(t); controller.update(now:time,high:true) }
        XCTAssertEqual(events,[.load])
        let config = NSWorkspace.OpenConfiguration(); config.createsNewApplicationInstance = true
        let app = try await NSWorkspace.shared.openApplication(at:URL(fileURLWithPath:fixture),configuration:config)
        defer { if !app.isTerminated { app.forceTerminate() } }
        try await Task.sleep(nanoseconds:500_000_000)
        time = 72; controller.update(now:time,high:true)
        XCTAssertEqual(events,[.load,.launch],"Real Workspace notification while synthetic sustained red")
        // Duplicate launch and activation cannot create another event, even after cooldown.
        for t in stride(from:74,through:134,by:2) { time = Double(t); controller.update(now:time,high:true) }
        NSWorkspace.shared.notificationCenter.post(name:NSWorkspace.didLaunchApplicationNotification,object:nil,userInfo:[NSWorkspace.applicationUserInfoKey:app])
        app.activate(options:[])
        time = 136; controller.update(now:time,high:true)
        XCTAssertEqual(events,[.load,.launch])
        controller.reset()
        for pack in SoundPack.allCases {
            controller.settingsChanged(muted:false,pack:pack)
            for event in [SoundEvent.load,.launch] {
                XCTAssertTrue(controller.play(event),"\(pack)-\(event) failed to start")
                try await Task.sleep(nanoseconds:100_000_000)
                XCTAssertTrue(controller.isPlaying)
                controller.settingsChanged(muted:true,pack:pack)
                XCTAssertFalse(controller.isPlaying,"Mute must stop the current file")
                controller.settingsChanged(muted:false,pack:pack)
                XCTAssertFalse(controller.isPlaying,"Unmute must not replay anything")
            }
        }
        XCTAssertTrue(controller.play(.launch))
        controller.reset()
        XCTAssertFalse(controller.isPlaying,"Sleep/unknown reset stops playback")
    }
}
