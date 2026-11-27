import AppKit
import QuartzCore
#if canImport(PressureCore)
import PressureCore
#endif

enum ResourceColors {
    static let cpu = NSColor.systemBlue
    static let gpu = NSColor.systemPurple
    static let memory = NSColor.systemTeal
    static func color(_ mode:AppSort) -> NSColor { mode == .memory ? memory : mode == .cpu ? cpu : gpu }
    static func pressure(_ pressure:MemoryPressure?) -> NSColor {
        switch pressure { case .normal?: return .systemGreen; case .warning?: return .systemOrange
        case .critical?: return .systemRed; case nil: return .secondaryLabelColor }
    }
    static func thermal(_ thermal:Int?) -> NSColor {
        guard let thermal, (0...3).contains(thermal) else { return .secondaryLabelColor }
        return HistoryCategory.thermal.colors[thermal]
    }
}

final class StatusDot: NSView {
    var contentTintColor:NSColor? { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect:NSRect) {
        (contentTintColor ?? .secondaryLabelColor).setFill()
        NSBezierPath(ovalIn:bounds).fill()
    }
}

/// Normalized geometry uses timestamps, not sample indexes. Missing data breaks a path.
enum HistoryPlot {
    static func sampleRuns(_ samples:[SystemHistorySample],value:(SystemHistorySample)->Double?) -> [[NSPoint]] {
        var runs:[[NSPoint]] = [], run:[NSPoint] = []
        func finish() { if !run.isEmpty { runs.append(run) }; run = [] }
        for sample in samples {
            guard sample.timestamp.isFinite, let y = value(sample), y.isFinite, (0...1).contains(y) else { finish(); continue }
            if let last = run.last, sample.timestamp <= last.x || sample.timestamp-last.x > LoadPolicy.staleAfter { finish() }
            run.append(NSPoint(x:sample.timestamp,y:y))
        }
        finish(); return runs
    }
    static func endpoint(_ runs:[[NSPoint]],now:TimeInterval,stepped:Bool) -> NSPoint? {
        for run in runs.reversed() {
            guard let first = run.first, let last = run.last, first.x <= now, last.x >= now-SystemHistory.duration else { continue }
            if last.x <= now { return last }
            for index in run.indices.dropFirst() {
                let a = run[index-1], b = run[index]
                if a.x <= now && now <= b.x {
                    let y = stepped ? (now < b.x ? a.y : b.y) : a.y + (b.y-a.y) * (now-a.x) / (b.x-a.x)
                    return NSPoint(x:now,y:y)
                }
            }
        }
        return nil
    }
    static func segments(_ samples:[SystemHistorySample],now:TimeInterval,stepped:Bool = false,
                         value:(SystemHistorySample)->Double?) -> [[NSPoint]] {
        guard now.isFinite else { return [] }
        var paths:[[NSPoint]] = [], path:[NSPoint] = []
        let left = now - SystemHistory.duration
        func finish() {
            var clipped:[NSPoint] = []
            func append(_ time:Double,_ y:Double) {
                let point = NSPoint(x:(time - left) / SystemHistory.duration,y:y)
                if clipped.last != point { clipped.append(point) }
            }
            if path.count == 1, let p = path.first, (left...now).contains(p.x) { append(p.x,p.y) }
            for index in path.indices.dropFirst() {
                let a = path[index-1], b = path[index]
                let start = max(left,a.x), end = min(now,b.x)
                guard start <= end else { continue }
                func y(_ time:Double) -> Double {
                    if stepped { return time < b.x ? a.y : b.y }
                    return a.y + (b.y-a.y) * (time-a.x) / (b.x-a.x)
                }
                append(start,y(start)); append(end,y(end))
            }
            if !clipped.isEmpty { paths.append(clipped) }
            path = []
        }
        for run in sampleRuns(samples,value:value) { path = run; finish() }
        return paths
    }
    static func pressureLevel(_ value:MemoryPressure?) -> Double? {
        switch value { case .normal?: return 0.15; case .warning?: return 0.5; case .critical?: return 0.85; case nil: return nil }
    }
    static func thermalLevel(_ value:Int?) -> Double? {
        guard let value, (0...3).contains(value) else { return nil }
        return (Double(value) + 0.5) / 4
    }
}

enum HistoryCategory {
    case memoryPressure, thermal
    var colors:[NSColor] {
        self == .thermal ? [.systemGreen,.systemYellow,.systemOrange,.systemRed] : [.systemGreen,.systemOrange,.systemRed]
    }
    func names(_ language:InterfaceLanguage) -> [String] {
        self == .thermal
            ? [language.text("Normal","Нормальный"),language.text("Elevated","Повышенный"),
               language.text("High","Высокий"),language.text("Critical","Критический")]
            : [language.text("normal","нормальная"),language.text("elevated","повышенная"),language.text("critical","критическая")]
    }
    func index(_ level:Double) -> Int {
        self == .thermal ? min(3,max(0,Int(level * 4))) : level < 0.3 ? 0 : level < 0.7 ? 1 : 2
    }
    func color(_ level:Double) -> NSColor { colors[index(level)] }
}

/// Maps source time to a presentation clock without rewinding on a repeated render.
struct HistoryMotionClock {
    private(set) var reference:TimeInterval = 0
    private var receivedAt:TimeInterval = 0
    private var initialized = false
    mutating func update(now:TimeInterval,uptime:TimeInterval,continuous:Bool) {
        let advancing = reference + max(0,uptime - receivedAt)
        reference = initialized && continuous ? max(now,advancing) : now
        receivedAt = uptime; initialized = true
    }
    func time(at uptime:TimeInterval) -> TimeInterval { reference + max(0,uptime - receivedAt) }
}

/// Weakly captured callback owner avoids a display-link/controller retain cycle.
final class HistoryFrameTarget: NSObject {
    let onFrame:()->Void
    init(onFrame:@escaping()->Void) { self.onFrame = onFrame }
    @objc func frame(_ link:CADisplayLink) { onFrame() }
}

final class HistoryChart: NSView {
    private(set) var samples:[SystemHistorySample] = []
    private(set) var presentationTime:TimeInterval = 0
    private(set) var motionEnabled = false
    private var sourceNow:TimeInterval = 0
    private var geometryTime:TimeInterval = 0
    private var rawRuns:[[NSPoint]] = []
    private var inkSize = NSSize.zero
    private let viewport = CALayer()
    let inkLayer = CALayer()
    let markerLayer = CAShapeLayer()
    private var markerColors:[CGColor] = []
    private var markerColorIndex:Int?
    let tint:NSColor
    let category:HistoryCategory?
    private let language:InterfaceLanguage
    let value:(SystemHistorySample)->Double?
    init(tint:NSColor,category:HistoryCategory? = nil,language:InterfaceLanguage = InterfaceLanguage(),value:@escaping(SystemHistorySample)->Double?) {
        self.tint = tint; self.category = category; self.value = value; self.language = language
        super.init(frame:.zero)
        translatesAutoresizingMaskIntoConstraints = false
        setAccessibilityElement(true); setAccessibilityRole(.image)
        wantsLayer = true
        viewport.masksToBounds = true
        viewport.addSublayer(inkLayer); layer?.addSublayer(viewport)
        markerLayer.path = CGPath(ellipseIn:CGRect(x:-2,y:-2,width:4,height:4),transform:nil)
        layer?.addSublayer(markerLayer)
    }
    required init?(coder:NSCoder) { fatalError("Use init(tint:category:language:value:)") }
    func update(_ samples:[SystemHistorySample],now:TimeInterval,label:String) {
        self.samples = samples; sourceNow = now
        rawRuns = HistoryPlot.sampleRuns(samples,value:value)
        if !motionEnabled { presentationTime = now - SystemHistory.presentationDelay }
        setAccessibilityLabel(label)
        let end = now - SystemHistory.presentationDelay
        // Accessibility describes actual recorded measurements, not interpolated edge pixels.
        let values = samples.filter { $0.timestamp >= end - SystemHistory.duration && $0.timestamp <= end }.compactMap(value)
        let description:String
        if values.isEmpty {
            description = language.text("No available measurements yet.","Пока нет доступных измерений.")
        } else if let category {
            description = language.text("Samples by category: ","Замеры по категориям: ")
                + category.names(language).enumerated().map { index,name in
                    name + " " + String(values.filter { category.index($0) == index }.count)
                }.joined(separator:", ")
        } else {
            description = language.text("Minimum ","Минимум ") + String(format:"%.1f%%",values.min()! * 100)
                + language.text(", maximum ",", максимум ") + String(format:"%.1f%%",values.max()! * 100)
                + language.text(", last available ",", последнее доступное ") + String(format:"%.1f%%",values.last! * 100)
        }
        setAccessibilityValue(description); toolTip = description
        rebuildInk(); needsDisplay = true
    }
    func setMotionEnabled(_ enabled:Bool) {
        guard motionEnabled != enabled else { return }
        motionEnabled = enabled
        if !enabled { presentationTime = sourceNow - SystemHistory.presentationDelay }
        rebuildInk(); needsDisplay = true
    }
    /// Called for all five charts with exactly the same delayed frame time.
    func presentFrame(at time:TimeInterval) {
        guard motionEnabled, time.isFinite else { return }
        presentationTime = time; applyFrame()
    }
    var presentedSegments:[[NSPoint]] {
        HistoryPlot.segments(samples,now:presentationTime,stepped:category != nil,value:value)
    }
    override func layout() {
        super.layout()
        if inkSize != bounds.size { rebuildInk() }
    }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance(); rebuildInk(); needsDisplay = true
    }
    private func rebuildInk() {
        inkSize = bounds.size
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        viewport.isHidden = !motionEnabled; markerLayer.isHidden = !motionEnabled
        inkLayer.sublayers = nil; inkLayer.transform = CATransform3DIdentity
        guard motionEnabled, bounds.width > 4, bounds.height > 6 else { return }
        let area = bounds.insetBy(dx:2,dy:3)
        viewport.frame = area; inkLayer.frame = viewport.bounds
        geometryTime = sourceNow
        func point(_ p:NSPoint) -> CGPoint {
            CGPoint(x:(p.x-geometryTime+SystemHistory.duration) / SystemHistory.duration * area.width,y:p.y * area.height)
        }
        func shape(_ path:CGPath,color:NSColor,fill:Bool) {
            let ink = CAShapeLayer(); ink.path = path; ink.contentsScale = window?.backingScaleFactor ?? 2
            if fill { ink.fillColor = color.cgColor }
            else {
                ink.fillColor = nil; ink.strokeColor = color.cgColor
                ink.lineWidth = category == nil ? 1.75 : 2; ink.lineJoin = .round
            }
            inkLayer.addSublayer(ink)
        }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            markerColors = (category?.colors ?? [tint]).map(\.cgColor); markerColorIndex = nil
            for run in rawRuns {
                guard let first = run.first, let last = run.last else { continue }
                if run.count == 1 {
                    let p = point(first)
                    shape(CGPath(ellipseIn:CGRect(x:p.x-2,y:p.y-2,width:4,height:4),transform:nil),color:category?.color(first.y) ?? tint,fill:true)
                } else if let category {
                    let strokes = category.colors.map { _ in CGMutablePath() }
                    for index in run.indices.dropFirst() {
                        let a = point(run[index-1]), b = point(run[index])
                        let line = strokes[category.index(run[index-1].y)]
                        line.move(to:a); line.addLine(to:CGPoint(x:b.x,y:a.y)); line.addLine(to:b)
                    }
                    for (index,line) in strokes.enumerated() { shape(line,color:category.colors[index],fill:false) }
                } else {
                    let line = CGMutablePath(); line.move(to:point(first))
                    run.dropFirst().forEach { line.addLine(to:point($0)) }
                    let fill = line.mutableCopy()!
                    fill.addLine(to:CGPoint(x:point(last).x,y:0)); fill.addLine(to:CGPoint(x:point(first).x,y:0)); fill.closeSubpath()
                    shape(fill,color:tint.withAlphaComponent(0.13),fill:true); shape(line,color:tint,fill:false)
                }
            }
        }
        applyFrame()
    }
    private func applyFrame() {
        guard motionEnabled, bounds.width > 4, bounds.height > 6 else { return }
        let area = bounds.insetBy(dx:2,dy:3)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // Cached geometry includes both offscreen neighbors. One absolute transform reveals it.
        inkLayer.transform = CATransform3DMakeTranslation((geometryTime-presentationTime) / SystemHistory.duration * area.width,0,0)
        guard let endpoint = HistoryPlot.endpoint(rawRuns,now:presentationTime,stepped:category != nil) else {
            markerLayer.isHidden = true; return
        }
        markerLayer.isHidden = false
        markerLayer.position = CGPoint(x:area.minX + (endpoint.x-presentationTime+SystemHistory.duration) / SystemHistory.duration * area.width,
                                       y:area.minY + endpoint.y * area.height)
        let index = category?.index(endpoint.y) ?? 0
        if markerColorIndex != index, markerColors.indices.contains(index) {
            markerLayer.fillColor = markerColors[index]; markerColorIndex = index
        }
    }
    override func draw(_ dirtyRect:NSRect) {
        let area = bounds.insetBy(dx:2,dy:3)
        guard area.width > 0, area.height > 0 else { return }
        if let category {
            let count = CGFloat(category.colors.count)
            for (level,color) in category.colors.enumerated() {
                color.withAlphaComponent(0.055).setFill()
                NSRect(x:area.minX,y:area.minY + CGFloat(level) * area.height / count,width:area.width,height:area.height / count).fill()
            }
        }
        let grid = NSBezierPath()
        for fraction in [0.0,0.5,1.0] {
            let y = area.minY + area.height * fraction
            grid.move(to:NSPoint(x:area.minX,y:y)); grid.line(to:NSPoint(x:area.maxX,y:y))
        }
        NSColor.separatorColor.withAlphaComponent(0.35).setStroke(); grid.lineWidth = 0.5; grid.stroke()
        guard !motionEnabled else { return }
        let paths = HistoryPlot.segments(samples,now:presentationTime,stepped:category != nil,value:value)
        func point(_ p:NSPoint) -> NSPoint { NSPoint(x:area.minX + p.x * area.width,y:area.minY + p.y * area.height) }
        for segment in paths {
            guard let first = segment.first else { continue }
            if category == nil && segment.count > 1 {
                let fill = NSBezierPath(); fill.move(to:NSPoint(x:point(first).x,y:area.minY))
                segment.forEach { fill.line(to:point($0)) }
                fill.line(to:NSPoint(x:point(segment.last!).x,y:area.minY)); fill.close()
                tint.withAlphaComponent(0.13).setFill(); fill.fill()
            }
            if let category {
                for index in segment.indices.dropFirst() {
                    let previous = point(segment[index-1]), next = point(segment[index])
                    let line = NSBezierPath(); line.move(to:previous)
                    line.line(to:NSPoint(x:next.x,y:previous.y)); line.line(to:next)
                    category.color(segment[index-1].y).setStroke()
                    line.lineWidth = 2; line.stroke()
                }
            } else {
                let line = NSBezierPath(); line.move(to:point(first))
                segment.dropFirst().forEach { line.line(to:point($0)) }
                tint.setStroke(); line.lineWidth = 1.75; line.lineJoinStyle = .round; line.stroke()
            }
            if let last = segment.last {
                let p = point(last)
                let color = category?.color(last.y) ?? tint
                color.setFill(); NSBezierPath(ovalIn:NSRect(x:p.x-2,y:p.y-2,width:4,height:4)).fill()
            }
        }
    }
}

class ChartSurface: NSView {
    override func draw(_ dirtyRect:NSRect) {
        let shape = NSBezierPath(roundedRect:bounds.insetBy(dx:0.5,dy:0.5),xRadius:13,yRadius:13)
        NSColor.controlBackgroundColor.withAlphaComponent(0.88).setFill(); shape.fill()
        NSColor.separatorColor.withAlphaComponent(0.3).setStroke(); shape.lineWidth = 0.5; shape.stroke()
    }
}

final class ResourceChartCard: ChartSurface {
    let title:NSTextField
    let value = NSTextField(labelWithString:"")
    let chart:HistoryChart
    private let language:InterfaceLanguage
    init(_ name:String,symbol:String,tint:NSColor,language:InterfaceLanguage,series:@escaping(SystemHistorySample)->Double?) {
        self.title = NSTextField(labelWithString:name); self.language = language
        chart = HistoryChart(tint:tint,language:language,value:series)
        super.init(frame:.zero)
        title.font = .systemFont(ofSize:11,weight:.semibold); title.textColor = .secondaryLabelColor
        value.font = .monospacedDigitSystemFont(ofSize:22,weight:.medium)
        let icon = NSImageView(image:NSImage(systemSymbolName:symbol,accessibilityDescription:nil) ?? NSImage())
        icon.contentTintColor = tint; icon.setAccessibilityElement(false)
        for item in [title,value,icon,chart] { item.translatesAutoresizingMaskIntoConstraints = false; addSubview(item) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant:100),
            title.leadingAnchor.constraint(equalTo:leadingAnchor,constant:12),title.topAnchor.constraint(equalTo:topAnchor,constant:11),
            title.trailingAnchor.constraint(lessThanOrEqualTo:icon.leadingAnchor,constant:-4),
            icon.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-12),icon.centerYAnchor.constraint(equalTo:title.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant:14),icon.heightAnchor.constraint(equalToConstant:14),
            value.leadingAnchor.constraint(equalTo:title.leadingAnchor),value.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-10),
            value.topAnchor.constraint(equalTo:title.bottomAnchor,constant:5),
            chart.leadingAnchor.constraint(equalTo:leadingAnchor,constant:10),chart.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-10),
            chart.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-9),chart.heightAnchor.constraint(equalToConstant:30)
        ])
        toolTip = language.text("Last 60 seconds. Newest measurements are on the right. Gaps mean unavailable data.","Последние 60 секунд. Новые измерения справа. Разрывы означают недоступные данные.")
    }
    required init?(coder:NSCoder) { fatalError("Use init(name:symbol:tint:language:series:)") }
    func update(_ text:String,samples:[SystemHistorySample],now:TimeInterval) {
        value.stringValue = text
        value.font = text.contains(where:\.isNumber) ? .monospacedDigitSystemFont(ofSize:22,weight:.medium) : .systemFont(ofSize:13,weight:.medium)
        value.setAccessibilityLabel(title.stringValue + ", " + text)
        chart.update(samples,now:now,label:title.stringValue + language.text(", history over the last 60 seconds",", история за последние 60 секунд"))
    }
}

final class MemoryPressureCard: ChartSurface {
    let status = NSTextField(labelWithString:"")
    let used = NSTextField(labelWithString:"")
    let swap = NSTextField(labelWithString:"")
    let chart:HistoryChart
    init(language:InterfaceLanguage) {
        chart = HistoryChart(tint:.systemGreen,category:.memoryPressure,language:language,value:{ HistoryPlot.pressureLevel($0.pressure) })
        super.init(frame:.zero)
        let title = NSTextField(labelWithString:language.text("Memory Pressure","Нагрузка памяти"))
        title.font = .systemFont(ofSize:13,weight:.semibold)
        status.font = .systemFont(ofSize:12,weight:.semibold)
        used.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular)
        swap.font = .monospacedDigitSystemFont(ofSize:11,weight:.regular)
        used.textColor = .secondaryLabelColor; swap.textColor = .secondaryLabelColor
        for item in [title,status,used,swap,chart] { item.translatesAutoresizingMaskIntoConstraints = false; addSubview(item) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant:116),
            title.leadingAnchor.constraint(equalTo:leadingAnchor,constant:12),title.topAnchor.constraint(equalTo:topAnchor,constant:12),
            status.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-12),status.centerYAnchor.constraint(equalTo:title.centerYAnchor),
            title.trailingAnchor.constraint(lessThanOrEqualTo:status.leadingAnchor,constant:-8),
            chart.leadingAnchor.constraint(equalTo:leadingAnchor,constant:12),chart.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-12),
            chart.topAnchor.constraint(equalTo:title.bottomAnchor,constant:9),chart.heightAnchor.constraint(equalToConstant:38),
            used.leadingAnchor.constraint(equalTo:leadingAnchor,constant:12),used.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-12),
            swap.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-12),swap.centerYAnchor.constraint(equalTo:used.centerYAnchor),
            used.trailingAnchor.constraint(lessThanOrEqualTo:swap.leadingAnchor,constant:-10)
        ])
        toolTip = language.text("OS memory pressure: normal, elevated or critical. This chart shows categories, not RAM usage percent.","Нагрузка на память по данным ОС: нормальная, повышенная или критическая. Это категории, а не процент занятой RAM.")
    }
    required init?(coder:NSCoder) { fatalError("Use init(language:)") }
}

final class ThermalCard: ChartSurface {
    let status = NSTextField(labelWithString:"")
    let chart:HistoryChart
    private let icon = NSImageView(image:NSImage(systemSymbolName:"thermometer.medium",accessibilityDescription:nil) ?? NSImage())
    private let language:InterfaceLanguage
    init(language:InterfaceLanguage) {
        self.language = language
        chart = HistoryChart(tint:.systemGreen,category:.thermal,language:language,value:{ HistoryPlot.thermalLevel($0.thermal) })
        super.init(frame:.zero)
        let title = NSTextField(labelWithString:language.text("Thermal","Нагрев"))
        title.font = .systemFont(ofSize:13,weight:.semibold)
        status.font = .systemFont(ofSize:13,weight:.medium)
        icon.contentTintColor = .secondaryLabelColor; icon.setAccessibilityElement(false)
        for item in [title,status,icon,chart] { item.translatesAutoresizingMaskIntoConstraints = false; addSubview(item) }
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant:116),
            title.leadingAnchor.constraint(equalTo:leadingAnchor,constant:12),title.topAnchor.constraint(equalTo:topAnchor,constant:12),
            title.trailingAnchor.constraint(lessThanOrEqualTo:icon.leadingAnchor,constant:-4),
            icon.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-12),icon.centerYAnchor.constraint(equalTo:title.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant:12),icon.heightAnchor.constraint(equalToConstant:14),
            status.leadingAnchor.constraint(equalTo:title.leadingAnchor),status.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-12),
            status.topAnchor.constraint(equalTo:title.bottomAnchor,constant:5),
            chart.leadingAnchor.constraint(equalTo:leadingAnchor,constant:10),chart.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-10),
            chart.heightAnchor.constraint(equalToConstant:38),chart.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-12)
        ])
        toolTip = language.text("Thermal state, not degrees. A normal reading can also mean the system does not support thermal reporting.","Тепловое состояние, без градусов. Нормальное значение также может означать отсутствие поддержки измерений.")
    }
    required init?(coder:NSCoder) { fatalError("Use init(language:)") }
    func update(_ thermal:Int?,samples:[SystemHistorySample],now:TimeInterval) {
        let names = HistoryCategory.thermal.names(language)
        status.stringValue = thermal.flatMap { names.indices.contains($0) ? names[$0] : nil } ?? language.text("Unavailable","Недоступно")
        status.textColor = .labelColor
        icon.contentTintColor = ResourceColors.thermal(thermal)
        status.setAccessibilityLabel(language.text("Thermal: ","Нагрев: ") + status.stringValue)
        chart.update(samples,now:now,label:language.text("Thermal history, last 60 seconds. Categories: normal, elevated, high, critical.","История нагрева за 60 секунд. Категории: нормальный, повышенный, высокий, критический."))
    }
}

final class ResourceBar: NSView {
    var fraction:Double? { didSet { needsDisplay = true } }
    var tint:NSColor = .systemBlue { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.labelColor.withAlphaComponent(0.09).setFill()
        NSBezierPath(roundedRect:bounds,xRadius:2,yRadius:2).fill()
        guard let fraction, fraction.isFinite, fraction > 0 else { return }
        tint.setFill()
        NSBezierPath(roundedRect:NSRect(x:0,y:0,width:bounds.width * min(1,fraction),height:bounds.height),xRadius:2,yRadius:2).fill()
    }
}

final class ResourceValueCell: NSTableCellView {
    let bar = ResourceBar()
    override init(frame:NSRect) {
        super.init(frame:frame)
        let field = NSTextField(labelWithString:"")
        field.font = .monospacedDigitSystemFont(ofSize:12,weight:.regular); field.alignment = .right
        field.translatesAutoresizingMaskIntoConstraints = false; addSubview(field); textField = field
        bar.translatesAutoresizingMaskIntoConstraints = false; bar.setAccessibilityElement(false); addSubview(bar)
        NSLayoutConstraint.activate([
            field.leadingAnchor.constraint(equalTo:leadingAnchor),field.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-6),
            field.centerYAnchor.constraint(equalTo:centerYAnchor,constant:-4),
            bar.leadingAnchor.constraint(equalTo:leadingAnchor,constant:10),bar.trailingAnchor.constraint(equalTo:field.trailingAnchor),
            bar.bottomAnchor.constraint(equalTo:bottomAnchor,constant:-5),bar.heightAnchor.constraint(equalToConstant:3)
        ])
    }
    required init?(coder:NSCoder) { fatalError("Use init(frame:)") }
}
