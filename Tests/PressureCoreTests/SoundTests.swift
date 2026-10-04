import XCTest
@testable import PressureCore

final class SoundTests: XCTestCase {
    func testSustainedLoadCooldownAndNoQueue() {
        var policy = SoundPolicy()
        var events: [(Int,SoundEvent)] = []
        for time in stride(from:0,through:100,by:2) {
            if let event = policy.update(now:Double(time),high:true,launched:time == 20 || time == 72) { events.append((time,event)) }
        }
        XCTAssertEqual(events.map(\.0),[10,72])
        XCTAssertEqual(events.map(\.1),[.load,.launch])
    }
    func testShortSpikeAndThirtySecondRearm() {
        var policy = SoundPolicy()
        for time in stride(from:0,through:8,by:2) { XCTAssertNil(policy.update(now:Double(time),high:true)) }
        for time in stride(from:10,through:50,by:2) { XCTAssertNil(policy.update(now:Double(time),high:false)) }
        for time in stride(from:52,through:60,by:2) { XCTAssertNil(policy.update(now:Double(time),high:true)) }
        XCTAssertEqual(policy.update(now:62,high:true),.load)
        for time in stride(from:64,through:90,by:2) { XCTAssertNil(policy.update(now:Double(time),high:false)) }
        for time in stride(from:92,through:140,by:2) { XCTAssertNil(policy.update(now:Double(time),high:true)) }
        for time in stride(from:142,through:172,by:2) { XCTAssertNil(policy.update(now:Double(time),high:false)) }
        for time in stride(from:174,through:182,by:2) { XCTAssertNil(policy.update(now:Double(time),high:true)) }
        XCTAssertEqual(policy.update(now:184,high:true),.load)
    }
    func testPriorityMuteAndUnknownReset() {
        var policy = SoundPolicy()
        for time in stride(from:0,through:8,by:2) { XCTAssertNil(policy.update(now:Double(time),high:true)) }
        XCTAssertEqual(policy.update(now:10,high:true,launched:true),.launch)
        var muted = SoundPolicy()
        for time in stride(from:0,through:12,by:2) { XCTAssertNil(muted.update(now:Double(time),high:true,muted:true)) }
        XCTAssertNil(muted.update(now:14,high:true))
        XCTAssertNil(muted.update(now:16,high:nil,launched:true))
        XCTAssertNil(muted.update(now:18,high:true,launched:true))
        XCTAssertNil(muted.update(now:30,high:true,launched:true),"A sampling gap cannot establish sustained red")
    }
    func testLaunchBeforeSustainedRedAndSleepCooldown() {
        var policy = SoundPolicy()
        for time in stride(from:0,through:8,by:2) { _ = policy.update(now:Double(time),high:true) }
        XCTAssertFalse(policy.isSustained(now:9),"Launches at nine seconds cannot be buffered until red becomes sustained")
        XCTAssertTrue(policy.isSustained(now:10))
        XCTAssertEqual(policy.update(now:10,high:true),.load)
        policy.reset()
        XCTAssertFalse(policy.isSustained(now:10))
        for time in stride(from:12,through:30,by:2) { XCTAssertNil(policy.update(now:Double(time),high:true)) }
        XCTAssertFalse(policy.isSustained(now:37),"Stale data cannot qualify a new app launch")
    }
    func testSettingsPersistAndInvalidPackPreservesMute() {
        let name = "PressureTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName:name)!
        defer { defaults.removePersistentDomain(forName:name) }
        let settings = SoundSettings(defaults:defaults)
        XCTAssertEqual(settings.pack,.calm); XCTAssertFalse(settings.muted)
        settings.muted = true; settings.pack = .comic
        XCTAssertEqual(SoundSettings(defaults:defaults).pack,.comic)
        defaults.set("invalid",forKey:"soundPack")
        let repaired = SoundSettings(defaults:defaults)
        XCTAssertEqual(repaired.pack,.calm); XCTAssertTrue(repaired.muted)
    }
}
