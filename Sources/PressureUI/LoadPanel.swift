import AppKit
#if canImport(PressureCore)
import PressureCore
#endif

public struct InterfaceLanguage {
    public let russian: Bool
    public init(russian: Bool = Locale.preferredLanguages.first?.hasPrefix("ru") == true) { self.russian = russian }
    public func text(_ en: String, _ ru: String) -> String { russian ? ru : en }
    public func zone(_ zone: LoadZone) -> String {
        switch zone {
        case .normal: return text("Normal load", "Нормальная нагрузка")
        case .elevated: return text("Elevated load", "Повышенная нагрузка")
        case .high: return text("High load", "Высокая нагрузка")
        }
    }
    public func reason(_ assessment: LoadAssessment) -> String {
        guard assessment.zone != .normal else { return text("Load is normal.", "Нагрузка в норме.") }
        switch assessment.factor {
        case .memory: return text("Memory pressure is elevated.", "Нагрузка на память.")
        case .thermal: return text("Thermal load is elevated.", "Повышенная тепловая нагрузка.")
        case .cpu: return text("CPU load is elevated.", "Нагрузка на процессор.")
        case .gpu: return text("GPU load is elevated.", "Нагрузка на графический процессор.")
        }
    }
    public func bytes(_ value: UInt64) -> String {
        // Keep the same units in both locales; avoid inheriting the test host's language.
        String(format: "%.1f %@", Double(value) / 1_073_741_824, text("GiB", "ГиБ"))
    }
}

public enum LoadIndicator {
    public static func color(_ zone: LoadZone) -> NSColor {
        switch zone { case .normal: return .systemGreen; case .elevated: return .systemOrange; case .high: return .systemRed }
    }
    public static func image(_ assessment: LoadAssessment?) -> NSImage {
        let image = NSImage(size: NSSize(width: 28, height: 24), flipped: false) { rect in
            let circle = NSBezierPath(ovalIn: NSRect(x: 3,y: 1,width: 22,height: 22))
            if let assessment { color(assessment.zone).setFill(); circle.fill() }
            else { NSColor.secondaryLabelColor.setStroke(); circle.lineWidth = 1.5; circle.stroke() }
            let value = (assessment.map { String($0.score) } ?? "?") as NSString
            let attributes: [NSAttributedString.Key: Any] = [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 13,weight: .semibold),
                .foregroundColor: assessment == nil ? NSColor.labelColor : NSColor.black
            ]
            let size = value.size(withAttributes: attributes)
            value.draw(at:NSPoint(x: (rect.width-size.width)/2,y:(rect.height-size.height)/2),withAttributes:attributes)
            return true
        }
        image.isTemplate = false
        return image
    }
}

private final class PanelBackground: NSView {
    override var isOpaque: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.windowBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

private final class MetricCard: NSView {
    let title = NSTextField(labelWithString: "")
    let value = NSTextField(labelWithString: "")
    init(_ name: String, numeric: Bool = true) {
        super.init(frame:.zero)
        translatesAutoresizingMaskIntoConstraints = false
        title.stringValue = name; title.font = .systemFont(ofSize:11); title.textColor = .secondaryLabelColor
        value.font = numeric ? .monospacedDigitSystemFont(ofSize:17,weight:.semibold) : .systemFont(ofSize:14,weight:.semibold)
        for field in [title,value] { field.translatesAutoresizingMaskIntoConstraints = false; addSubview(field) }
        NSLayoutConstraint.activate([
            title.leadingAnchor.constraint(equalTo:leadingAnchor,constant:12), title.trailingAnchor.constraint(equalTo:trailingAnchor,constant:-10),
            title.topAnchor.constraint(equalTo:topAnchor,constant:9),
            value.leadingAnchor.constraint(equalTo:title.leadingAnchor), value.trailingAnchor.constraint(equalTo:title.trailingAnchor),
            value.topAnchor.constraint(equalTo:title.bottomAnchor,constant:5), heightAnchor.constraint(equalToConstant:64)
        ])
    }
    required init?(coder:NSCoder) { fatalError("Use init(name:)") }
    override func draw(_ dirtyRect:NSRect) {
        NSColor.labelColor.withAlphaComponent(0.055).setFill()
        NSBezierPath(roundedRect:bounds,xRadius:12,yRadius:12).fill()
    }
    func update(_ text:String) {
        value.stringValue = text
        value.setAccessibilityLabel("\(title.stringValue), \(text)")
    }
}

public final class LoadPanel: NSViewController, NSTableViewDataSource, NSTableViewDelegate {
    public static let size = NSSize(width:440,height:716)
    public let language: InterfaceLanguage
    private let heading = NSTextField(labelWithString: "")
    private let reason = NSTextField(wrappingLabelWithString: "")
    private let state = NSTextField(labelWithString: "")
    private var cpuCard: MetricCard!
    private var gpuCard: MetricCard!
    private var memoryCard: MetricCard!
    private var pressureCard: MetricCard!
    private var swapCard: MetricCard!
    private var thermalCard: MetricCard!
    public let rankingControl = NSSegmentedControl()
    public private(set) var sortMode: AppSort = .memory
    private var lastSnapshot: Snapshot?
    private var lastAssessment: LoadAssessment?
    private var lastNow: TimeInterval = 0
    private var lastSleeping = false
    private let empty = NSTextField(wrappingLabelWithString: "")
    public let table = NSTableView()
    private var apps: [AppReading] = []
    public var onAchievements: (() -> Void)?
    @objc private func openAchievements() { onAchievements?() }
    public var onTerminate: ((AppReading, Bool) -> Void)?
    public var onSoundPreview: ((SoundEvent) -> Void)?
    private let preview = NSPopUpButton(frame:.zero,pullsDown:true)
    public var onSoundChanged: ((Bool, SoundPack) -> Void)?
    private let closeButton = NSButton()
    private let forceButton = NSButton()
    private let actionStatus = NSTextField(wrappingLabelWithString: "")
    private let soundEnabled = NSButton(checkboxWithTitle: "", target: nil, action: nil)
    private let soundPack = NSPopUpButton()
    public func configureSound(muted: Bool, pack: SoundPack) {
        loadViewIfNeeded()
        soundEnabled.state = muted ? .off : .on
        preview.isEnabled = !muted
        soundPack.selectItem(at: pack == .calm ? 0 : 1)
    }
    public func showActionStatus(_ message: String) { actionStatus.stringValue = message; actionStatus.isHidden = message.isEmpty }
    @objc private func rankingChanged() {
        if let mode = AppSort(rawValue:rankingControl.selectedSegment) { setSortMode(mode) }
    }
    public func setSortMode(_ mode: AppSort) {
        loadViewIfNeeded(); sortMode = mode; rankingControl.selectedSegment = mode.rawValue
        render(lastSnapshot,assessment:lastAssessment,now:lastNow,sleeping:lastSleeping)
    }
    public func tableViewSelectionDidChange(_ notification: Notification) { updateActions() }
    private func updateActions() {
        let eligible = apps.indices.contains(table.selectedRow) && AppTerminationTarget.isEligible(apps[table.selectedRow])
        closeButton.isEnabled = eligible; forceButton.isEnabled = eligible
    }
    @objc private func closeSelected() { act(force: false) }
    @objc private func forceSelected() { act(force: true) }
    private func act(force: Bool) {
        guard apps.indices.contains(table.selectedRow) else { return }
        let target = apps[table.selectedRow]
        guard AppTerminationTarget.isEligible(target) else { return }
        onTerminate?(target, force)
    }
    @objc private func previewSound() {
        guard preview.indexOfSelectedItem > 0 else { return }
        onSoundPreview?(preview.indexOfSelectedItem == 1 ? .load : .launch)
    }
    @objc private func soundChanged() {
        preview.isEnabled = soundEnabled.state == .on
        onSoundChanged?(soundEnabled.state != .on, soundPack.indexOfSelectedItem == 0 ? .calm : .comic)
    }
    public init(language: InterfaceLanguage = InterfaceLanguage()) {
        self.language = language
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(language:)") }
    private func text(_ en: String,_ ru: String) -> String { language.text(en,ru) }
    private func label(_ value: String, size: CGFloat = 12) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString:value)
        label.font = .systemFont(ofSize:size); return label
    }
    public override func loadView() {
        view = PanelBackground(frame:NSRect(origin:.zero,size:Self.size))
        let stack = NSStackView(); stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 8
        stack.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:20),
            stack.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-20),
            stack.topAnchor.constraint(equalTo:view.topAnchor,constant:20),
            stack.bottomAnchor.constraint(lessThanOrEqualTo:view.bottomAnchor,constant:-16)
        ])
        heading.font = .systemFont(ofSize:19,weight:.semibold)
        stack.addArrangedSubview(heading)
        let achievements=NSButton(title:text("Achievements…", "Достижения…"),target:self,action:#selector(openAchievements)); achievements.bezelStyle = .rounded; stack.addArrangedSubview(achievements)
        reason.font = .systemFont(ofSize:13); stack.addArrangedSubview(reason)
        state.font = .systemFont(ofSize:11); state.textColor = .secondaryLabelColor; stack.addArrangedSubview(state)
        cpuCard = MetricCard("CPU"); gpuCard = MetricCard("GPU")
        memoryCard = MetricCard(text("Memory", "Память"))
        pressureCard = MetricCard(text("Memory pressure", "Нагрузка памяти"),numeric:false)
        swapCard = MetricCard("Swap"); thermalCard = MetricCard(text("Thermal", "Нагрев"),numeric:false)
        cpuCard.toolTip = text("Share of all CPU cores. The score smooths CPU over 10 seconds.", "Доля мощности всех ядер. Для балла CPU сглаживается за 10 секунд.")
        gpuCard.toolTip = text("Driver-reported GPU utilization; highest value for multiple GPUs. Smoothed over 10 seconds for the score.", "Загрузка GPU по данным драйвера; максимум для нескольких GPU. Для балла сглаживается за 10 секунд.")
        swapCard.toolTip = text("Allocated swap alone does not mean overload.", "Занятый swap сам по себе не означает перегрузку.")
        thermalCard.toolTip = text("OS thermal state, not a temperature. Nominal can mean unsupported hardware.", "Тепловое состояние ОС, не температура. Номинальное может означать отсутствие поддержки.")
        let cards = NSStackView(); cards.orientation = .vertical; cards.spacing = 8
        for fields in [[cpuCard!,gpuCard!,memoryCard!],[pressureCard!,swapCard!,thermalCard!]] {
            let row = NSStackView(views:fields); row.distribution = .fillEqually; row.spacing = 8
            row.translatesAutoresizingMaskIntoConstraints = false; cards.addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo:cards.widthAnchor).isActive = true
        }
        stack.addArrangedSubview(cards)
        stack.setCustomSpacing(16,after:state)
        rankingControl.segmentCount = 3; rankingControl.trackingMode = .selectOne
        for (index,title) in [text("Memory", "Память"),"CPU","GPU"].enumerated() { rankingControl.setLabel(title,forSegment:index) }
        rankingControl.selectedSegment = sortMode.rawValue; rankingControl.target = self; rankingControl.action = #selector(rankingChanged)
        rankingControl.setAccessibilityLabel(text("Rank applications by", "Сортировать приложения по"))
        stack.addArrangedSubview(rankingControl); stack.setCustomSpacing(16,after:cards)
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let columns:[(String,String,CGFloat)] = [("name",text("Application", "Приложение"),270),("value",text("Memory", "Память"),100)]
        for (id,title,width) in columns {
            let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier(id)); column.title = title; column.width = width
            column.minWidth = width; column.maxWidth = width; table.addTableColumn(column)
        }
        table.rowHeight = 36; table.intercellSpacing = NSSize(width:6,height:2)
        table.backgroundColor = .clear; table.usesAlternatingRowBackgroundColors = false
        table.allowsColumnReordering = false; table.allowsColumnResizing = false
        table.dataSource = self; table.delegate = self
        table.setAccessibilityLabel(text("Five applications by resource usage", "Пять приложений по потреблению ресурсов"))
        scroll.documentView = table
        scroll.heightAnchor.constraint(equalToConstant:228).isActive = true
        stack.addArrangedSubview(scroll)
        empty.font = .systemFont(ofSize:12); empty.isHidden = true; stack.addArrangedSubview(empty)
        closeButton.title = text("Quit", "Завершить")
        closeButton.target = self; closeButton.action = #selector(closeSelected); closeButton.bezelStyle = .rounded
        forceButton.title = text("Force quit…", "Принудительно…")
        forceButton.target = self; forceButton.action = #selector(forceSelected); forceButton.bezelStyle = .rounded
        let actions = NSStackView(views: [closeButton, forceButton]); actions.spacing = 8
        stack.addArrangedSubview(actions)
        actionStatus.font = .systemFont(ofSize:11)
        actionStatus.setAccessibilityLabel(text("Application action result", "Результат действия с приложением"))
        actionStatus.isHidden = true
        stack.addArrangedSubview(actionStatus)
        soundEnabled.title = text("Sounds", "Звуки")
        soundEnabled.target = self; soundEnabled.action = #selector(soundChanged)
        soundPack.addItems(withTitles: [text("Calm", "Спокойный"), text("Comic", "Комичный")])
        soundPack.target = self; soundPack.action = #selector(soundChanged)
        soundPack.setAccessibilityLabel(text("Sound pack", "Звуковой пакет"))
        preview.addItems(withTitles: [text("Listen", "Прослушать"),text("High load", "Высокая нагрузка"),text("Application launch", "Запуск приложения")])
        preview.target = self; preview.action = #selector(previewSound)
        let sounds = NSStackView(views: [soundEnabled, soundPack, preview]); sounds.spacing = 12
        stack.addArrangedSubview(sounds)
        updateActions()
        let quit = NSButton(title:text("Quit Pressure", "Завершить Pressure"),target:NSApp,action:#selector(NSApplication.terminate(_:)))
        quit.bezelStyle = .rounded; quit.keyEquivalent = "q"; stack.addArrangedSubview(quit)
        for item in [heading,reason,state,cards,rankingControl,scroll,empty,actionStatus] {
            item.translatesAutoresizingMaskIntoConstraints = false
            item.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        }
    }
    public func render(_ snapshot: Snapshot?, assessment: LoadAssessment?, now: TimeInterval, sleeping: Bool = false) {
        loadViewIfNeeded()
        lastSnapshot = snapshot; lastAssessment = assessment; lastNow = now; lastSleeping = sleeping
        let stale = snapshot?.isStale(now:now) == true
        let validAssessment = stale ? nil : assessment
        let missing = text("Unavailable", "Недоступно")
        if let assessment = validAssessment {
            heading.stringValue = "\(assessment.score)/10 · \(language.zone(assessment.zone))"
            reason.stringValue = language.reason(assessment)
        } else {
            heading.stringValue = snapshot == nil ? text("Measuring…", "Измеряем…") : text("Not enough data", "Недостаточно данных")
            reason.stringValue = stale ? text("Measurements are stale. Waiting for a fresh sample.", "Данные устарели. Ждём нового измерения.") : text("The score needs CPU, GPU, memory pressure and thermal data.", "Для балла нужны CPU, GPU, нагрузка на память и thermal.")
        }
        state.isHidden = !sleeping && !stale
        state.stringValue = sleeping ? text("Paused during sleep", "Пауза на время сна") : text("Last recorded values", "Последние полученные значения")
        cpuCard.update(snapshot?.cpu.value.map { String(format:"%.1f%%",$0) } ?? missing)
        gpuCard.update(snapshot?.gpu.value.map { String(format:"%.1f%%",$0) } ?? missing)
        memoryCard.update(snapshot?.memory.value.map(language.bytes) ?? missing)
        memoryCard.toolTip = snapshot.map { s in text("Total RAM: ", "Всего памяти: ") + language.bytes(s.totalMemory) + "\n" + text("Active minus purgeable pages, plus wired and compressor. Differs from Activity Monitor.", "Активные страницы без освобождаемых, плюс wired и compressor. Отличается от «Мониторинга системы».") }
        swapCard.update(snapshot?.swap.value.map(language.bytes) ?? missing)
        pressureCard.update(snapshot?.pressure.value.map {
            switch $0 { case .normal: return text("Normal", "Нормальная"); case .warning: return text("Elevated", "Повышенная"); case .critical: return text("Critical", "Критическая") }
        } ?? missing)
        let thermalNames = [text("Nominal", "Номинальный"),text("Fair", "Умеренный"),text("Serious", "Серьёзный"),text("Critical", "Критический")]
        thermalCard.update(snapshot.flatMap { (0...3).contains($0.thermal) ? thermalNames[$0.thermal] : nil } ?? missing)
        let title = sortMode == .memory ? text("Memory", "Память") : sortMode == .cpu ? "CPU" : "GPU"
        table.tableColumns.last?.title = title
        let note = sortMode == .gpu
            ? text("GPU time per wall-time interval across the app and its helpers. Concurrent queues can exceed 100%. These values do not add up to total GPU utilization.", "GPU-время приложения и его помощников за интервал. Перекрытие очередей может дать больше 100%. Эти значения не складываются в общую загрузку GPU.")
            : text("CPU is a share of all cores. System and unavailable processes can also contribute to load; this ranking does not prove the cause of slowdowns.", "CPU от мощности всех ядер. Системные и недоступные процессы тоже могут создавать нагрузку; топ не доказывает причину тормозов.")
        table.toolTip = note; table.setAccessibilityHelp(note); rankingControl.toolTip = note
        table.setAccessibilityLabel(text("Top five applications by ", "Топ-5 приложений по ") + title)
        let previousSelection = table.selectedRow >= 0 && table.selectedRow < apps.count ? key(apps[table.selectedRow]) : nil
        apps = stale || snapshot?.enumerationFailed == true ? [] : AppRanking.top(snapshot?.apps ?? [],by:sortMode)
        table.reloadData()
        if let previousSelection, let row = apps.firstIndex(where:{key($0)==previousSelection}) { table.selectRowIndexes(IndexSet(integer:row),byExtendingSelection:false) }
        else { table.deselectAll(nil) }
        updateActions()
        empty.isHidden = !apps.isEmpty
        empty.stringValue = stale ? text("Waiting for a new application sample.", "Ждём нового измерения приложений.") : (sortMode == .gpu ? text("Per-app GPU measurements are unavailable or still warming up.", "GPU приложений недоступен или ещё измеряется.") : text("No application measurements are available yet.", "Пока нет доступных измерений приложений."))
    }
    private func key(_ app: AppReading) -> String {
        "\(app.root.bundlePath)|\(app.root.pid)|\(app.identity?.startSeconds ?? 0)|\(app.identity?.startMicroseconds ?? 0)"
    }
    public func numberOfRows(in tableView: NSTableView) -> Int { apps.count }
    public func tableView(_ tableView:NSTableView, viewFor tableColumn:NSTableColumn?, row:Int) -> NSView? {
        guard let tableColumn, apps.indices.contains(row) else { return nil }
        let identifier = tableColumn.identifier
        let cell = (tableView.makeView(withIdentifier:identifier,owner:self) as? NSTableCellView) ?? NSTableCellView()
        if cell.textField == nil {
            cell.identifier = identifier
            let field = NSTextField(labelWithString:""); field.translatesAutoresizingMaskIntoConstraints = false
            field.font = identifier.rawValue == "name" ? .systemFont(ofSize:12) : .monospacedDigitSystemFont(ofSize:12,weight:.regular)
            field.maximumNumberOfLines = 2; field.lineBreakMode = .byTruncatingTail
            cell.addSubview(field); cell.textField = field
            NSLayoutConstraint.activate([field.leadingAnchor.constraint(equalTo:cell.leadingAnchor),field.trailingAnchor.constraint(equalTo:cell.trailingAnchor),field.centerYAnchor.constraint(equalTo:cell.centerYAnchor)])
        }
        let app = apps[row]
        if identifier.rawValue == "value" {
            if sortMode == .memory { cell.textField?.stringValue = app.footprint.map(language.bytes) ?? "—" }
            else { cell.textField?.stringValue = (sortMode == .gpu ? app.gpu : app.cpu).map { String(format:"%.1f%%",$0) } ?? "—" }
        } else {
            let incomplete = app.incomplete || (sortMode == .memory ? app.footprint == nil : sortMode == .cpu ? app.cpu == nil : app.gpu == nil)
            cell.textField?.stringValue = app.root.name + (incomplete ? "\n" + text("Partial measurements", "Неполные измерения") : "")
            cell.toolTip = app.root.name
        }
        cell.textField?.setAccessibilityLabel("\(app.root.name), \(tableColumn.title), \(cell.textField?.stringValue ?? "")")
        return cell
    }
}
