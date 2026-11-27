#if DEBUG
  // Separate UI acceptance fixture. No collector, live API or production Keychain.
  import AppKit

  @testable import PressureCore
  @testable import PressureUI

  final class PreviewDelegate: NSObject, NSApplicationDelegate {
    var collection: AchievementWindow!
    var controls: NSWindow!
    var leaderboard: LeaderboardController!
    var clock = 0.0
    var offline = false
    var total: Int64 = 0
    var receipts = Set<String>()
    let server: Int64 = 1_791_158_400_000
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
      "Pressure-native-acceptance-" + UUID().uuidString)

    func applicationDidFinishLaunching(_ notification: Notification) {
      NSApp.setActivationPolicy(.regular)
      let menu = NSMenu()
      let item = NSMenuItem()
      let appMenu = NSMenu()
      appMenu.addItem(
        withTitle: "Quit test fixture", action: #selector(NSApplication.terminate(_:)),
        keyEquivalent: "q")
      item.submenu = appMenu
      menu.addItem(item)
      NSApp.mainMenu = menu
      controls = NSWindow(
        contentRect: NSRect(x: 40, y: 100, width: 350, height: 460),
        styleMask: [.titled, .closable],
        backing: .buffered, defer: false)
      controls.title = "Pressure TEST controls · NO NETWORK"
      let stack = NSStackView()
      stack.orientation = .vertical
      stack.spacing = 8
      stack.frame = NSRect(x: 15, y: 15, width: 320, height: 430)
      for (index, title) in [
        "EN light", "EN dark", "RU light", "RU dark", "Mixed states", "Unreliable data",
        "Leaderboard RU", "Add observed time", "Offline", "Online", "Simulate sleep",
        "Demo leaderboard",
      ].enumerated() {
        let button = NSButton(title: title, target: self, action: #selector(action(_:)))
        button.tag = index
        stack.addArrangedSubview(button)
      }
      controls.contentView?.addSubview(stack)
      let state = LeaderboardOutbox(device: UUID().uuidString.lowercased(), hardware: .current())
      leaderboard = LeaderboardController(
        directory: directory, state: state, token: nil, now: { [unowned self] in clock },
        renderUpdates: true, language: InterfaceLanguage(russian: true),
        request: { [unowned self] path, body, _ in
          let audit = path + "\n"
          try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
          let url = directory.appendingPathComponent("fixture-requests.txt")
          let prior = (try? String(contentsOf: url)) ?? ""
          try? (prior + audit).write(to: url, atomically: true, encoding: .utf8)
          if offline { throw URLError(.notConnectedToInternet) }
          if path.contains("auth/login") || path.contains("auth/register") {
            return ["token": "fixture-session"]
          }
          if path.contains("join") {
            return [
              "category": state.hardware.category ?? "", "serverTime": server + Int64(clock * 1000),
            ]
          }
          if path.contains("submit"), let body, let id = body["id"] as? String,
            receipts.insert(id).inserted
          {
            total += (body["load"] as? NSNumber)?.int64Value ?? 0
          }
          if path.contains("leave") {
            total = 0
            receipts = []
          }
          let displayedTotal =
            path.contains("track=load") && path.contains("period=current") ? total : 0
          let displayedSeason = path.contains("period=previous") ? server - 604_800_000 : server
          let row: [String: Any] = [
            "nickname": "LocalFixture", "rank": 2, "milliseconds": displayedTotal,
            "device": state.device, "own": true,
          ]
          let hasResults = path.contains("track=load") && displayedTotal > 0
          let rows: [[String: Any]] =
            hasResults
            ? [
              ["nickname": "Pixel Forge", "rank": 1, "milliseconds": displayedTotal + 6_300_000],
              row,
              ["nickname": "AluCat", "rank": 3, "milliseconds": displayedTotal / 2],
            ] : []
          return [
            "serverTime": server + Int64(clock * 1000), "season": displayedSeason,
            "rows": rows, "own": hasResults ? row as Any : NSNull(),
          ]
        })
      showCollection(ru: false, dark: false, mixed: false, reliable: true)
      controls.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }
    func showCollection(ru: Bool, dark: Bool, mixed: Bool, reliable: Bool) {
      collection?.close()
      NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
      collection = AchievementWindow(language: InterfaceLanguage(russian: ru))
      var progress = AchievementProgress()
      progress.loadSeconds = mixed ? 7200 : 1_800_000
      progress.idleSeconds = mixed ? 0 : 1_800_000
      progress.awards = (mixed ? Array(Achievement.catalog.prefix(1)) : Achievement.catalog).map {
        AchievementAward(
          id: $0.id, ruleVersion: 1, earnedAt: Date(timeIntervalSince1970: 1_791_072_000))
      }
      collection.onLeaderboard = { [weak self] in self?.leaderboard.show() }
      collection.update(progress, reliable: reliable, error: false)
      collection.window?.title = "Pressure TEST · " + (ru ? "Достижения" : "Achievements")
      collection.showWindow(nil)
    }
    @objc func action(_ sender: NSButton) {
      switch sender.tag {
      case 0...3:
        showCollection(ru: sender.tag >= 2, dark: sender.tag % 2 == 1, mixed: false, reliable: true)
      case 4: showCollection(ru: true, dark: false, mixed: true, reliable: true)
      case 5: showCollection(ru: true, dark: false, mixed: true, reliable: false)
      case 6: leaderboard.show()
      case 7:
        for _ in 0..<450 {
          leaderboard.accept(.init(start: clock, end: clock + 2, track: .load))
          clock += 2
        }
        leaderboard.refresh()
      case 8:
        offline = true
        leaderboard.refresh()
      case 9:
        offline = false
        leaderboard.refresh()
      case 10:
        leaderboard.interrupt()
        leaderboard.refresh()
      case 11:
        total = 11_700_000
        if !leaderboard.participating {
          leaderboard.join(
            email: "demo@example.invalid", password: "fixture-only", nickname: "LocalFixture",
            register: false)
        }
        leaderboard.show()
      default: break
      }
    }
  }
  let monitoring =
    CommandLine.arguments.contains("--monitor")
    || ["local.pressure.monitor-preview", "local.pressure.color-preview"].contains(
      Bundle.main.bundleIdentifier ?? "")
  let delegate: NSApplicationDelegate = monitoring ? MonitorPreviewDelegate() : PreviewDelegate()
  NSApplication.shared.delegate = delegate
  NSApplication.shared.run()

#else
  import Foundation
  print("PressureAchievementPreview is available only in Debug builds.")
#endif
