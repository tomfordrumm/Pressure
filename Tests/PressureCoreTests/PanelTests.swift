import XCTest
import AppKit
@testable import PressureCore
@testable import PressureUI

@MainActor
final class PanelTests: XCTestCase {
    /// Explicit QA export from synthetic system data, independent of the user's desktop.
    private func exportColorPreview(directory:URL,russian:Bool,dark:Bool) throws {
        let panel = LoadPanel(language:InterfaceLanguage(russian:russian))
        let window = NSWindow(contentRect:NSRect(origin:.zero,size:LoadPanel.size),styleMask:.borderless,backing:.buffered,defer:false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
        window.contentViewController = panel
        let icons = ["/Applications/Google Chrome.app","/System/Applications/Preview.app",
                     "/System/Applications/QuickTime Player.app","/System/Applications/Utilities/Terminal.app",
                     "/System/Applications/Notes.app"]
        let apps = sample().apps.enumerated().map { index,reading in
            AppReading(root:AppRoot(pid:reading.root.pid,bundlePath:icons[index],name:reading.root.name,bundleID:reading.root.bundleID),
                       identity:reading.identity,members:[],cpu:reading.cpu,footprint:reading.footprint,incomplete:reading.incomplete,gpu:reading.gpu)
        }
        var history = SystemHistory(), latest:Snapshot?
        for index in 0..<36 {
            let time = Double(index * 2 - 10)
            let point = Snapshot(generation:UInt64(index+1),timestamp:time,
                cpu:.value(index == 35 ? 36 : 36 + 14 * sin(Double(index) * 0.47)),
                gpu:.value(index == 35 ? 22 : 24 + 12 * cos(Double(index) * 0.36)),
                memory:.value(index == 35 ? 12_000_000_000 : UInt64(10_000_000_000 + index * 65_000_000)),totalMemory:16_000_000_000,
                swap:.value(2_500_000_000),pressure:.value(index < 15 || (19...22).contains(index) ? .normal : .warning),
                thermal:index < 12 ? 0 : index < 20 ? 1 : index < 25 ? 2 : 1,
                apps:apps,unreadableProcesses:0,unattributedProcesses:0,enumerationFailed:false,duration:0)
            history.record(point,now:time); latest = point
        }
        var evaluator = LoadEvaluator()
        let point = try XCTUnwrap(latest)
        panel.render(point,assessment:evaluator.evaluate(point,now:60),now:60,history:history.samples)
        window.setContentSize(panel.preferredContentSize); panel.view.layoutSubtreeIfNeeded()
        let bitmap = try XCTUnwrap(panel.view.bitmapImageRepForCachingDisplay(in:panel.view.bounds))
        panel.view.cacheDisplay(in:panel.view.bounds,to:bitmap)
        try XCTUnwrap(bitmap.representation(using:.png,properties:[:])).write(
            to:directory.appendingPathComponent("color-panel-\(russian ? "ru" : "en")-\(dark ? "dark" : "light").png"))
        window.close()
    }
    func testThermalAndMemoryCardsFollowTwoPlusOneLayoutInEveryState() throws {
        _ = NSApplication.shared
        func descendants(_ view:NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for ru in [false,true] { for dark in [false,true] {
            let panel = LoadPanel(language:InterfaceLanguage(russian:ru))
            let window = NSWindow(contentRect:NSRect(origin:.zero,size:LoadPanel.size),styleMask:.borderless,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
            window.contentViewController = panel
            for thermal in [0,1,2,3,99] {
                let data = sample()
                let point = Snapshot(generation:1,timestamp:2,cpu:data.cpu,gpu:data.gpu,memory:data.memory,
                    totalMemory:data.totalMemory,swap:data.swap,pressure:.value(.critical),thermal:thermal,apps:data.apps,
                    unreadableProcesses:0,unattributedProcesses:0,enumerationFailed:false,duration:0)
                var history = SystemHistory(); history.record(point,now:2)
                panel.render(point,assessment:nil,now:2,history:history.samples)
                window.setContentSize(panel.preferredContentSize); panel.view.layoutSubtreeIfNeeded()
                let views = descendants(panel.view)
                let thermalCard = try XCTUnwrap(views.compactMap { $0 as? ThermalCard }.first)
                let pressureCard = try XCTUnwrap(views.compactMap { $0 as? MemoryPressureCard }.first)
                let resource = try XCTUnwrap(views.compactMap { $0 as? ResourceChartCard }.first)
                XCTAssertEqual(thermalCard.frame.width,resource.frame.width,accuracy:0.1)
                let backingPixel = 1 / window.backingScaleFactor
                XCTAssertEqual(pressureCard.frame.width,thermalCard.frame.width * 2 + 10,accuracy:backingPixel,"Allow one backing pixel of AppKit alignment")
                let thermalFrame = thermalCard.convert(thermalCard.bounds,to:panel.view)
                let pressureFrame = pressureCard.convert(pressureCard.bounds,to:panel.view)
                XCTAssertEqual(thermalFrame.minY,pressureFrame.minY,accuracy:0.1)
                XCTAssertEqual(thermalFrame.minX - pressureFrame.maxX,10,accuracy:0.1)
                for card in [thermalCard,pressureCard] as [NSView] {
                    for field in descendants(card).compactMap({ $0 as? NSTextField }) {
                        XCTAssertGreaterThanOrEqual(field.bounds.width + 1,field.attributedStringValue.size().width,"Clipped: \(field.stringValue)")
                    }
                }
                XCTAssertEqual(thermalCard.status.stringValue,thermal < 4 ? HistoryCategory.thermal.names(panel.language)[thermal] : panel.language.text("Unavailable","Недоступно"))
                XCTAssertFalse(views.compactMap { ($0 as? NSTextField)?.stringValue }.contains(where:{ $0.contains("По данным macOS") || $0.hasPrefix("Нагрев:") || $0.hasPrefix("Thermal:") }))
                if thermal == 99 { XCTAssertTrue((thermalCard.chart.accessibilityValue() as? String)?.contains(ru ? "нет доступных" : "No available") == true) }
            }
            panel.render(nil,assessment:nil,now:2)
            let thermalCard = try XCTUnwrap(descendants(panel.view).compactMap { $0 as? ThermalCard }.first)
            XCTAssertEqual(thermalCard.status.stringValue,panel.language.text("Unavailable","Недоступно"))
            window.close()
        } }
    }
    func testMenuCapturesIdentityAcrossUpdatesAndBarsPreserveGPUAbove100() throws {
        _ = NSApplication.shared
        let panel = LoadPanel()
        let data = sample()
        var evaluator = LoadEvaluator()
        panel.render(data,assessment:evaluator.evaluate(data,now:2),now:2)
        panel.table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
        let expected = AppRanking.top(data.apps,by:.memory)[0].identity
        let menu = try XCTUnwrap(panel.appActions.menu)
        panel.menuWillOpen(menu)
        panel.render(sample(2,reverse:true),assessment:nil,now:4)
        panel.table.selectRowIndexes(IndexSet(integer:1),byExtendingSelection:false)
        var target:AppReading?
        panel.onTerminate = { target = $0; XCTAssertFalse($1) }
        let item = try XCTUnwrap(menu.items.first { $0.title == panel.language.text("Quit App","Завершить приложение") })
        NSApp.sendAction(try XCTUnwrap(item.action),to:item.target,from:item)
        XCTAssertEqual(target?.identity,expected,"A menu command cannot move to a new row")
        var heavy = data.apps[0]; heavy.gpu = 150
        let gpuData = Snapshot(generation:2,timestamp:4,cpu:data.cpu,gpu:data.gpu,memory:data.memory,totalMemory:data.totalMemory,
                               swap:data.swap,pressure:data.pressure,thermal:data.thermal,apps:[heavy],unreadableProcesses:0,
                               unattributedProcesses:0,enumerationFailed:false,duration:0)
        panel.render(gpuData,assessment:nil,now:4); panel.setSortMode(.gpu)
        let cell = try XCTUnwrap(panel.tableView(panel.table,viewFor:panel.table.tableColumns[1],row:0) as? ResourceValueCell)
        XCTAssertEqual(cell.textField?.stringValue,"150.0%")
        XCTAssertEqual(cell.bar.fraction,1.5,"Only drawing is capped, never the value")
    }
    func testNativePanelCommandsAndExpandedStatusFit() throws {
        _ = NSApplication.shared
        for ru in [false,true] {
            let panel = LoadPanel(language:InterfaceLanguage(russian:ru))
            let window = NSWindow(contentRect:NSRect(origin:.zero,size:LoadPanel.size),styleMask:.titled,backing:.buffered,defer:false)
            window.isReleasedWhenClosed = false
            window.contentViewController = panel
            var evaluator = LoadEvaluator()
            let data = sample()
            panel.render(data,assessment:evaluator.evaluate(data,now:2),now:2)
            XCTAssertEqual((panel.view as? NSVisualEffectView)?.material,.popover)
            var openedSettings = false, openedAchievements = false
            panel.onSettings = { openedSettings = true }
            panel.onAchievements = { openedAchievements = true }
            func buttons(_ view:NSView) -> [NSButton] {
                (view as? NSButton).map { [$0] } ?? view.subviews.flatMap(buttons)
            }
            let menu = try XCTUnwrap(panel.commands.menu)
            let settings = try XCTUnwrap(menu.items.first { $0.keyEquivalent == "," })
            NSApp.sendAction(try XCTUnwrap(settings.action),to:settings.target,from:settings)
            XCTAssertTrue(openedSettings)
            let achievements = try XCTUnwrap(menu.items.first { $0.title == (ru ? "Достижения…" : "Achievements…") })
            NSApp.sendAction(try XCTUnwrap(achievements.action),to:achievements.target,from:achievements)
            XCTAssertTrue(openedAchievements)
            let label = ru ? "Достижения" : "Achievements"
            let trophy = try XCTUnwrap(buttons(panel.view).first { $0.accessibilityLabel() == label })
            XCTAssertNotNil(trophy.image)
            XCTAssertEqual(trophy.toolTip,label)
            XCTAssertFalse(buttons(panel.view).contains { $0.title == "Sounds" || $0.title == "Звуки" })
            let value = try XCTUnwrap(panel.tableView(panel.table,viewFor:panel.table.tableColumns[1],row:0) as? NSTableCellView)
            XCTAssertEqual(value.textField?.alignment,.right)
            let name = try XCTUnwrap(panel.tableView(panel.table,viewFor:panel.table.tableColumns[0],row:0) as? NSTableCellView)
            XCTAssertNotNil(name.imageView?.image)
            openedAchievements = false
            panel.render(nil,assessment:nil,now:2)
            trophy.performClick(nil)
            XCTAssertTrue(openedAchievements,"The trophy opens the gallery even while measurements warm up")
            panel.showActionStatus(ru ? "Очень длинное название приложения: остаётся открытым. Проверьте диалог сохранения или выберите действие." : "An application with a very long name: still open. Check its save dialog or choose an action.")
            panel.render(data,assessment:nil,now:20)
            window.setContentSize(panel.preferredContentSize)
            panel.view.layoutSubtreeIfNeeded()
            let trophyFrame = trophy.convert(trophy.bounds,to:panel.view)
            XCTAssertEqual(trophyFrame.maxX,panel.view.bounds.maxX - 16,accuracy:1)
            XCTAssertEqual(trophyFrame.maxY,panel.view.bounds.maxY - 16,accuracy:1)
            func check(_ view:NSView) {
                guard !view.isHidden else { return }
                if view is NSControl {
                    let rect = view.convert(view.bounds,to:panel.view)
                    XCTAssertTrue(panel.view.bounds.insetBy(dx:-1,dy:-1).contains(rect),"Control outside panel: \(view)")
                }
                if view is NSScrollView { return }
                view.subviews.forEach(check)
            }
            check(panel.view)
            XCTAssertLessThan(panel.preferredContentSize.height,800)
            window.close()
        }
    }
    private func sample(_ generation: UInt64 = 1, reverse: Bool = false, empty: Bool = false, gpu: Reading<Double> = .value(41)) -> Snapshot {
        let names = ["Google Chrome", "An application with a deliberately long name", "Video Editor", "Terminal", "Notes"]
        var apps: [AppReading] = []
        if !empty {
            for index in 0..<5 {
                let pid = Int32(index + 10)
                let root = AppRoot(pid:pid,bundlePath:"/Apps/\(index).app",name:names[index],bundleID:"test.\(index)")
                let footprint: UInt64? = index == 2 ? nil : UInt64(index + 1) * 200_000_000
                var reading = AppReading(root:root,identity:ProcessID(pid:pid,startSeconds:1),members:[],
                                       cpu:Double(reverse ? index : 5-index),footprint:footprint,incomplete:index == 2)
                reading.gpu = Double(index) * 10
                apps.append(reading)
            }
        }
        return Snapshot(generation:generation,timestamp:Double(generation*2),cpu:.value(80),gpu:gpu,memory:.value(12_000_000_000),totalMemory:16_000_000_000,
                        swap:.value(4_000_000_000),pressure:.value(.normal),thermal:0,apps:apps,unreadableProcesses:2,unattributedProcesses:5,enumerationFailed:false,duration:0.01)
    }
    func testLocalizedLayoutAndSelectionSurviveReordering() throws {
        _ = NSApplication.shared
        for ru in [false,true] {
            for dark in [false,true] {
                let panel = LoadPanel(language:InterfaceLanguage(russian:ru))
                let window = NSWindow(contentRect:NSRect(origin:.zero,size:LoadPanel.size),styleMask:.borderless,backing:.buffered,defer:false)
                window.isReleasedWhenClosed = false
                window.appearance = NSAppearance(named:dark ? .darkAqua : .aqua)
                window.contentViewController = panel
                panel.setSortMode(.cpu)
                var evaluator = LoadEvaluator()
                let sample = sample(gpu: .value(95))
                panel.render(sample,assessment:evaluator.evaluate(sample,now:2),now:2)
                window.setContentSize(panel.preferredContentSize)
                panel.view.layoutSubtreeIfNeeded()
                XCTAssertEqual(evaluator.evaluate(sample,now:2)?.factor,.gpu)
                XCTAssertEqual(panel.table.numberOfRows,5)
                XCTAssertLessThanOrEqual(panel.table.rect(ofRow:4).maxY,panel.table.enclosingScrollView!.documentVisibleRect.maxY+1)
                XCTAssertTrue(window.makeFirstResponder(panel.table))
                panel.table.selectRowIndexes(IndexSet(integer:0),byExtendingSelection:false)
                let new = self.sample(2,reverse:true,gpu: .value(95))
                panel.render(new,assessment:evaluator.evaluate(new,now:4),now:4)
                XCTAssertEqual(panel.table.selectedRow,4,"Selection must follow the app identity")
                panel.rankingControl.selectedSegment = AppSort.gpu.rawValue
                XCTAssertTrue(panel.rankingControl.sendAction(panel.rankingControl.action!,to:panel.rankingControl.target))
                XCTAssertEqual(panel.table.tableColumns.last?.title,"GPU")
                XCTAssertEqual(panel.table.selectedRow,4,"Resource switching must keep the selected app")
                XCTAssertEqual(panel.sortMode,.gpu)
                panel.setSortMode(.memory)
                XCTAssertEqual(panel.table.selectedRow,3,"Unknown memory goes last, same selected app remains")
                panel.setSortMode(.cpu)
                panel.view.layoutSubtreeIfNeeded()
                func check(_ view: NSView) {
                    guard !view.isHidden else { return }
                    if let field = view as? NSTextField, !field.stringValue.isEmpty {
                        let rect = field.convert(field.bounds,to:panel.view)
                        XCTAssertGreaterThan(rect.height,10,"Zero height: \(field.stringValue)")
                        XCTAssertGreaterThanOrEqual(rect.minY,-1,"\(field.stringValue) below panel")
                        XCTAssertLessThanOrEqual(rect.maxY,panel.view.bounds.height+1,"\(field.stringValue) above panel")
                    }
                    if view is NSScrollView { return }
                    view.subviews.forEach(check)
                }
                check(panel.view)
                if let directory = ProcessInfo.processInfo.environment["PRESSURE_PREVIEW_DIR"] {
                    let url = URL(fileURLWithPath:directory)
                    try FileManager.default.createDirectory(at:url,withIntermediateDirectories:true)
                    try exportColorPreview(directory:url,russian:ru,dark:dark)
                    let pdf = panel.view.dataWithPDF(inside:panel.view.bounds)
                    try pdf.write(to:url.appendingPathComponent("panel-\(ru ? "ru" : "en")-\(dark ? "dark" : "light").pdf"))
                    if let bitmap = panel.view.bitmapImageRepForCachingDisplay(in:panel.view.bounds) {
                        panel.view.cacheDisplay(in:panel.view.bounds,to:bitmap)
                        try bitmap.representation(using:.png,properties:[:])?.write(to:url.appendingPathComponent("panel-\(ru ? "ru" : "en")-\(dark ? "dark" : "light").png"))
                    }
                }
                panel.render(new,assessment:nil,now:20)
                XCTAssertEqual(panel.table.numberOfRows,0,"No stale apps presented as current")
                let unsupported = self.sample(3,gpu:.unavailable("unsupported"))
                XCTAssertNil(evaluator.evaluate(unsupported,now:6))
                panel.render(unsupported,assessment:nil,now:6)
                func labels(_ view: NSView) -> [String] {
                    (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap(labels)
                }
                let values = labels(panel.view)
                XCTAssertTrue(values.contains(ru ? "Недоступно" : "Unavailable"))
                XCTAssertTrue(values.contains(ru ? "Недостаточно данных" : "Not enough data"))
                XCTAssertFalse(values.contains(where:{ $0.contains(ru ? "Обновляется" : "Updates every") }))
                panel.render(unsupported,assessment:nil,now:6,sleeping:true)
                panel.setSortMode(.gpu)
                XCTAssertTrue(labels(panel.view).contains(ru ? "Пауза на время сна" : "Paused during sleep"))
                panel.render(self.sample(empty:true),assessment:nil,now:2)
                XCTAssertEqual(panel.table.numberOfRows,0)
                window.close()
            }
        }
    }
}
