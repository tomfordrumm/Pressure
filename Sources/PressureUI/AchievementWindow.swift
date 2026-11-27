import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

#if canImport(PressureCore)
  import PressureCore
#endif

final class PressureDocumentStack: NSStackView { override var isFlipped: Bool { true } }

public enum AchievementCardRenderer {
  public static func illustration(_ item: Achievement) -> NSImage? {
    illustrationURL(item).flatMap(NSImage.init(contentsOf:))
  }

  fileprivate static func illustrationURL(_ item: Achievement) -> URL? {
    if let url = Bundle.main.url(forResource: item.asset, withExtension: "png") { return url }
    // SwiftPM visual tests and the isolated fixture can supply the repository assets.
    guard let path = ProcessInfo.processInfo.environment["PRESSURE_TEST_ASSETS"] else { return nil }
    return URL(fileURLWithPath: path).appendingPathComponent(item.asset + ".png")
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

extension AchievementTrack {
  fileprivate var galleryAccent: NSColor { self == .load ? .systemOrange : .systemTeal }
  fileprivate var gallerySymbol: String { self == .load ? "flame.fill" : "snowflake" }

  fileprivate func galleryTitle(_ language: InterfaceLanguage) -> String {
    self == .load
      ? language.text("Fire collection", "Коллекция огня")
      : language.text("Frost collection", "Коллекция инея")
  }
}

private func galleryLabel(
  _ title: String, size: CGFloat, weight: NSFont.Weight = .regular, secondary: Bool = false
) -> NSTextField {
  let label = NSTextField(wrappingLabelWithString: title)
  label.font = .systemFont(ofSize: size, weight: weight)
  if secondary { label.textColor = .secondaryLabelColor }
  return label
}

private final class AchievementTile: NSView {
  let item: Achievement
  private let language: InterfaceLanguage
  private let artStage = NSView()
  private let art = NSImageView()
  private let marker = NSImageView()
  private let state = galleryLabel("", size: 12, secondary: true)
  private let progress = ResourceBar()
  private let button = NSButton()
  private var earned = false
  private lazy var illustrations = Self.thumbnails(item)
  private static let grayscaleContext = CIContext()
  var open: (() -> Void)?

  init(_ item: Achievement, language: InterfaceLanguage) {
    self.item = item
    self.language = language
    super.init(frame: .zero)

    art.imageScaling = .scaleProportionallyUpOrDown
    art.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    art.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    art.setAccessibilityElement(false)
    marker.setAccessibilityElement(false)
    for view in [art, marker] {
      view.translatesAutoresizingMaskIntoConstraints = false
      artStage.addSubview(view)
    }
    NSLayoutConstraint.activate([
      art.leadingAnchor.constraint(equalTo: artStage.leadingAnchor, constant: 12),
      art.trailingAnchor.constraint(equalTo: artStage.trailingAnchor, constant: -12),
      art.topAnchor.constraint(equalTo: artStage.topAnchor, constant: 6),
      art.bottomAnchor.constraint(equalTo: artStage.bottomAnchor, constant: -6),
      marker.trailingAnchor.constraint(equalTo: artStage.trailingAnchor, constant: -10),
      marker.topAnchor.constraint(equalTo: artStage.topAnchor, constant: 10),
      marker.widthAnchor.constraint(equalToConstant: 18),
      marker.heightAnchor.constraint(equalToConstant: 18),
    ])

    let name = item.title(russian: language.russian)
    let title = galleryLabel(name, size: 16, weight: .semibold)
    let condition = galleryLabel(
      item.condition(russian: language.russian), size: 12, secondary: true)
    progress.setAccessibilityElement(false)
    button.title = language.text("View card", "Открыть карточку")
    button.controlSize = .small
    button.bezelStyle = .rounded
    button.target = self
    button.action = #selector(pressed)
    button.setAccessibilityLabel(language.text("View card: ", "Открыть карточку: ") + name)

    let stack = NSStackView(views: [artStage, title, condition, progress, state, button])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 6
    stack.setCustomSpacing(9, after: artStage)
    stack.translatesAutoresizingMaskIntoConstraints = false
    addSubview(stack)
    for view in [artStage, title, condition, progress, state] {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      heightAnchor.constraint(equalToConstant: 284),
      stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
      stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
      stack.topAnchor.constraint(equalTo: topAnchor, constant: 12),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -10),
      artStage.heightAnchor.constraint(equalToConstant: 134),
      progress.heightAnchor.constraint(equalToConstant: 4),
    ])
    showArtwork(earned: false)
  }

  required init?(coder: NSCoder) { fatalError() }

  private static func thumbnails(_ item: Achievement) -> (color: NSImage?, gray: NSImage?) {
    guard let url = AchievementCardRenderer.illustrationURL(item),
      let source = CGImageSourceCreateWithURL(url as CFURL, nil),
      let thumbnail = CGImageSourceCreateThumbnailAtIndex(
        source, 0,
        [
          kCGImageSourceCreateThumbnailFromImageAlways: true,
          kCGImageSourceThumbnailMaxPixelSize: 384,
        ]
          as CFDictionary)
    else { return (nil, nil) }
    let scale = 128 / CGFloat(max(thumbnail.width, thumbnail.height))
    let size = NSSize(
      width: CGFloat(thumbnail.width) * scale, height: CGFloat(thumbnail.height) * scale)
    let input = CIImage(cgImage: thumbnail)
    let desaturated = input.applyingFilter(
      "CIColorControls", parameters: [kCIInputSaturationKey: 0])
    let gray = grayscaleContext.createCGImage(desaturated, from: input.extent)
    return (NSImage(cgImage: thumbnail, size: size), gray.map { NSImage(cgImage: $0, size: size) })
  }

  override func draw(_ dirtyRect: NSRect) {
    let outline = NSBezierPath(
      roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 15, yRadius: 15)
    NSColor.controlBackgroundColor.setFill()
    outline.fill()
    NSColor.separatorColor.withAlphaComponent(0.34).setStroke()
    outline.lineWidth = 1
    outline.stroke()
    let stage = NSBezierPath(
      roundedRect: artStage.convert(artStage.bounds, to: self), xRadius: 10, yRadius: 10)
    let tint = earned ? item.track.galleryAccent : NSColor.labelColor
    tint.withAlphaComponent(earned ? 0.15 : 0.055).setFill()
    stage.fill()
  }

  private func showArtwork(earned: Bool) {
    self.earned = earned
    art.image = earned ? illustrations.color : illustrations.gray
    art.alphaValue = earned ? 1 : 0.72
    marker.image = NSImage(
      systemSymbolName: earned ? "checkmark.seal.fill" : "lock.fill", accessibilityDescription: nil)
    marker.contentTintColor = earned ? item.track.galleryAccent : .secondaryLabelColor
    progress.tint = earned ? item.track.galleryAccent : .tertiaryLabelColor
    button.isEnabled = earned
    button.isHidden = !earned
    needsDisplay = true
  }

  @objc private func pressed() { open?() }

  func update(_ value: AchievementProgress, reliable: Bool) {
    let seconds = value.seconds(item.track)
    let award = value.award(item.id)
    if earned != (award != nil) { showArtwork(earned: award != nil) }
    progress.fraction = award != nil ? 1 : seconds / item.threshold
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
    state.setAccessibilityLabel(
      award == nil && (seconds > 0 || !reliable)
        ? language.text("Locked. ", "Закрыто. ") + state.stringValue : state.stringValue)
  }
}

private enum AchievementFilter: Int, CaseIterable {
  case all, earned, locked

  func title(_ language: InterfaceLanguage) -> String {
    switch self {
    case .all: return language.text("Full collection", "Вся коллекция")
    case .earned: return language.text("Earned", "Полученные")
    case .locked: return language.text("Locked", "Закрытые")
    }
  }

  var symbol: String {
    switch self {
    case .all: return "square.grid.2x2"
    case .earned: return "checkmark.seal"
    case .locked: return "lock"
    }
  }

  func includes(earned: Bool) -> Bool {
    self == .all || (self == .earned ? earned : !earned)
  }
}

private final class AchievementSection: NSStackView {
  let tiles: [AchievementTile]
  private let count = NSTextField(labelWithString: "")
  private let rows = [NSStackView(), NSStackView()]
  private var visibleIDs: [String]?

  init(track: AchievementTrack, language: InterfaceLanguage) {
    tiles = Achievement.catalog.filter { $0.track == track }.map {
      AchievementTile($0, language: language)
    }
    super.init(frame: .zero)
    orientation = .vertical
    alignment = .leading
    spacing = 12
    let icon = NSImageView(
      image: NSImage(
        systemSymbolName: track.gallerySymbol, accessibilityDescription: nil) ?? NSImage())
    icon.contentTintColor = track.galleryAccent
    icon.setAccessibilityElement(false)
    let title = NSTextField(labelWithString: track.galleryTitle(language))
    title.font = .systemFont(ofSize: 19, weight: .semibold)
    count.textColor = .secondaryLabelColor
    count.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
    let heading = NSStackView(views: [icon, title, NSView(), count])
    heading.distribution = .fill
    heading.spacing = 8
    addArrangedSubview(heading)
    icon.widthAnchor.constraint(equalToConstant: 17).isActive = true
    for row in rows {
      row.spacing = 12
      row.distribution = .fillEqually
      addArrangedSubview(row)
    }
    for view in [heading] + rows {
      view.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }
  }

  required init?(coder: NSCoder) { fatalError() }

  func show(filter: AchievementFilter, awards: Set<String>) {
    let matched = tiles.filter { filter.includes(earned: awards.contains($0.item.id)) }
    let earnedCount = tiles.filter { awards.contains($0.item.id) }.count
    count.stringValue = "\(earnedCount) / \(tiles.count)"
    let ids = matched.map(\.item.id)
    guard ids != visibleIDs else { return }
    visibleIDs = ids
    for row in rows {
      for view in row.arrangedSubviews {
        row.removeArrangedSubview(view)
        view.removeFromSuperview()
      }
    }
    for (index, row) in rows.enumerated() {
      let items = matched.dropFirst(index * 3).prefix(3)
      row.isHidden = items.isEmpty
      guard !items.isEmpty else { continue }
      items.forEach { row.addArrangedSubview($0) }
      for _ in items.count..<3 { row.addArrangedSubview(NSView()) }
    }
    isHidden = matched.isEmpty
  }
}

public final class AchievementWindow: NSWindowController {
  private let language: InterfaceLanguage
  private let sections: [AchievementSection]
  private var filters: [NSButton] = []
  private var filter = AchievementFilter.all
  private var value = AchievementProgress()
  private var earnedIDs: Set<String> = []
  private var recentItems: [Achievement] = []
  private let recentButtons = [NSButton(), NSButton(), NSButton()]
  private let recentEmpty = galleryLabel("", size: 12, secondary: true)
  private let remaining = galleryLabel("", size: 13, secondary: true)
  private let earnedCount = galleryLabel("", size: 25, weight: .semibold)
  private let completion = ResourceBar()
  private let emptyGallery = galleryLabel("", size: 15, secondary: true)
  private let status = galleryLabel("", size: 12, secondary: true)
  private let recovery = NSButton()
  private let gallery = NSScrollView()
  private var preview: NSWindowController?
  public var onRecover: (() -> Void)?
  public var onLeaderboard: (() -> Void)?

  public init(language: InterfaceLanguage = InterfaceLanguage()) {
    self.language = language
    sections = AchievementTrack.allCases.map { AchievementSection(track: $0, language: language) }
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 1020, height: 734),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    window.title = language.text("Pressure · Achievements", "Pressure · Достижения")
    window.minSize = NSSize(width: 880, height: 570)
    super.init(window: window)

    let root = NSView()
    window.contentView = root
    let sidebar = makeSidebar()
    configureGallery()
    for view in [sidebar, gallery] {
      view.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(view)
    }
    NSLayoutConstraint.activate([
      sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      sidebar.topAnchor.constraint(equalTo: root.topAnchor),
      sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      sidebar.widthAnchor.constraint(equalToConstant: 214),
      gallery.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
      gallery.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      gallery.topAnchor.constraint(equalTo: root.topAnchor),
      gallery.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    ])

    for tile in sections.flatMap(\.tiles) {
      let item = tile.item
      tile.open = { [weak self] in self?.showCard(item) }
    }
    updateSidebar()
    refreshGallery()
    window.center()
  }

  required init?(coder: NSCoder) { fatalError() }

  private func sidebarButton(_ button: NSButton, title: String, symbol: String, action: Selector) {
    button.title = title
    button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
    button.imagePosition = .imageLeading
    button.alignment = .left
    button.controlSize = .regular
    button.bezelStyle = .recessed
    button.target = self
    button.action = action
    button.cell?.lineBreakMode = .byTruncatingTail
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
  }

  private func makeSidebar() -> NSVisualEffectView {
    let sidebar = NSVisualEffectView()
    sidebar.material = .sidebar
    sidebar.blendingMode = .behindWindow
    let avatar = NSImageView(
      image: NSImage(
        systemSymbolName: "person.crop.circle.fill", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 38, weight: .regular)) ?? NSImage())
    avatar.contentTintColor = .controlAccentColor
    avatar.setAccessibilityElement(false)
    let name = galleryLabel(language.text("My Mac", "Мой Mac"), size: 21, weight: .semibold)
    remaining.stringValue = language.text("Achievements earned", "Получено наград")
    completion.setAccessibilityElement(false)
    let profile = NSStackView(views: [avatar, name, earnedCount, remaining, completion])
    profile.orientation = .vertical
    profile.alignment = .leading
    profile.spacing = 3
    profile.setCustomSpacing(8, after: avatar)
    profile.setCustomSpacing(12, after: name)
    profile.setCustomSpacing(9, after: remaining)
    completion.widthAnchor.constraint(equalTo: profile.widthAnchor).isActive = true
    completion.heightAnchor.constraint(equalToConstant: 4).isActive = true

    filters = AchievementFilter.allCases.map { item in
      let button = NSButton()
      sidebarButton(
        button, title: item.title(language), symbol: item.symbol,
        action: #selector(selectFilter(_:)))
      button.setButtonType(.pushOnPushOff)
      button.tag = item.rawValue
      return button
    }
    let navigation = NSStackView(views: filters)
    navigation.orientation = .vertical
    navigation.distribution = .fill
    navigation.spacing = 2
    for button in filters {
      button.widthAnchor.constraint(equalTo: navigation.widthAnchor).isActive = true
    }

    let recentTitle = galleryLabel(
      language.text("Recently earned", "Недавние награды"), size: 13, weight: .semibold)
    recentEmpty.stringValue = language.text("No awards yet", "Пока без наград")
    for (index, button) in recentButtons.enumerated() {
      sidebarButton(
        button, title: "", symbol: "checkmark.seal.fill", action: #selector(openRecent(_:)))
      button.tag = index
    }
    let recent = NSStackView(views: [recentTitle, recentEmpty] + recentButtons)
    recent.orientation = .vertical
    recent.alignment = .leading
    recent.spacing = 4
    for button in recentButtons {
      button.widthAnchor.constraint(equalTo: recent.widthAnchor).isActive = true
    }

    let rank = NSButton()
    sidebarButton(
      rank, title: language.text("Weekly leaderboards…", "Рейтинги недели…"),
      symbol: "chart.bar", action: #selector(leaderboard))
    let separator = NSBox()
    separator.boxType = .separator
    let stack = NSStackView(views: [profile, separator, navigation, recent, rank])
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 17
    stack.translatesAutoresizingMaskIntoConstraints = false
    sidebar.addSubview(stack)
    for view in [profile, separator, navigation, recent, rank] {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 18),
      stack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -18),
      stack.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 24),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: sidebar.bottomAnchor, constant: -18),
    ])
    return sidebar
  }

  private func configureGallery() {
    gallery.hasVerticalScroller = true
    gallery.drawsBackground = false
    let title = galleryLabel(
      language.text("Achievement showcase", "Витрина достижений"), size: 30, weight: .bold)
    let note = galleryLabel(
      language.text("Your collection stays on this Mac.", "Коллекция хранится на этом Mac."),
      size: 13, secondary: true)
    let rules = language.text(
      "Load and idle are playful indicators. Only observed time counts. Sleep and gaps never count.",
      "Нагрузка и простой — игровые показатели. Считается только наблюдаемое время. Сон и пропуски не учитываются."
    )
    note.toolTip = rules
    note.setAccessibilityHelp(rules)
    status.isHidden = true
    recovery.title = language.text("Restore verified backup…", "Восстановить проверенную копию…")
    recovery.target = self
    recovery.action = #selector(restore)
    recovery.bezelStyle = .rounded
    recovery.isHidden = true

    let stack = PressureDocumentStack()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.edgeInsets = NSEdgeInsets(top: 24, left: 26, bottom: 26, right: 26)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let views = [title, note, status, recovery, emptyGallery] + sections
    views.forEach { stack.addArrangedSubview($0) }
    stack.setCustomSpacing(4, after: title)
    stack.setCustomSpacing(20, after: note)
    stack.setCustomSpacing(20, after: status)
    for section in sections { stack.setCustomSpacing(22, after: section) }
    gallery.documentView = stack
    stack.widthAnchor.constraint(equalTo: gallery.contentView.widthAnchor).isActive = true
    for view in [title, note, status, emptyGallery] + sections {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -52).isActive = true
    }
  }

  private func refreshGallery() {
    for button in filters { button.state = button.tag == filter.rawValue ? .on : .off }
    sections.forEach { $0.show(filter: filter, awards: earnedIDs) }
    let empty = sections.allSatisfy(\.isHidden)
    emptyGallery.isHidden = !empty
    if empty {
      emptyGallery.stringValue =
        filter == .earned
        ? language.text("No achievements earned yet.", "Пока нет полученных достижений.")
        : language.text("You’ve earned the entire collection.", "Вся коллекция собрана.")
    }
  }

  private func updateSidebar() {
    let total = Achievement.catalog.count
    earnedCount.stringValue = language.text(
      "\(earnedIDs.count) of \(total)", "\(earnedIDs.count) из \(total)")
    completion.fraction = Double(earnedIDs.count) / Double(total)
    let catalog = Dictionary(uniqueKeysWithValues: Achievement.catalog.map { ($0.id, $0) })
    recentItems = Array(
      value.awards.sorted { $0.earnedAt > $1.earnedAt }
        .compactMap { catalog[$0.id] }.prefix(recentButtons.count))
    recentEmpty.isHidden = !recentItems.isEmpty
    for (index, button) in recentButtons.enumerated() {
      button.isHidden = !recentItems.indices.contains(index)
      guard !button.isHidden else { continue }
      let item = recentItems[index]
      let title = item.title(russian: language.russian)
      button.title = title
      button.toolTip = title
      button.image = NSImage(
        systemSymbolName: item.track.gallerySymbol, accessibilityDescription: nil)
      button.contentTintColor = item.track.galleryAccent
    }
  }

  @objc private func selectFilter(_ sender: NSButton) {
    guard let selected = AchievementFilter(rawValue: sender.tag) else { return }
    filter = selected
    refreshGallery()
    gallery.contentView.scroll(to: .zero)
    gallery.reflectScrolledClipView(gallery.contentView)
  }

  @objc private func openRecent(_ sender: NSButton) {
    guard recentItems.indices.contains(sender.tag) else { return }
    showCard(recentItems[sender.tag])
  }

  public func update(
    _ progress: AchievementProgress, reliable: Bool, error: Bool, canRecover: Bool = false,
    newAwards: [AchievementAward] = []
  ) {
    let awardsChanged = value.awards != progress.awards
    value = progress
    status.isHidden = !error
    if error {
      status.stringValue = language.text(
        "Progress could not be saved or read. Counting is paused; existing files are preserved.",
        "Не удалось прочитать или сохранить прогресс. Подсчёт приостановлен, исходные файлы сохранены."
      )
      status.textColor = .systemRed
    }
    recovery.isHidden = !canRecover
    for section in sections {
      section.tiles.forEach { $0.update(progress, reliable: reliable && !error) }
    }
    if awardsChanged {
      let awards = Set(Achievement.catalog.compactMap { progress.award($0.id)?.id })
      if earnedIDs != awards {
        earnedIDs = awards
        refreshGallery()
      }
      updateSidebar()
    }
    if !newAwards.isEmpty, window?.isVisible == true {
      status.isHidden = false
      status.textColor = .secondaryLabelColor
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
