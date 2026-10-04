import AppKit
import UniformTypeIdentifiers

#if canImport(PressureCore)
  import PressureCore
#endif

final class PressureDocumentStack: NSStackView { override var isFlipped: Bool { true } }

public enum AchievementCardRenderer {
  public static func illustration(_ item: Achievement) -> NSImage? {
    if let url = Bundle.main.url(forResource: item.asset, withExtension: "png") {
      return NSImage(contentsOf: url)
    }
    // SwiftPM visual tests can opt into repository assets; production uses bundle resources only.
    if let path = ProcessInfo.processInfo.environment["PRESSURE_TEST_ASSETS"] {
      return NSImage(contentsOfFile: path + "/" + item.asset + ".png")
    }
    return nil
  }
  public static func png(_ item: Achievement, award: AchievementAward?, russian: Bool, dark: Bool)
    -> Data?
  {
    guard let award, award.id == item.id, let art = illustration(item) else { return nil }
    let bitmap = NSBitmapImageRep(
      bitmapDataPlanes: nil, pixelsWide: 1080, pixelsHigh: 1350, bitsPerSample: 8,
      samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
      bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)
    defer { NSGraphicsContext.restoreGraphicsState() }
    let background =
      dark ? NSColor(calibratedWhite: 0.085, alpha: 1) : NSColor(calibratedWhite: 0.97, alpha: 1)
    background.setFill()
    NSRect(x: 0, y: 0, width: 1080, height: 1350).fill()
    let ink = dark ? NSColor.white : NSColor(calibratedWhite: 0.10, alpha: 1)
    let accent =
      item.track == .load
      ? NSColor(calibratedRed: 0.89, green: 0.35, blue: 0.14, alpha: 1)
      : NSColor(calibratedRed: 0.19, green: 0.54, blue: 0.73, alpha: 1)
    func text(
      _ value: String, _ rect: NSRect, _ size: CGFloat, _ weight: NSFont.Weight, _ color: NSColor
    ) {
      let style = NSMutableParagraphStyle()
      style.alignment = .center
      style.lineBreakMode = .byWordWrapping
      (value as NSString).draw(
        in: rect,
        withAttributes: [
          .font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color,
          .paragraphStyle: style,
        ])
    }
    text(
      "PRESSURE  /  "
        + (item.track == .load ? (russian ? "НАГРУЗКА" : "LOAD") : (russian ? "ПРОСТОЙ" : "IDLE")),
      NSRect(x: 72, y: 1240, width: 936, height: 45), 26, .medium, accent)
    art.draw(
      in: NSRect(x: 215, y: 575, width: 650, height: 650), from: .zero, operation: .sourceOver,
      fraction: 1, respectFlipped: false,
      hints: [.interpolation: NSImageInterpolation.high.rawValue])
    text(
      item.title(russian: russian), NSRect(x: 65, y: 420, width: 950, height: 150), 64, .bold, ink)
    text(
      item.condition(russian: russian), NSRect(x: 95, y: 292, width: 890, height: 115), 38, .medium,
      accent)
    text(
      item.phrase(russian: russian), NSRect(x: 120, y: 140, width: 840, height: 130), 34, .regular,
      ink.withAlphaComponent(0.85))
    text(
      russian ? "Личное достижение · Накопленное время" : "Personal achievement · Accumulated time",
      NSRect(x: 80, y: 65, width: 920, height: 35), 23, .regular, ink.withAlphaComponent(0.5))
    return bitmap.representation(using: .png, properties: [:])
  }
}

private final class AchievementTile: NSView {
  let item: Achievement
  let language: InterfaceLanguage
  let state = NSTextField(wrappingLabelWithString: "")
  let progress = NSProgressIndicator()
  let button = NSButton(title: "", target: nil, action: nil)
  var open: (() -> Void)?
  init(_ item: Achievement, language: InterfaceLanguage) {
    self.item = item
    self.language = language
    super.init(frame: .zero)
    wantsLayer = true
    layer?.cornerRadius = 18
    let art = NSImageView()
    art.image = AchievementCardRenderer.illustration(item)
    art.imageScaling = .scaleProportionallyUpOrDown
    art.setAccessibilityElement(false)
    let title = NSTextField(wrappingLabelWithString: item.title(russian: language.russian))
    title.font = .systemFont(ofSize: 17, weight: .semibold)
    let condition = NSTextField(wrappingLabelWithString: item.condition(russian: language.russian))
    condition.font = .systemFont(ofSize: 12)
    condition.textColor = .secondaryLabelColor
    state.font = .systemFont(ofSize: 12)
    state.maximumNumberOfLines = 2
    progress.isIndeterminate = false
    progress.minValue = 0
    progress.maxValue = item.threshold
    progress.style = .bar
    button.title = language.text("View card", "Открыть карточку")
    button.bezelStyle = .rounded
    button.target = self
    button.action = #selector(pressed)
    let stack = NSStackView(views: [art, title, condition, progress, state, button])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 9
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    for v in [art, title, condition, progress, state] {
      v.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      widthAnchor.constraint(equalToConstant: 238), heightAnchor.constraint(equalToConstant: 358),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
      art.heightAnchor.constraint(equalToConstant: 156),
    ])
  }
  required init?(coder: NSCoder) { fatalError() }
  override func updateLayer() { layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor }
  @objc func pressed() { open?() }
  func update(_ value: AchievementProgress, reliable: Bool) {
    let seconds = value.seconds(item.track)
    let award = value.award(item.id)
    progress.doubleValue = min(seconds, item.threshold)
    button.isEnabled = award != nil
    if let award {
      state.stringValue =
        language.text("Earned ", "Получено ")
        + DateFormatter.localizedString(from: award.earnedAt, dateStyle: .medium, timeStyle: .none)
    } else if !reliable {
      state.stringValue = language.text(
        "Waiting for reliable data", "Временно нет достоверных данных")
    } else if seconds == 0 {
      state.stringValue = language.text("Locked · 0 hours", "Закрыто · 0 часов")
    } else {
      state.stringValue = String(
        format: language.text("%.2f of %d hours", "%.2f из %d часов"), seconds / 3600, item.hours)
    }
    progress.setAccessibilityLabel(item.title(russian: language.russian) + ", " + state.stringValue)
    button.setAccessibilityLabel(
      language.text("View card: ", "Открыть карточку: ") + item.title(russian: language.russian))
  }
}

public final class AchievementWindow: NSWindowController {
  private let language: InterfaceLanguage
  private var tiles: [AchievementTile] = []
  private var value = AchievementProgress()
  private let status = NSTextField(wrappingLabelWithString: "")
  private let recovery = NSButton()
  private var preview: NSWindowController?
  public var onRecover: (() -> Void)?
  public var onLeaderboard: (() -> Void)?
  public init(language: InterfaceLanguage = InterfaceLanguage()) {
    self.language = language
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 810, height: 760),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.title = language.text("Pressure · Achievements", "Pressure · Достижения")
    window.minSize = NSSize(width: 810, height: 560)
    super.init(window: window)
    let root = NSView()
    window.contentView = root
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(scroll)
    let stack = PressureDocumentStack()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 18
    stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
    stack.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = stack
    let title = NSTextField(labelWithString: language.text("A Mac with a story", "Mac с историей"))
    title.font = .systemFont(ofSize: 30, weight: .bold)
    stack.addArrangedSubview(title)
    let note = NSTextField(
      wrappingLabelWithString: language.text(
        "Your collection stays on this Mac. Load and idle are playful indicators, not temperature or performance measurements.",
        "Коллекция хранится на этом Mac. Нагрузка и простой — игровые показатели, не измерение температуры или производительности."
      ))
    note.maximumNumberOfLines = 3
    stack.addArrangedSubview(note)
    let rank = NSButton(
      title: language.text("Weekly leaderboards…", "Недельные рейтинги…"), target: self,
      action: #selector(leaderboard))
    rank.bezelStyle = .rounded
    stack.addArrangedSubview(rank)
    status.textColor = .secondaryLabelColor
    stack.addArrangedSubview(status)
    recovery.title = language.text("Restore verified backup…", "Восстановить проверенную копию…")
    recovery.target = self
    recovery.action = #selector(restore)
    recovery.bezelStyle = .rounded
    recovery.isHidden = true
    stack.addArrangedSubview(recovery)
    for track in AchievementTrack.allCases {
      let heading = NSTextField(
        labelWithString: track == .load
          ? language.text("Load · fire collection", "Нагрузка · коллекция огня")
          : language.text("Idle · frost collection", "Простой · коллекция инея"))
      heading.font = .systemFont(ofSize: 21, weight: .semibold)
      stack.addArrangedSubview(heading)
      let items = Achievement.catalog.filter { $0.track == track }
      for start in stride(from: 0, to: items.count, by: 3) {
        let row = NSStackView()
        row.spacing = 12
        for item in items[start..<start + 3] {
          let tile = AchievementTile(item, language: language)
          tile.open = { [weak self] in self?.showCard(item) }
          row.addArrangedSubview(tile)
          tiles.append(tile)
        }
        stack.addArrangedSubview(row)
      }
    }
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: root.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      stack.widthAnchor.constraint(equalToConstant: 786),
      note.widthAnchor.constraint(equalToConstant: 738),
      status.widthAnchor.constraint(equalToConstant: 738),
    ])
    window.center()
  }
  required init?(coder: NSCoder) { fatalError() }
  public func update(
    _ progress: AchievementProgress, reliable: Bool, error: Bool, canRecover: Bool = false,
    newAwards: [AchievementAward] = []
  ) {
    value = progress
    status.stringValue =
      error
      ? language.text(
        "Progress could not be saved or read. Counting is paused; existing files are preserved.",
        "Не удалось прочитать или сохранить прогресс. Подсчёт приостановлен, исходные файлы сохранены."
      )
      : language.text(
        "Only observed time counts. Sleep and gaps never count.",
        "Считается только наблюдаемое время. Сон и пропуски не учитываются.")
    recovery.isHidden = !canRecover
    tiles.forEach { $0.update(progress, reliable: reliable && !error) }
    if !newAwards.isEmpty, window?.isVisible == true {
      status.stringValue =
        language.text("New achievement: ", "Новое достижение: ")
        + newAwards.compactMap { award in
          Achievement.catalog.first { $0.id == award.id }?.title(russian: language.russian)
        }.joined(separator: ", ")
      NSAccessibility.post(
        element: status, notification: .announcementRequested,
        userInfo: [
          .announcement: status.stringValue,
          .priority: NSAccessibilityPriorityLevel.medium.rawValue,
        ])
    }
  }
  @objc private func leaderboard() { onLeaderboard?() }
  @objc private func restore() {
    let alert = NSAlert()
    alert.messageText = language.text(
      "Restore the verified backup?", "Восстановить проверенную копию?")
    alert.informativeText = language.text(
      "The damaged file will be preserved. The backup can be slightly older.",
      "Повреждённый файл будет сохранён. Резервная копия может быть немного старше.")
    alert.addButton(withTitle: language.text("Cancel", "Отмена"))
    alert.addButton(withTitle: language.text("Restore", "Восстановить"))
    if alert.runModal() == .alertSecondButtonReturn { onRecover?() }
  }
  public func showCard(_ item: Achievement) {
    guard let award = value.award(item.id) else { return }
    let controller = AchievementCardWindow(item: item, award: award, language: language)
    preview = controller
    controller.showWindow(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
}
private final class AchievementCardWindow: NSWindowController {
  let item: Achievement, award: AchievementAward, language: InterfaceLanguage
  private let art = NSImageView()
  private var sharePicker: NSSharingServicePicker?
  init(item: Achievement, award: AchievementAward, language: InterfaceLanguage) {
    self.item = item
    self.award = award
    self.language = language
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 432, height: 610), styleMask: [.titled, .closable],
      backing: .buffered, defer: false)
    w.title = item.title(russian: language.russian)
    super.init(window: w)
    let save = NSButton(
      title: language.text("Save PNG…", "Сохранить PNG…"), target: self, action: #selector(savePNG))
    save.bezelStyle = .rounded
    let share = NSButton(
      title: language.text("Share…", "Поделиться…"), target: self, action: #selector(shareCard(_:)))
    share.bezelStyle = .rounded
    let buttons = NSStackView(views: [save, share])
    buttons.spacing = 12
    let stack = NSStackView(views: [art, buttons])
    stack.orientation = .vertical
    stack.spacing = 14
    w.contentView = stack
    art.imageScaling = .scaleProportionallyUpOrDown
    art.setAccessibilityLabel(
      item.title(russian: language.russian) + ". " + item.condition(russian: language.russian)
        + ". " + item.phrase(russian: language.russian))
    art.widthAnchor.constraint(equalToConstant: 432).isActive = true
    art.heightAnchor.constraint(equalToConstant: 540).isActive = true
    if let data = render() { art.image = NSImage(data: data) }
    w.center()
  }
  required init?(coder: NSCoder) { fatalError() }
  func render() -> Data? {
    AchievementCardRenderer.png(
      item, award: award, russian: language.russian,
      dark: window?.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua)
  }
  @objc func savePNG() {
    guard let data = render(), let window else { return }
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.png]
    panel.nameFieldStringValue = "Pressure-\(item.id).png"
    panel.beginSheetModal(for: window) { result in
      guard result == .OK, let url = panel.url else { return }
      do { try data.write(to: url, options: .atomic) } catch { NSAlert(error: error).runModal() }
    }
  }
  @objc func shareCard(_ sender: NSButton) {
    guard let data = render(), let image = NSImage(data: data) else { return }
    sharePicker = NSSharingServicePicker(items: [image])
    sharePicker?.show(relativeTo: sender.bounds, of: sender, preferredEdge: .minY)
  }
}
