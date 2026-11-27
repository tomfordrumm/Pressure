#if DEBUG
import AppKit
@testable import PressureCore
import PressureUI

/// Synthetic UI preview. No collector, sound playback, production defaults, account or network.
final class MonitorPreviewDelegate: NSObject, NSApplicationDelegate {
    private var status: NSStatusItem!
    private let popover = NSPopover()
    private var panel: LoadPanel!
    private var settings: SettingsWindow?
    private var controls: NSWindow!
    private var ru = false, dark = false, muted = false
    private var pack: SoundPack = .calm
    private var unavailable = false, stale = false
    private var previewFails = false
    private var liveTimer:Timer?
    private var liveStartedAt:TimeInterval?
    private var liveHistory = SystemHistory()

    func applicationDidFinishLaunching(_ notification:Notification) {
        NSApp.setActivationPolicy(.regular)
        let menu = NSMenu(), appItem = NSMenuItem(), appMenu = NSMenu(title:"Pressure UI Preview")
        let settingsItem = NSMenuItem(title:"Settings…",action:#selector(openSettings),keyEquivalent:",")
        settingsItem.target = self; appMenu.addItem(settingsItem)
        appMenu.addItem(withTitle:"Quit test fixture",action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        appItem.submenu = appMenu; menu.addItem(appItem)
        let windowItem = NSMenuItem(), windowMenu = NSMenu(title:"Window")
        windowMenu.addItem(withTitle:"Close",action:#selector(NSWindow.performClose(_:)),keyEquivalent:"w")
        windowItem.submenu = windowMenu; menu.addItem(windowItem)
        NSApp.mainMenu = menu; NSApp.windowsMenu = windowMenu
        status = NSStatusBar.system.statusItem(withLength:32)
        status.button?.target = self; status.button?.action = #selector(toggle)
        controls = NSWindow(contentRect:NSRect(x:50,y:100,width:300,height:390),styleMask:[.titled,.closable],backing:.buffered,defer:false)
        controls.title = "Pressure TEST · NO NETWORK"
        let stack = NSStackView(); stack.orientation = .vertical; stack.spacing = 8
        stack.frame = NSRect(x:16,y:16,width:268,height:358)
        for (tag,title) in ["EN light", "EN dark", "RU light", "RU dark", "Unavailable", "Stale", "Action feedback", "Settings", "Playback failure", "Live charts"].enumerated() {
            let button = NSButton(title:title,target:self,action:#selector(selectPreview(_:)))
            button.tag = tag; button.bezelStyle = .rounded
            stack.addArrangedSubview(button)
        }
        controls.contentView?.addSubview(stack); controls.makeKeyAndOrderFront(nil)
        rebuild()
        NSApp.activate(ignoringOtherApps:true)
    }
    @objc private func selectPreview(_ sender:NSButton) {
        if sender.tag != 9 { stopLive() }
        switch sender.tag {
        case 0...3: ru = sender.tag >= 2; dark = sender.tag % 2 == 1; unavailable = false; stale = false; rebuild()
        case 4: unavailable = true; stale = false; rebuild()
        case 5: unavailable = false; stale = true; rebuild()
        case 6:
            showPanel()
            panel.showActionStatus(ru ? "Пример: приложение остаётся открытым. Проверьте диалог сохранения." : "Preview: the application remains open. Check its save dialog.")
            popover.contentSize = panel.preferredContentSize
        case 7: openSettings()
        case 8: previewFails.toggle(); openSettings()
        case 9:
            stopLive(); unavailable = false; stale = false
            liveStartedAt = ProcessInfo.processInfo.systemUptime; showPanel()
            let timer = Timer(timeInterval:LoadPolicy.interval,repeats:true) { [weak self] _ in
                guard let self else { return }
                guard self.popover.isShown else { self.stopLive(); return }
                self.showPanel()
            }
            liveTimer = timer; RunLoop.main.add(timer,forMode:.common)
        default: break
        }
    }
    private func stopLive() { liveTimer?.invalidate(); liveTimer = nil; liveStartedAt = nil; liveHistory.reset() }
    private func rebuild() {
        popover.performClose(nil); settings?.close(); settings = nil
        NSApp.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
        popover.appearance = NSApp.appearance
        panel = LoadPanel(language:InterfaceLanguage(russian:ru))
        panel.onSettings = { [weak self] in self?.openSettings() }
        panel.onAchievements = { [weak self] in self?.panel.showActionStatus("Preview only. Achievement navigation is unchanged.") }
        panel.onTerminate = { [weak self] _,_ in
            self?.panel.showActionStatus("Preview only. No quit request was sent.")
            self?.popover.contentSize = self?.panel.preferredContentSize ?? LoadPanel.size
        }
        popover.contentViewController = panel; popover.behavior = .transient
        // Wait until the control-window click finishes dismissing the previous transient popover.
        DispatchQueue.main.async { [weak self] in self?.showPanel() }
    }
    private func showPanel() {
        let appData:[(String,String,Double,UInt64)] = [
            ("Google Chrome","/Applications/Google Chrome.app",17.4,2_600_000_000),
            ("Video Editor","/System/Applications/QuickTime Player.app",8.6,2_100_000_000),
            ("Notes","/System/Applications/Notes.app",1.2,780_000_000),
            ("Terminal","/System/Applications/Utilities/Terminal.app",0.8,400_000_000),
            ("An application with a deliberately long name","/System/Applications/Preview.app",0.2,210_000_000)
        ]
        let apps = appData.enumerated().map { index,item in
            var reading = AppReading(root:AppRoot(pid:Int32(90000 + index),bundlePath:item.1,name:item.0,bundleID:"preview.\(index)"),
                       identity:ProcessID(pid:Int32(90000 + index),startSeconds:1),members:[],cpu:item.2,footprint:item.3,incomplete:false)
            reading.gpu = item.2 * 1.6
            return reading
        }
        var history = SystemHistory()
        for index in 0..<36 {
            let time = Double(index * 2 - 8)
            let cpu = index == 35 ? 36 : 36 + 14 * sin(Double(index) * 0.47)
            let gpu = index == 35 ? 22 : 24 + 12 * cos(Double(index) * 0.36)
            let pressure:MemoryPressure = index < 15 || (19...22).contains(index) ? .normal : .warning
            let point = Snapshot(generation:UInt64(index+1),timestamp:time,cpu:.value(cpu),
                                 gpu:unavailable ? .unavailable("Preview") : .value(gpu),
                                 memory:.value(index == 35 ? 12_000_000_000 : UInt64(10_000_000_000 + index * 65_000_000)),totalMemory:16_000_000_000,
                                 swap:.value(2_500_000_000),pressure:.value(pressure),thermal:index < 12 ? 0 : index < 20 ? 1 : index < 25 ? 2 : 1,apps:[],
                                 unreadableProcesses:0,unattributedProcesses:0,enumerationFailed:false,duration:0)
            history.record(point,now:time)
        }
        let liveTime = liveStartedAt.map { 62 + ProcessInfo.processInfo.systemUptime - $0 }
        let time = liveTime ?? 62
        let data = Snapshot(generation:UInt64(time * 100),timestamp:time,
                            cpu:.value(liveTime == nil ? 36 : 36 + 14 * sin(time * 0.47)),
                            gpu:unavailable ? .unavailable("Preview") : .value(liveTime == nil ? 22 : 24 + 12 * cos(time * 0.36)),
                            memory:.value(12_000_000_000),totalMemory:16_000_000_000,swap:.value(2_500_000_000),
                            pressure:.value(.warning),thermal:1,apps:unavailable ? [] : apps,unreadableProcesses:0,
                            unattributedProcesses:0,enumerationFailed:false,duration:0.01)
        var evaluator = LoadEvaluator()
        let assessment = evaluator.evaluate(data,now:time)
        if liveTime != nil {
            if liveHistory.samples.isEmpty { liveHistory = history }
            liveHistory.record(data,now:time); history = liveHistory
        }
        panel.render(data,assessment:assessment,now:stale ? 80 : time,history:history.samples)
        status.button?.image = LoadIndicator.image(stale ? nil : assessment)
        popover.contentSize = panel.preferredContentSize
        if !popover.isShown, let button = status.button {
            popover.show(relativeTo:button.bounds,of:button,preferredEdge:.minY)
        }
    }
    @objc private func toggle() { if popover.isShown { popover.performClose(nil) } else { showPanel() } }
    @objc private func openSettings() {
        popover.performClose(nil)
        if settings == nil {
            let window = SettingsWindow(language:InterfaceLanguage(russian:ru))
            window.settings.onSoundChanged = { [weak self] muted,pack in self?.muted = muted; self?.pack = pack }
            window.settings.onSoundPreview = { [weak self] _ in self?.previewFails == false }
            settings = window
        }
        settings?.show(muted:muted,pack:pack)
    }
}
#endif
