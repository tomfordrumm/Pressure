import AppKit
import XCTest
@testable import PressureCore
@testable import PressureUI

@MainActor
final class SettingsTests: XCTestCase {
    func testUpdateControlsRespectAvailabilityAndForwardUserActions() {
        _ = NSApplication.shared
        for russian in [false,true] {
            let settings = SoundSettingsViewController(language:InterfaceLanguage(russian:russian))
            settings.configureUpdates(automatically:nil)
            XCTAssertTrue(settings.automaticUpdateChecks.isHiddenOrHasHiddenAncestor)
            XCTAssertTrue(settings.checkForUpdates.isHiddenOrHasHiddenAncestor)
            var enabled: Bool?
            var checkCount = 0
            settings.onAutomaticUpdatesChanged = { enabled = $0 }
            settings.onCheckForUpdates = { checkCount += 1 }
            settings.configureUpdates(automatically:false)
            XCTAssertFalse(settings.automaticUpdateChecks.isHiddenOrHasHiddenAncestor)
            XCTAssertEqual(settings.automaticUpdateChecks.state,.off)
            XCTAssertEqual(settings.checkForUpdates.title,russian ? "Проверить обновления…" : "Check for Updates…")
            XCTAssertNil(enabled,"Displaying the preference must not change it")
            XCTAssertEqual(checkCount,0,"Opening Settings must not check for updates")
            settings.automaticUpdateChecks.performClick(nil)
            XCTAssertEqual(enabled,true)
            settings.configureSound(muted:true,pack:.calm)
            XCTAssertEqual(settings.automaticUpdateChecks.state,.on)
            settings.checkForUpdates.performClick(nil)
            XCTAssertEqual(checkCount,1)
        }
    }

    func testSoundChangesPersistWithoutPreviewAndMuteBlocksPreview() throws {
        _ = NSApplication.shared
        let name = "PressureSettingsTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName:name))
        defer { defaults.removePersistentDomain(forName:name) }
        let saved = SoundSettings(defaults:defaults)
        let settings = SoundSettingsViewController()
        var previews:[SoundEvent] = []
        settings.onSoundChanged = { saved.muted = $0; saved.pack = $1 }
        settings.onSoundPreview = { previews.append($0); return true }
        settings.configureSound(muted:saved.muted,pack:saved.pack)
        XCTAssertTrue(previews.isEmpty,"Opening Settings must be silent")
        settings.soundPack.selectItem(at:1)
        settings.soundPack.sendAction(settings.soundPack.action!,to:settings.soundPack.target)
        XCTAssertEqual(SoundSettings(defaults:defaults).pack,.comic)
        XCTAssertTrue(previews.isEmpty)
        settings.loadPreview.performClick(nil)
        settings.launchPreview.performClick(nil)
        XCTAssertEqual(previews,[.load,.launch])
        settings.soundEnabled.performClick(nil)
        XCTAssertTrue(SoundSettings(defaults:defaults).muted)
        XCTAssertFalse(settings.loadPreview.isEnabled)
        XCTAssertFalse(settings.launchPreview.isEnabled)
        settings.loadPreview.performClick(nil)
        XCTAssertEqual(previews,[.load,.launch])
        settings.configureSound(muted:true,pack:.comic)
        XCTAssertTrue(previews.count == 2,"Reopening Settings must be silent")
    }

    func testPlaybackFailureAndLocalizedWindowLayout() throws {
        _ = NSApplication.shared
        for ru in [false,true] {
            for dark in [false,true] {
                let controller = SettingsWindow(language:InterfaceLanguage(russian:ru))
                let window = try XCTUnwrap(controller.window)
                window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                let settings = controller.settings
                settings.configureSound(muted:false,pack:.calm)
                settings.onSoundPreview = { _ in false }
                settings.loadPreview.performClick(nil)
                XCTAssertFalse(settings.playbackStatus.isHidden)
                XCTAssertFalse(settings.playbackStatus.stringValue.isEmpty)
                let root = settings.view
                root.layoutSubtreeIfNeeded()
                func check(_ view:NSView) {
                    guard !view.isHidden else { return }
                    if view is NSControl {
                        let rect = view.convert(view.bounds,to:root)
                        XCTAssertTrue(root.bounds.insetBy(dx:-1,dy:-1).contains(rect),"Control outside Settings: \(view)")
                    }
                    view.subviews.forEach(check)
                }
                check(root)
                settings.onSoundPreview = { _ in true }
                settings.launchPreview.performClick(nil)
                XCTAssertTrue(settings.playbackStatus.isHidden)
                window.close()
            }
        }
    }
}
