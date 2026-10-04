// Separate UI test executable, never linked into the Pressure application.
import AppKit
import PressureCore
import PressureUI

final class PreviewDelegate: NSObject, NSApplicationDelegate {
  var collection: AchievementWindow!
  func applicationDidFinishLaunching(_ notification: Notification) {
    NSApp.setActivationPolicy(.regular)
    let ru = CommandLine.arguments.contains("--ru")
    collection = AchievementWindow(language: InterfaceLanguage(russian: ru))
    var progress = AchievementProgress()
    progress.loadSeconds = 1_800_000
    progress.idleSeconds = 1_800_000
    progress.awards = Achievement.catalog.map {
      AchievementAward(
        id: $0.id, ruleVersion: 1, earnedAt: Date(timeIntervalSince1970: 1_791_072_000))
    }
    collection.update(progress, reliable: true, error: false)
    collection.window?.title = "Pressure TEST · " + (ru ? "Достижения" : "Achievements")
    if CommandLine.arguments.contains("--dark") {
      collection.window?.appearance = NSAppearance(named: .darkAqua)
      NSApp.appearance = NSAppearance(named: .darkAqua)
    }
    collection.showWindow(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
}
let delegate = PreviewDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
