import XCTest
import AppKit
@testable import PressureCore
@testable import PressureUI

@MainActor
final class PanelTests: XCTestCase {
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
                    let pdf = panel.view.dataWithPDF(inside:panel.view.bounds)
                    try pdf.write(to:url.appendingPathComponent("panel-\(ru ? "ru" : "en")-\(dark ? "dark" : "light").pdf"))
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
