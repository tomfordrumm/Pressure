import Foundation
import PressureCore

// Explicit read-only diagnostic tool. No files, app names, paths or PIDs are logged.
let collector = Collector()
var evaluator = LoadEvaluator()
for index in 0..<3 {
    let snapshot = collector.sample(roots: Collector.appRoots())
    print("sample=\(index) cpu=\(snapshot.cpu.value.map { String(format: "%.2f", $0) } ?? "unknown") gpu=\(snapshot.gpu.value.map { String(format: "%.2f", $0) } ?? "unknown") memoryBytes=\(snapshot.memory.value.map(String.init) ?? "unknown") swapBytes=\(snapshot.swap.value.map(String.init) ?? "unknown") pressure=\(snapshot.pressure.value.map { String(describing: $0) } ?? "unknown") thermal=\(snapshot.thermal) durationMs=\(Int(snapshot.duration*1000)) unreadable=\(snapshot.unreadableProcesses) unattributed=\(snapshot.unattributedProcesses) enumerationFailed=\(snapshot.enumerationFailed)")
    let assessment = evaluator.evaluate(snapshot,now:Collector.now)
    print("policy=\(LoadPolicy.version) score=\(assessment.map { String($0.score) } ?? "unknown") factor=\(assessment.map { String(describing:$0.factor) } ?? "unknown") gpuTopCount=\(AppRanking.top(snapshot.apps,by:.gpu).count) topCount=\(AppRanking.top(snapshot.apps,assessment:assessment).count)")
    for bundle in ["com.google.Chrome", "com.openai.codex"] {
        if let app = snapshot.apps.first(where: { $0.root.bundleID == bundle }) {
            print("contract=\(bundle) members=\(app.members.count) identity=\(app.identity != nil) cpu=\(app.cpu.map { String(format: "%.2f", $0) } ?? "unknown") gpu=\(app.gpu.map { String(format: "%.2f", $0) } ?? "unknown") footprint=\(app.footprint.map(String.init) ?? "unknown") incomplete=\(app.incomplete)")
        } else { print("contract=\(bundle) unavailable") }
    }
    if index < 2 { Thread.sleep(forTimeInterval: 2) }
}
