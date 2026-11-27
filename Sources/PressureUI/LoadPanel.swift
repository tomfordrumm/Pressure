import AppKit
import QuartzCore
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

public final class LoadPanel: NSViewController, NSTableViewDataSource, NSTableViewDelegate, NSMenuDelegate {
    public static let size = NSSize(width:464,height:650)
    public let language: InterfaceLanguage
    private let heading = NSTextField(labelWithString: "")
    private let reason = NSTextField(wrappingLabelWithString: "")
    private let state = NSTextField(wrappingLabelWithString: "")
    private let contentStack = NSStackView()
    private var cpuCard: ResourceChartCard!
    private var gpuCard: ResourceChartCard!
    private var memoryCard: ResourceChartCard!
    private var pressureCard: MemoryPressureCard!
    private var thermalCard: ThermalCard!
    private let indicator = StatusDot()
    private let historyRange = NSTextField(labelWithString:"")
    private var historySamples:[SystemHistorySample] = []
    public let appActions = NSPopUpButton(frame:.zero,pullsDown:true)
    public let commands = NSPopUpButton(frame:.zero,pullsDown:true)
    private var capturedTarget:AppReading?
    private var appMenuItems:[(heading:NSMenuItem,quit:NSMenuItem,force:NSMenuItem)] = []
    public let rankingControl = NSSegmentedControl()
    public private(set) var sortMode: AppSort = .memory
    private var lastSnapshot: Snapshot?
    private var lastAssessment: LoadAssessment?
    private var lastNow: TimeInterval = 0
    private var lastSleeping = false
    private var chartPanelVisible = false
    private var chartClock = HistoryMotionClock()
    private(set) var chartDisplayLink:CADisplayLink?
    private let empty = NSTextField(wrappingLabelWithString: "")
    public let table = NSTableView()
    private var apps: [AppReading] = []
    public var onAchievements: (() -> Void)?
    @objc private func openAchievements() { onAchievements?() }
    public var onTerminate: ((AppReading, Bool) -> Void)?
    public var onSettings: (() -> Void)?
    @objc private func openSettings() { onSettings?() }
    public var onCheckForUpdates: (() -> Void)?
    @objc private func checkForUpdates() { onCheckForUpdates?() }
    private let actionStatus = NSTextField(wrappingLabelWithString: "")
    public func showActionStatus(_ message: String) {
        loadViewIfNeeded()
        let changed = actionStatus.stringValue != message
        actionStatus.stringValue = message
        actionStatus.isHidden = message.isEmpty
        updatePreferredSize()
        if changed && !message.isEmpty, let window = view.window {
            NSAccessibility.post(element: window, notification: .announcementRequested, userInfo: [
                .announcement: message, .priority: NSAccessibilityPriorityLevel.medium.rawValue
            ])
        }
    }
    private func updatePreferredSize() {
        view.layoutSubtreeIfNeeded()
        preferredContentSize = NSSize(width:Self.size.width, height:max(Self.size.height, ceil(contentStack.fittingSize.height) + 32))
    }
    @objc private func rankingChanged() {
        if let mode = AppSort(rawValue:rankingControl.selectedSegment) { setSortMode(mode) }
    }
    public func setSortMode(_ mode: AppSort) {
        loadViewIfNeeded(); sortMode = mode; rankingControl.selectedSegment = mode.rawValue
        render(lastSnapshot,assessment:lastAssessment,now:lastNow,sleeping:lastSleeping)
    }
    public func tableViewSelectionDidChange(_ notification: Notification) { updateActions() }
    private func updateActions() {
        appActions.isEnabled = apps.indices.contains(table.selectedRow) && AppTerminationTarget.isEligible(apps[table.selectedRow])
    }
    public func menuWillOpen(_ menu:NSMenu) {
        guard menu === appActions.menu || menu === table.menu else { return }
        if menu === table.menu, apps.indices.contains(table.clickedRow) {
            table.selectRowIndexes(IndexSet(integer:table.clickedRow),byExtendingSelection:false)
        }
        capturedTarget = apps.indices.contains(table.selectedRow) ? apps[table.selectedRow] : nil
        let eligible = capturedTarget.map(AppTerminationTarget.isEligible) ?? false
        for items in appMenuItems {
            items.heading.title = capturedTarget?.root.name ?? text("Select an application", "Выберите приложение")
            items.quit.isEnabled = eligible; items.force.isEnabled = eligible
        }
    }
    @objc private func closeSelected() { act(force:false) }
    @objc private func forceSelected() { act(force:true) }
    private func act(force:Bool) {
        // Menu tracking may outlive a snapshot. Never resolve its command by a new row index.
        guard let target = capturedTarget, AppTerminationTarget.isEligible(target) else { return }
        capturedTarget = nil
        onTerminate?(target,force)
    }
    private func makeActionsMenu(popup:Bool) -> NSMenu {
        let menu = NSMenu(); menu.autoenablesItems = false; menu.delegate = self
        if popup { menu.addItem(NSMenuItem(title:text("Actions…", "Действия…"),action:nil,keyEquivalent:"")) }
        let heading = NSMenuItem(title:text("Select an application", "Выберите приложение"),action:nil,keyEquivalent:"")
        heading.isEnabled = false; menu.addItem(heading); menu.addItem(.separator())
        let quit = NSMenuItem(title:text("Quit App", "Завершить приложение"),action:#selector(closeSelected),keyEquivalent:"")
        let force = NSMenuItem(title:text("Force Quit…", "Завершить принудительно…"),action:#selector(forceSelected),keyEquivalent:"")
        quit.target = self; force.target = self; quit.isEnabled = false; force.isEnabled = false
        menu.addItem(quit); menu.addItem(force)
        appMenuItems.append((heading,quit,force))
        return menu
    }
    public init(language: InterfaceLanguage = InterfaceLanguage()) {
        self.language = language
        super.init(nibName:nil,bundle:nil)
    }
    required init?(coder: NSCoder) { fatalError("Use init(language:)") }
    private func text(_ en: String,_ ru: String) -> String { language.text(en,ru) }
    public override func viewDidAppear() {
        super.viewDidAppear(); chartPanelVisible = true
        chartClock.update(now:lastNow,uptime:ProcessInfo.processInfo.systemUptime,continuous:false)
        updateChartMotion()
    }
    public override func viewDidDisappear() {
        chartPanelVisible = false; updateChartMotion(); super.viewDidDisappear()
    }
    @objc private func chartMotionPreferenceChanged(_ notification:Notification) { updateChartMotion() }
    private func updateChartMotion() {
        guard isViewLoaded else { return }
        let enabled = chartPanelVisible && !lastSleeping && lastSnapshot?.isStale(now:lastNow) == false
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        for chart in [cpuCard?.chart,gpuCard?.chart,memoryCard?.chart,pressureCard?.chart,thermalCard?.chart] {
            chart?.setMotionEnabled(enabled)
        }
        if enabled, chartDisplayLink == nil {
            let target = HistoryFrameTarget { [weak self] in self?.advanceChartFrame() }
            let link = view.displayLink(target:target,selector:#selector(HistoryFrameTarget.frame(_:)))
            link.preferredFrameRateRange = CAFrameRateRange(minimum:30,maximum:30,preferred:30)
            link.add(to:.main,forMode:.common); chartDisplayLink = link
        } else if !enabled {
            chartDisplayLink?.invalidate(); chartDisplayLink = nil
        }
        advanceChartFrame()
    }
    private func advanceChartFrame() {
        guard chartDisplayLink != nil else { return }
        let time = chartClock.time(at:ProcessInfo.processInfo.systemUptime) - SystemHistory.presentationDelay
        for chart in [cpuCard?.chart,gpuCard?.chart,memoryCard?.chart,pressureCard?.chart,thermalCard?.chart] {
            chart?.presentFrame(at:time)
        }
    }
    deinit {
        chartDisplayLink?.invalidate()
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }
    public override func loadView() {
        let background = NSVisualEffectView(frame:NSRect(origin:.zero,size:Self.size))
        background.material = .popover
        background.blendingMode = .behindWindow
        background.state = .active
        view = background
        let stack = contentStack
        stack.orientation = .vertical; stack.alignment = .leading; stack.spacing = 12
        stack.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo:view.leadingAnchor,constant:16),
            stack.trailingAnchor.constraint(equalTo:view.trailingAnchor,constant:-16),
            stack.topAnchor.constraint(equalTo:view.topAnchor,constant:16),
            stack.bottomAnchor.constraint(lessThanOrEqualTo:view.bottomAnchor,constant:-16)
        ])
        heading.font = .systemFont(ofSize:24,weight:.semibold)
        indicator.setAccessibilityElement(false)
        indicator.widthAnchor.constraint(equalToConstant:11).isActive = true
        indicator.heightAnchor.constraint(equalToConstant:11).isActive = true
        let headline = NSStackView(views:[indicator,heading]); headline.spacing = 9
        reason.font = .systemFont(ofSize:13); reason.textColor = .secondaryLabelColor
        state.font = .systemFont(ofSize:11); state.textColor = .secondaryLabelColor; state.isHidden = true
        let summary = NSStackView(views:[headline,reason,state])
        summary.orientation = .vertical; summary.alignment = .leading; summary.spacing = 4
        for field in [reason,state] {
            field.translatesAutoresizingMaskIntoConstraints = false
            field.widthAnchor.constraint(equalTo:summary.widthAnchor).isActive = true
        }
        let achievementsLabel = text("Achievements", "Достижения")
        let trophy = NSButton(title:"",target:self,action:#selector(openAchievements))
        trophy.bezelStyle = .rounded
        trophy.image = NSImage(systemSymbolName:"trophy",accessibilityDescription:nil)?
            .withSymbolConfiguration(.init(pointSize:17,weight:.medium))
        trophy.imagePosition = .imageOnly
        trophy.setAccessibilityLabel(achievementsLabel)
        trophy.toolTip = achievementsLabel
        trophy.widthAnchor.constraint(equalToConstant:40).isActive = true
        trophy.heightAnchor.constraint(equalToConstant:34).isActive = true
        let summaryRow = NSStackView(views:[summary,trophy])
        summaryRow.distribution = .fill
        summaryRow.alignment = .top; summaryRow.spacing = 12
        stack.addArrangedSubview(summaryRow)
        cpuCard = ResourceChartCard("CPU",symbol:"cpu",tint:ResourceColors.cpu,language:language,series:{$0.cpu})
        gpuCard = ResourceChartCard("GPU",symbol:"display",tint:ResourceColors.gpu,language:language,series:{$0.gpu})
        memoryCard = ResourceChartCard("RAM",symbol:"memorychip",tint:ResourceColors.memory,language:language,series:{$0.memoryFraction})
        cpuCard.toolTip = text("Share of all CPU cores. The chart shows raw samples; the score smooths CPU over 10 seconds.","Доля всех ядер. График показывает исходные замеры, балл сглаживает CPU за 10 секунд.")
        gpuCard.toolTip = text("Driver-reported utilization. The chart shows raw samples; the score smooths GPU over 10 seconds.","Загрузка по данным драйвера. График показывает исходные замеры, балл сглаживает GPU за 10 секунд.")
        let cards = NSStackView(views:[cpuCard,gpuCard,memoryCard]); cards.distribution = .fillEqually; cards.spacing = 10
        historyRange.font = .systemFont(ofSize:11); historyRange.textColor = .secondaryLabelColor
        historyRange.alignment = .right
        let resources = NSStackView(views:[cards,historyRange]); resources.orientation = .vertical; resources.spacing = 4
        cards.widthAnchor.constraint(equalTo:resources.widthAnchor).isActive = true
        historyRange.widthAnchor.constraint(equalTo:resources.widthAnchor).isActive = true
        stack.addArrangedSubview(resources)
        pressureCard = MemoryPressureCard(language:language)
        thermalCard = ThermalCard(language:language)
        let conditions = NSStackView(views:[pressureCard,thermalCard]); conditions.spacing = 10
        conditions.alignment = .top
        stack.addArrangedSubview(conditions)
        thermalCard.widthAnchor.constraint(equalTo:memoryCard.widthAnchor).isActive = true
        rankingControl.segmentCount = 3; rankingControl.trackingMode = .selectOne
        for (index,title) in [text("Memory", "Память"),"CPU","GPU"].enumerated() { rankingControl.setLabel(title,forSegment:index) }
        rankingControl.selectedSegment = sortMode.rawValue; rankingControl.target = self; rankingControl.action = #selector(rankingChanged)
        rankingControl.setAccessibilityLabel(text("Rank applications by", "Сортировать приложения по"))
        let applications = NSTextField(labelWithString:text("Applications", "Приложения"))
        applications.font = .systemFont(ofSize:13,weight:.semibold)
        rankingControl.controlSize = .small
        let ranking = NSStackView(views:[applications,NSView(),rankingControl])
        ranking.orientation = .horizontal
        rankingControl.setContentHuggingPriority(.required,for:.horizontal)
        applications.setContentHuggingPriority(.required,for:.horizontal)
        stack.addArrangedSubview(ranking)
        stack.setCustomSpacing(16,after:conditions)
        stack.setCustomSpacing(6,after:ranking)
        let scroll = NSScrollView(); scroll.hasVerticalScroller = true; scroll.drawsBackground = false
        scroll.translatesAutoresizingMaskIntoConstraints = false
        let columns:[(String,String,CGFloat)] = [("name",text("Application", "Приложение"),286),("value",text("Memory", "Память"),100)]
        for (id,title,width) in columns {
            let column = NSTableColumn(identifier:NSUserInterfaceItemIdentifier(id)); column.title = title; column.width = width
            column.minWidth = width; column.maxWidth = width; table.addTableColumn(column)
        }
        table.style = .inset
        table.headerView = nil
        table.rowHeight = 32; table.intercellSpacing = NSSize(width:6,height:2)
        table.backgroundColor = .clear; table.usesAlternatingRowBackgroundColors = false
        table.allowsColumnReordering = false; table.allowsColumnResizing = false
        table.dataSource = self; table.delegate = self
        table.setAccessibilityLabel(text("Five applications by resource usage", "Пять приложений по потреблению ресурсов"))
        scroll.documentView = table
        let appList = NSView()
        appList.addSubview(scroll)
        empty.font = .systemFont(ofSize:12); empty.textColor = .secondaryLabelColor
        empty.alignment = .center; empty.isHidden = true
        empty.translatesAutoresizingMaskIntoConstraints = false; appList.addSubview(empty)
        NSLayoutConstraint.activate([
            appList.heightAnchor.constraint(equalToConstant:178),
            scroll.leadingAnchor.constraint(equalTo:appList.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo:appList.trailingAnchor),
            scroll.topAnchor.constraint(equalTo:appList.topAnchor),
            scroll.bottomAnchor.constraint(equalTo:appList.bottomAnchor),
            empty.leadingAnchor.constraint(equalTo:appList.leadingAnchor,constant:16),
            empty.trailingAnchor.constraint(equalTo:appList.trailingAnchor,constant:-16),
            empty.centerYAnchor.constraint(equalTo:appList.centerYAnchor)
        ])
        stack.addArrangedSubview(appList)
        table.menu = makeActionsMenu(popup:false)
        actionStatus.font = .systemFont(ofSize:11)
        actionStatus.setAccessibilityLabel(text("Application action result", "Результат действия с приложением"))
        actionStatus.isHidden = true; stack.addArrangedSubview(actionStatus)
        let separator = NSBox(); separator.boxType = .separator; stack.addArrangedSubview(separator)
        appActions.menu = makeActionsMenu(popup:true)
        appActions.bezelStyle = .recessed; appActions.controlSize = .small
        appActions.setAccessibilityLabel(text("Actions for selected application", "Действия с выбранным приложением"))
        let menu = NSMenu(); menu.autoenablesItems = false
        let placeholder = NSMenuItem(title:"",action:nil,keyEquivalent:"")
        placeholder.image = NSImage(systemSymbolName:"ellipsis",accessibilityDescription:nil); menu.addItem(placeholder)
        for (title,action,key) in [
            (text("Achievements…", "Достижения…"),#selector(openAchievements),""),
            (text("Settings…", "Настройки…"),#selector(openSettings),",")
        ] {
            let item = NSMenuItem(title:title,action:action,keyEquivalent:key); item.target = self; menu.addItem(item)
        }
        if onCheckForUpdates != nil {
            let item = NSMenuItem(title:text("Check for Updates…", "Проверить обновления…"),
                                  action:#selector(checkForUpdates),keyEquivalent:"")
            item.target = self
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let quit = NSMenuItem(title:text("Quit Pressure", "Завершить Pressure"),action:#selector(NSApplication.terminate(_:)),keyEquivalent:"q")
        quit.target = NSApp; menu.addItem(quit)
        commands.menu = menu; commands.isBordered = false; commands.imagePosition = .imageOnly
        (commands.cell as? NSPopUpButtonCell)?.arrowPosition = .noArrow
        commands.setAccessibilityLabel(text("Pressure menu", "Меню Pressure"))
        commands.toolTip = text("Pressure menu", "Меню Pressure")
        commands.widthAnchor.constraint(equalToConstant:30).isActive = true
        let footer = NSStackView(views:[appActions,NSView(),commands]); footer.spacing = 8
        appActions.setContentHuggingPriority(.required,for:.horizontal)
        stack.addArrangedSubview(footer)
        updateActions()
        for item in [summaryRow,resources,conditions,ranking,appList,actionStatus,separator,footer] {
            item.translatesAutoresizingMaskIntoConstraints = false
            item.widthAnchor.constraint(equalTo:stack.widthAnchor).isActive = true
        }
        preferredContentSize = Self.size
        NSWorkspace.shared.notificationCenter.addObserver(self,selector:#selector(chartMotionPreferenceChanged(_:)),
            name:NSWorkspace.accessibilityDisplayOptionsDidChangeNotification,object:nil)
    }
    public func render(_ snapshot: Snapshot?, assessment: LoadAssessment?, now: TimeInterval, sleeping: Bool = false, history:[SystemHistorySample]? = nil) {
        loadViewIfNeeded()
        if let history { historySamples = history }
        let continuous = chartPanelVisible && !lastSleeping && lastSnapshot != nil
            && snapshot.map { $0.timestamp >= lastSnapshot!.timestamp } == true
        chartClock.update(now:now,uptime:ProcessInfo.processInfo.systemUptime,continuous:continuous)
        lastSnapshot = snapshot; lastAssessment = assessment; lastNow = now; lastSleeping = sleeping
        updateChartMotion()
        let stale = snapshot?.isStale(now:now) == true
        let validAssessment = stale ? nil : assessment
        let missing = text("Unavailable", "Недоступно")
        if let assessment = validAssessment {
            let score = "\(assessment.score)/10"
            let title = score + " · " + language.zone(assessment.zone)
            let styled = NSMutableAttributedString(string:title,attributes:[.font:NSFont.systemFont(ofSize:14,weight:.semibold),.foregroundColor:NSColor.labelColor])
            styled.addAttribute(.font,value:NSFont.monospacedDigitSystemFont(ofSize:30,weight:.semibold),range:NSRange(location:0,length:score.utf16.count))
            heading.attributedStringValue = styled
            indicator.contentTintColor = LoadIndicator.color(assessment.zone)
            reason.stringValue = language.reason(assessment)
        } else {
            heading.font = .systemFont(ofSize:21,weight:.semibold)
            heading.stringValue = snapshot == nil ? text("Measuring…", "Измеряем…") : text("Not enough data", "Недостаточно данных")
            indicator.contentTintColor = .secondaryLabelColor
            reason.stringValue = stale ? text("Measurements are stale. Waiting for a fresh sample.", "Данные устарели. Ждём нового измерения.") : text("The score needs CPU, GPU, memory pressure and thermal data.", "Для балла нужны CPU, GPU, нагрузка на память и thermal.")
        }
        state.isHidden = !sleeping && !stale
        state.stringValue = sleeping ? text("Paused during sleep", "Пауза на время сна") : text("Last recorded values", "Последние полученные значения")
        let visibleHistory = historySamples.filter { $0.timestamp >= now - SystemHistory.retentionDuration && $0.timestamp <= now }
        let plottedCount = visibleHistory.filter { $0.timestamp <= now - SystemHistory.presentationDelay }.count
        historyRange.stringValue = plottedCount > 1 ? text("60 seconds · 3s delay", "60 секунд · задержка 3 с") : text("Collecting history…", "Накопление истории…")
        historyRange.toolTip = text("Values are current. Charts use a three-second buffer for continuous drawing.","Числа текущие. Графики используют трёхсекундный буфер для непрерывного движения.")
        cpuCard.update(snapshot?.cpu.value.map { String(format:"%.1f%%",$0) } ?? missing,samples:visibleHistory,now:now)
        gpuCard.update(snapshot?.gpu.value.map { String(format:"%.1f%%",$0) } ?? missing,samples:visibleHistory,now:now)
        memoryCard.update(snapshot?.memory.value.map(language.bytes) ?? missing,samples:visibleHistory,now:now)
        memoryCard.toolTip = snapshot.map { _ in text("Estimated used RAM. Active minus purgeable, plus wired and compressor. Differs from Activity Monitor.", "Оценка занятой RAM: active без purgeable, плюс wired и compressor. Отличается от «Мониторинга системы».") }
        let pressure = snapshot?.pressure.value
        pressureCard.status.stringValue = pressure.map {
            switch $0 { case .normal: return text("Normal", "Нормальная"); case .warning: return text("Elevated", "Повышенная"); case .critical: return text("Critical", "Критическая") }
        } ?? missing
        pressureCard.status.textColor = ResourceColors.pressure(pressure)
        pressureCard.status.setAccessibilityLabel(text("Memory pressure: ", "Нагрузка памяти: ") + pressureCard.status.stringValue)
        let used = snapshot?.memory.value.map(language.bytes) ?? missing
        let total = snapshot.flatMap { $0.totalMemory > 0 ? language.bytes($0.totalMemory) : nil } ?? missing
        pressureCard.used.stringValue = "RAM \(used) / \(total)"
        pressureCard.swap.stringValue = "Swap " + (snapshot?.swap.value.map(language.bytes) ?? missing)
        pressureCard.swap.toolTip = text("Allocated swap alone does not mean overload.","Занятый swap сам по себе не означает перегрузку.")
        pressureCard.chart.update(visibleHistory,now:now,label:text("Memory pressure history, last 60 seconds. Categories: normal, elevated, critical.","История нагрузки памяти за 60 секунд. Категории: нормальная, повышенная, критическая."))
        thermalCard.update(snapshot?.thermal,samples:visibleHistory,now:now)
        advanceChartFrame()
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
        updatePreferredSize()
    }
    private func key(_ app: AppReading) -> String {
        "\(app.root.bundlePath)|\(app.root.pid)|\(app.identity?.startSeconds ?? 0)|\(app.identity?.startMicroseconds ?? 0)"
    }
    public func numberOfRows(in tableView: NSTableView) -> Int { apps.count }
    public func tableView(_ tableView:NSTableView, viewFor tableColumn:NSTableColumn?, row:Int) -> NSView? {
        guard let tableColumn, apps.indices.contains(row) else { return nil }
        let identifier = tableColumn.identifier
        let cell = (tableView.makeView(withIdentifier:identifier,owner:self) as? NSTableCellView)
            ?? (identifier.rawValue == "value" ? ResourceValueCell(frame:.zero) : NSTableCellView())
        cell.identifier = identifier
        if cell.textField == nil {
            cell.identifier = identifier
            let field = NSTextField(labelWithString:""); field.translatesAutoresizingMaskIntoConstraints = false
            let isName = identifier.rawValue == "name"
            field.font = isName ? .systemFont(ofSize:12) : .monospacedDigitSystemFont(ofSize:12,weight:.regular)
            field.alignment = isName ? .left : .right
            field.maximumNumberOfLines = 2; field.lineBreakMode = .byTruncatingTail
            cell.addSubview(field); cell.textField = field
            if isName {
                let icon = NSImageView(); icon.translatesAutoresizingMaskIntoConstraints = false
                icon.imageScaling = .scaleProportionallyDown
                icon.setAccessibilityElement(false)
                cell.addSubview(icon); cell.imageView = icon
                NSLayoutConstraint.activate([
                    icon.leadingAnchor.constraint(equalTo:cell.leadingAnchor,constant:4),
                    icon.centerYAnchor.constraint(equalTo:cell.centerYAnchor),
                    icon.widthAnchor.constraint(equalToConstant:20),icon.heightAnchor.constraint(equalToConstant:20),
                    field.leadingAnchor.constraint(equalTo:icon.trailingAnchor,constant:8)
                ])
            } else {
                field.leadingAnchor.constraint(equalTo:cell.leadingAnchor).isActive = true
            }
            NSLayoutConstraint.activate([
                field.trailingAnchor.constraint(equalTo:cell.trailingAnchor,constant:-6),
                field.centerYAnchor.constraint(equalTo:cell.centerYAnchor)
            ])
        }
        let app = apps[row]
        if identifier.rawValue == "value" {
            if sortMode == .memory { cell.textField?.stringValue = app.footprint.map(language.bytes) ?? "—" }
            else { cell.textField?.stringValue = (sortMode == .gpu ? app.gpu : app.cpu).map { String(format:"%.1f%%",$0) } ?? "—" }
            if let cell = cell as? ResourceValueCell {
                let fraction:Double?
                if sortMode == .memory {
                    fraction = app.footprint.flatMap { value in
                        guard let total = lastSnapshot?.totalMemory, total > 0 else { return nil }
                        return Double(value) / Double(total)
                    }
                } else { fraction = (sortMode == .cpu ? app.cpu : app.gpu).map { $0 / 100 } }
                cell.bar.fraction = fraction; cell.bar.tint = ResourceColors.color(sortMode)
                cell.toolTip = text("Bar: share of total RAM or CPU/GPU time, capped visually at 100%. Exact values remain in the label. GPU time can exceed 100%.","Полоса: доля всей RAM или CPU/GPU-времени, визуально до 100%. Точное значение указано числом. GPU-время может превышать 100%.")
            }
        } else {
            let incomplete = app.incomplete || (sortMode == .memory ? app.footprint == nil : sortMode == .cpu ? app.cpu == nil : app.gpu == nil)
            cell.textField?.stringValue = app.root.name + (incomplete ? "\n" + text("Partial measurements", "Неполные измерения") : "")
            // Local bundle icons only. No process content, network request or new permission.
            cell.imageView?.image = NSWorkspace.shared.icon(forFile:app.root.bundlePath)
            cell.toolTip = app.root.name
        }
        cell.textField?.setAccessibilityLabel("\(app.root.name), \(tableColumn.title), \(cell.textField?.stringValue ?? "")")
        return cell
    }
}
