import AppKit
import Sparkle

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let logQueue = DispatchQueue(label: "Pressure.diagnostics", qos: .utility)
    private var diagnosticLog: DiagnosticLog?
    private var loggedStale = false
    private func logEvent(_ name: String) {
        guard let log = diagnosticLog else { return }
        logQueue.async { log.event(name) }
    }
    private var status: NSStatusItem!
    private let popover = NSPopover()
    private let panel = LoadPanel()
    private let worker = DispatchQueue(label:"Pressure.measurements",qos:.utility)
    private let collector = Collector()
    private var evaluator = LoadEvaluator()
    private var assessment: LoadAssessment?
    private var timer: Timer?
    private var busy = false
    private var sleeping = false
    private var epoch: UInt64 = 0
    private var snapshot: Snapshot?
    private var systemHistory = SystemHistory()
    private var termination: TerminationSession?
    private var targetName = ""
    private let sounds = SoundController()
    private lazy var settingsWindow = SettingsWindow(language:panel.language)
    private var updater: SPUStandardUpdaterController?
    private let leaderboard = LeaderboardController(directory:FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Pressure"))
    private let achievements = AchievementController(directory:FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Pressure"))
    private var observers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification:Notification) {
        if CommandLine.arguments.contains("--diagnostics") {
            diagnosticLog = DiagnosticLog(directory: FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Pressure"))
            logEvent("start")
        }
        NSApp.setActivationPolicy(.accessory)
        #if !DEBUG
        updater = SPUStandardUpdaterController(startingUpdater:true,updaterDelegate:nil,userDriverDelegate:nil)
        panel.onCheckForUpdates = { [weak self] in self?.checkForUpdates() }
        settingsWindow.settings.onCheckForUpdates = { [weak self] in self?.checkForUpdates() }
        settingsWindow.settings.onAutomaticUpdatesChanged = { [weak self] enabled in
            self?.updater?.updater.automaticallyChecksForUpdates = enabled
        }
        #endif
        configureMenu()
        status = NSStatusBar.system.statusItem(withLength:32)
        status.button?.target = self; status.button?.action = #selector(toggle)
        popover.contentViewController = panel; popover.behavior = .transient
        popover.contentSize = LoadPanel.size
        achievements.window.onLeaderboard = { [weak self] in self?.leaderboard.show() }
        achievements.onInterval = { [weak self] in self?.leaderboard.accept($0) }
        panel.onAchievements = { [weak self] in self?.popover.performClose(nil); self?.achievements.show() }
        panel.onTerminate = { [weak self] reading, force in self?.terminate(reading, force: force) }
        panel.onSettings = { [weak self] in self?.openSettings() }
        settingsWindow.settings.onSoundChanged = { [weak self] muted, pack in
            self?.sounds.settingsChanged(muted:muted,pack:pack)
        }
        settingsWindow.settings.onSoundPreview = { [weak self] event in self?.sounds.play(event) ?? false }
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName:NSWorkspace.didTerminateApplicationNotification,object:nil,queue:.main) { [weak self] _ in self?.render() })
        observers.append(center.addObserver(forName:NSWorkspace.willSleepNotification,object:nil,queue:.main) { [weak self] _ in
            guard let self else { return }; self.logEvent("sleep"); self.sleeping = true; self.invalidate()
        })
        observers.append(center.addObserver(forName:NSWorkspace.didWakeNotification,object:nil,queue:.main) { [weak self] _ in
            guard let self else { return }; self.logEvent("wake"); self.sleeping = false; self.invalidate(); self.tick()
        })
        timer = Timer(timeInterval:LoadPolicy.interval,repeats:true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(timer!,forMode:.common)
        tick()
        DispatchQueue.main.async { [weak self] in self?.toggle() }
    }
    private func invalidate() {
        systemHistory.reset()
        sounds.reset(); achievements.interrupt(); leaderboard.interrupt()
        epoch += 1; snapshot = nil; assessment = nil; evaluator.reset()
        worker.async { [collector] in collector.reset() }
        render()
    }
    private func tick() {
        render()
        guard !sleeping, !busy else { return }
        busy = true
        let token = epoch
        worker.async { [weak self] in
            guard let self else { return }
            let result = self.collector.sample(roots:Collector.appRoots())
            DispatchQueue.main.async {
                self.busy = false
                guard self.epoch == token, !self.sleeping else { return }
                self.snapshot = result
                self.systemHistory.record(result,now:Collector.now)
                self.assessment = self.evaluator.evaluate(result,now:Collector.now)
                self.achievements.consume(result,assessment:self.assessment,now:Collector.now)
                self.loggedStale = false
                if let log = self.diagnosticLog {
                    let recordedAssessment = self.assessment
                    let evaluatedAt = Collector.now
                    let date = Date()
                    self.logQueue.async { log.record(result, assessment: recordedAssessment, now: evaluatedAt, date: date) }
                }
                self.sounds.update(now:result.timestamp, high:self.assessment.map { $0.zone == .high })
                self.render()
            }
        }
    }
    private func render() {
        let now = Collector.now
        systemHistory.prune(now:now)
        if snapshot?.isStale(now:now) == true {
            if !loggedStale { logEvent("stale"); loggedStale = true }
            assessment = nil; evaluator.reset(); sounds.reset(); achievements.interrupt(); leaderboard.interrupt()
        }
        termination?.poll(now:now)
        if let state = termination?.state { panel.showActionStatus(actionMessage(state)) }
        status.button?.image = LoadIndicator.image(assessment)
        let description = assessment.map { "Pressure, \($0.score)/10, \(panel.language.zone($0.zone)). \(panel.language.reason($0))" }
            ?? panel.language.text("Pressure, insufficient data", "Pressure, недостаточно данных")
        status.button?.setAccessibilityLabel(description); status.button?.toolTip = description
        if popover.isShown {
            panel.render(snapshot,assessment:assessment,now:now,sleeping:sleeping,history:systemHistory.samples)
            if popover.contentSize != panel.preferredContentSize { popover.contentSize = panel.preferredContentSize }
        }
    }
    private func configureMenu() {
        let menu = NSMenu()
        let appItem = NSMenuItem(); let appMenu = NSMenu(title:"Pressure")
        let settings = NSMenuItem(title:panel.language.text("Settings…", "Настройки…"),action:#selector(openSettings),keyEquivalent:",")
        settings.target = self
        appMenu.addItem(settings)
        if let updater {
            let updates = NSMenuItem(title:panel.language.text("Check for Updates…", "Проверить обновления…"),
                                     action:#selector(SPUStandardUpdaterController.checkForUpdates(_:)),keyEquivalent:"")
            updates.target = updater
            appMenu.addItem(updates)
        }
        appMenu.addItem(.separator())
        appMenu.addItem(withTitle:panel.language.text("Quit Pressure", "Завершить Pressure"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        appItem.submenu = appMenu; menu.addItem(appItem)
        // Keep standard text-field shortcuts available in the existing profile windows.
        let editItem = NSMenuItem(); let editMenu = NSMenu(title:panel.language.text("Edit", "Правка"))
        for (en,ru,action,key) in [
            ("Cut","Вырезать",#selector(NSText.cut(_:)),"x"),
            ("Copy","Скопировать",#selector(NSText.copy(_:)),"c"),
            ("Paste","Вставить",#selector(NSText.paste(_:)),"v"),
            ("Select All","Выбрать всё",#selector(NSText.selectAll(_:)),"a")
        ] {
            editMenu.addItem(withTitle:panel.language.text(en,ru),action:action,keyEquivalent:key)
        }
        editItem.submenu = editMenu; menu.addItem(editItem)
        let windowItem = NSMenuItem(); let windowMenu = NSMenu(title:panel.language.text("Window", "Окно"))
        windowMenu.addItem(withTitle:panel.language.text("Close", "Закрыть"),action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        windowItem.submenu = windowMenu; menu.addItem(windowItem)
        NSApp.mainMenu = menu; NSApp.windowsMenu = windowMenu
    }
    @objc private func openSettings() {
        popover.performClose(nil)
        settingsWindow.settings.configureUpdates(automatically:updater?.updater.automaticallyChecksForUpdates)
        settingsWindow.show(muted:sounds.settings.muted,pack:sounds.settings.pack)
    }
    private func checkForUpdates() {
        popover.performClose(nil)
        NSApp.activate(ignoringOtherApps:true)
        updater?.checkForUpdates(nil)
    }
    private func terminate(_ reading: AppReading, force: Bool) {
        let session = TerminationSession(handle: AppTerminationTarget(reading))
        if force {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = panel.language.text("Force quit \(reading.root.name)?", "Принудительно завершить \(reading.root.name)?")
            alert.informativeText = panel.language.text("Unsaved changes may be lost.\n\(reading.root.bundlePath)", "Несохранённые изменения могут быть потеряны.\n\(reading.root.bundlePath)")
            alert.addButton(withTitle:panel.language.text("Cancel", "Отмена"))
            alert.addButton(withTitle:panel.language.text("Force quit", "Завершить принудительно"))
            guard alert.runModal() == .alertSecondButtonReturn else { return }
        }
        targetName = reading.root.name
        termination = session
        session.request(force:force,now:Collector.now)
        render()
    }
    private func actionMessage(_ state: TerminationState) -> String {
        let message: String
        switch state {
        case .idle: return ""
        case .requested: message = panel.language.text("Quit request sent. Waiting for exit.", "Запрос отправлен. Ожидаем выхода.")
        case .stillRunning: message = panel.language.text("Still open. Check its save dialog or choose an action.", "Остаётся открытым. Проверьте диалог сохранения или выберите действие.")
        case .exited: message = panel.language.text("Application exited. Measurements continue updating.", "Приложение завершилось. Показатели продолжают обновляться.")
        case .rejected: message = panel.language.text("The quit request was refused.", "Запрос завершения отклонён.")
        case .invalid(.exited): message = panel.language.text("This instance has already exited.", "Этот экземпляр уже завершился.")
        case .invalid(.changed): message = panel.language.text("The application instance changed. Select it again.", "Экземпляр приложения изменился. Выберите его заново.")
        case .invalid(.forbidden): message = panel.language.text("This application cannot be closed here.", "Это приложение нельзя завершить здесь.")
        case .invalid: message = panel.language.text("Could not verify the application. No request sent.", "Не удалось проверить приложение. Запрос не отправлен.")
        }
        return "\(targetName): \(message)"
    }
    @objc private func toggle() {
        if popover.isShown { popover.performClose(nil) }
        else if let button = status.button {
            popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
            NSApp.activate(ignoringOtherApps:true); render()
        }
    }
    func applicationShouldHandleReopen(_ sender:NSApplication,hasVisibleWindows flag:Bool) -> Bool {
        if !popover.isShown { toggle() }; return true
    }
    func applicationWillTerminate(_ notification:Notification) {
        logEvent("stop")
        logQueue.sync {}
        achievements.flush(); leaderboard.interrupt(); leaderboard.flush()
        sounds.reset()
        timer?.invalidate(); observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
    }
}
let application = NSApplication.shared
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApplication.shared.run()
