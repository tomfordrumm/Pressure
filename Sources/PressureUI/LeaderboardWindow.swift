import AppKit

#if canImport(PressureCore)
  import PressureCore
#endif

private func rankingColumn(_ views: [NSView], spacing: CGFloat) -> NSStackView {
  let stack = NSStackView(views: views)
  stack.orientation = .vertical
  stack.alignment = .leading
  stack.spacing = spacing
  return stack
}

private func rankingLabel(
  _ string: String = "", size: CGFloat = 13, weight: NSFont.Weight = .regular,
  secondary: Bool = false
) -> NSTextField {
  let field = NSTextField(wrappingLabelWithString: string)
  field.font = .systemFont(ofSize: size, weight: weight)
  if secondary { field.textColor = .secondaryLabelColor }
  return field
}

private final class RankingSurface: NSView {
  override func draw(_ dirtyRect: NSRect) {
    let path = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 14, yRadius: 14)
    NSColor.controlBackgroundColor.setFill()
    path.fill()
    NSColor.separatorColor.withAlphaComponent(0.56).setStroke()
    path.lineWidth = 1
    path.stroke()
  }
}

private func rankingSurface(_ body: NSView, inset: CGFloat) -> NSView {
  let surface = RankingSurface()
  body.translatesAutoresizingMaskIntoConstraints = false
  surface.addSubview(body)
  NSLayoutConstraint.activate([
    body.leadingAnchor.constraint(equalTo: surface.leadingAnchor, constant: inset),
    body.trailingAnchor.constraint(equalTo: surface.trailingAnchor, constant: -inset),
    body.topAnchor.constraint(equalTo: surface.topAnchor, constant: inset),
    body.bottomAnchor.constraint(equalTo: surface.bottomAnchor, constant: -inset),
  ])
  return surface
}

private struct LeaderboardEntry: Equatable {
  let place: String
  let nickname: String
  let seconds: Double
  let own: Bool

  init(_ row: [String: Any], own: Bool = false) {
    place = (row["rank"] as? NSNumber)?.stringValue ?? "—"
    nickname = row["nickname"] as? String ?? ""
    seconds = ((row["milliseconds"] as? NSNumber)?.doubleValue ?? 0) / 1000
    self.own = own || row["own"] as? Bool == true
  }
}

public final class LeaderboardWindow: NSWindowController {
  private unowned let controller: LeaderboardController
  private let language: InterfaceLanguage
  private let trackHeading = rankingLabel(size: 30, weight: .bold)
  private let trackSummary = rankingLabel(size: 14, secondary: true)
  private let category = rankingLabel(size: 14, weight: .medium)
  private let trackIcon = NSImageView()
  private let boardState = rankingLabel(size: 16, weight: .medium, secondary: true)
  private let accountState = rankingLabel(size: 12, secondary: true)
  private let syncDetail = rankingLabel(size: 12, secondary: true)
  private let ownResult = rankingLabel(size: 14, weight: .medium)
  private let season = rankingLabel(size: 12, secondary: true)
  private let periods = NSSegmentedControl(
    labels: ["", ""], trackingMode: .selectOne, target: nil, action: nil)
  private let trackButtons = [NSButton(), NSButton()]
  private let management = NSPopUpButton(frame: .zero, pullsDown: true)
  private let joinButton = NSButton()
  private let refreshButton = NSButton()
  private let tableRows = rankingColumn([], spacing: 0)
  private var guest: NSView!
  private var board: NSStackView!
  private var table: NSView!
  private var stopItem: NSMenuItem!
  private var deleteItem: NSMenuItem!
  private var recoveryItem: NSMenuItem!
  private var displayedEntries: [LeaderboardEntry]?
  private var displayedTrack: String?
  private var joinSheet: LeaderboardJoinSheet?

  public init(controller: LeaderboardController, language: InterfaceLanguage = InterfaceLanguage())
  {
    self.language = language
    self.controller = controller
    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 840, height: 563),
      styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
    )
    super.init(window: window)
    window.title = t("Pressure · Weekly leaderboards", "Pressure · Недельные рейтинги")
    window.minSize = NSSize(width: 760, height: 500)

    let root = NSView()
    window.contentView = root
    let sidebar = makeSidebar()
    let gallery = makeContent()
    for view in [sidebar, gallery] {
      view.translatesAutoresizingMaskIntoConstraints = false
      root.addSubview(view)
    }
    NSLayoutConstraint.activate([
      sidebar.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      sidebar.topAnchor.constraint(equalTo: root.topAnchor),
      sidebar.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      sidebar.widthAnchor.constraint(equalToConstant: 192),
      gallery.leadingAnchor.constraint(equalTo: sidebar.trailingAnchor),
      gallery.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      gallery.topAnchor.constraint(equalTo: root.topAnchor),
      gallery.bottomAnchor.constraint(equalTo: root.bottomAnchor),
    ])
    window.center()
    render()
  }

  required init?(coder: NSCoder) { fatalError() }

  private func t(_ en: String, _ ru: String) -> String { language.text(en, ru) }

  private func configure(_ button: NSButton, title: String, action: Selector) {
    button.title = title
    button.target = self
    button.action = action
    button.bezelStyle = .rounded
  }

  private func makeSidebar() -> NSVisualEffectView {
    let sidebar = NSVisualEffectView()
    sidebar.material = .sidebar
    sidebar.blendingMode = .behindWindow
    let sidebarTitle = rankingLabel(t("Leaderboards", "Рейтинги"), size: 19, weight: .semibold)
    let categoryTitle = rankingLabel(
      t("Your Mac category", "Категория вашего Mac"), size: 12, secondary: true)
    let hardware = rankingColumn([categoryTitle, category], spacing: 4)
    category.widthAnchor.constraint(equalTo: hardware.widthAnchor).isActive = true

    for (index, button) in trackButtons.enumerated() {
      let title = index == 0 ? t("Load", "Нагрузка") : t("Idle", "Простой")
      configure(button, title: title, action: #selector(selectTrack(_:)))
      button.image = NSImage(
        systemSymbolName: index == 0 ? "flame" : "snowflake", accessibilityDescription: nil)
      button.imagePosition = .imageLeading
      button.alignment = .left
      button.bezelStyle = .recessed
      button.setButtonType(.pushOnPushOff)
      button.tag = index
      button.heightAnchor.constraint(greaterThanOrEqualToConstant: 28).isActive = true
    }
    let tracks = rankingColumn(trackButtons, spacing: 2)
    for button in trackButtons {
      button.widthAnchor.constraint(equalTo: tracks.widthAnchor).isActive = true
    }
    let rule = rankingLabel(
      t(
        "A new week begins Monday at 00:00 UTC.",
        "Новая неделя начинается в понедельник в 00:00 UTC."),
      size: 12, secondary: true)
    let menu = NSMenu()
    menu.autoenablesItems = false
    menu.addItem(NSMenuItem(title: t("Participation", "Участие"), action: nil, keyEquivalent: ""))
    func item(_ title: String, _ action: Selector) -> NSMenuItem {
      let result = NSMenuItem(title: title, action: action, keyEquivalent: "")
      result.target = self
      menu.addItem(result)
      return result
    }
    _ = item(t("Sign in again…", "Войти снова…"), #selector(signInAgain))
    recoveryItem = item(t("Recovery code…", "Код восстановления…"), #selector(showRecovery))
    menu.addItem(.separator())
    stopItem = item(t("Stop sending…", "Отключить отправку…"), #selector(stop))
    deleteItem = item(t("Delete participation…", "Удалить участие…"), #selector(leave))
    management.menu = menu
    management.setAccessibilityLabel(t("Manage participation", "Управление участием"))
    let separator = NSBox()
    separator.boxType = .separator
    let stack = rankingColumn(
      [sidebarTitle, tracks, separator, hardware, rule, management], spacing: 17)
    stack.translatesAutoresizingMaskIntoConstraints = false
    sidebar.addSubview(stack)
    for view in [tracks, hardware, rule, separator] {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: sidebar.leadingAnchor, constant: 16),
      stack.trailingAnchor.constraint(equalTo: sidebar.trailingAnchor, constant: -16),
      stack.topAnchor.constraint(equalTo: sidebar.topAnchor, constant: 26),
      stack.bottomAnchor.constraint(lessThanOrEqualTo: sidebar.bottomAnchor, constant: -18),
    ])
    return sidebar
  }

  private func makeContent() -> NSScrollView {
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.drawsBackground = false
    trackIcon.setAccessibilityElement(false)
    trackIcon.widthAnchor.constraint(equalToConstant: 40).isActive = true
    trackIcon.heightAnchor.constraint(equalToConstant: 40).isActive = true
    let title = NSStackView(views: [trackIcon, trackHeading])
    title.spacing = 10
    title.distribution = .fill

    let invitationTitle = rankingLabel(
      t("Join the weekly leaderboard", "Присоединиться к рейтингу"), size: 21, weight: .semibold)
    let invitation = rankingLabel(
      t(
        "Connect a profile to see the table and add your Mac’s result. Local achievements work without a profile.",
        "Подключите профиль, чтобы увидеть таблицу и добавить результат своего Mac. Личные достижения доступны без профиля."
      ),
      secondary: true)
    let privacy = rankingLabel(
      t(
        "The leaderboard shows your nickname and recorded time. Pressure sends time totals, memory size and chip model.",
        "В рейтинге видны ник и зачтённое время. Для участия Pressure отправляет суммарное время, объём памяти и модель чипа."
      ),
      size: 12, secondary: true)
    configure(joinButton, title: t("Join…", "Участвовать…"), action: #selector(beginJoining))
    joinButton.bezelColor = .controlAccentColor
    joinButton.controlSize = .large
    joinButton.keyEquivalent = "\r"
    let invitationBody = rankingColumn(
      [invitationTitle, invitation, joinButton, privacy], spacing: 12)
    for view in [invitationTitle, invitation, privacy] {
      view.widthAnchor.constraint(equalTo: invitationBody.widthAnchor).isActive = true
    }
    let invitationCard = rankingSurface(invitationBody, inset: 20)
    guest = invitationCard

    periods.setLabel(t("This week", "Эта неделя"), forSegment: 0)
    periods.setLabel(t("Previous week", "Прошлая неделя"), forSegment: 1)
    periods.setAccessibilityLabel(t("Leaderboard week", "Неделя рейтинга"))
    periods.segmentStyle = .rounded
    periods.target = self
    periods.action = #selector(selectPeriod)
    configure(refreshButton, title: t("Refresh", "Обновить"), action: #selector(refresh))
    let toolbar = NSStackView(views: [periods, NSView(), refreshButton])
    toolbar.spacing = 8
    toolbar.distribution = .fill

    let header = row(
      place: t("Place", "Место"), player: t("Participant", "Участник"),
      detail: nil, time: t("Credited", "Зачтено"), own: false)
    let rowGroup = rankingColumn([header, tableRows], spacing: 6)
    for view in [header, tableRows] {
      view.widthAnchor.constraint(equalTo: rowGroup.widthAnchor).isActive = true
    }
    let tableCard = rankingSurface(rowGroup, inset: 12)
    table = tableCard

    let results = rankingColumn(
      [toolbar, season, ownResult, boardState, tableCard, syncDetail], spacing: 12)
    board = results
    for view in [toolbar, season, ownResult, boardState, tableCard, syncDetail] {
      view.widthAnchor.constraint(equalTo: results.widthAnchor).isActive = true
    }

    let stack = PressureDocumentStack()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 13
    stack.edgeInsets = NSEdgeInsets(top: 23, left: 25, bottom: 24, right: 25)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let sections: [NSView] = [title, trackSummary, invitationCard, results, accountState]
    for view in sections {
      stack.addArrangedSubview(view)
    }
    stack.setCustomSpacing(4, after: title)
    stack.setCustomSpacing(20, after: trackSummary)
    scroll.documentView = stack
    stack.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor).isActive = true
    for view in sections {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor, constant: -50).isActive = true
    }
    return scroll
  }

  private func row(place: String, player: String, detail: String?, time: String, own: Bool)
    -> NSView
  {
    let header = detail == nil
    let placeField = rankingLabel(place, size: 12, weight: .semibold, secondary: header)
    let name = NSTextField(labelWithString: player)
    name.font = .systemFont(ofSize: header ? 12 : 14, weight: .semibold)
    name.textColor = header ? .secondaryLabelColor : .labelColor
    name.lineBreakMode = .byTruncatingTail
    name.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
    let playerFields = [name] + (detail.map { [rankingLabel($0, size: 11, secondary: true)] } ?? [])
    let identity = rankingColumn(playerFields, spacing: 2)
    for field in playerFields {
      field.widthAnchor.constraint(equalTo: identity.widthAnchor).isActive = true
    }
    let timeField = rankingLabel(time, size: 12, weight: .medium, secondary: header)
    timeField.alignment = .right
    let line = NSStackView(views: [placeField, identity, timeField])
    line.distribution = .fill
    line.alignment = .centerY
    line.spacing = 12
    line.edgeInsets = NSEdgeInsets(top: header ? 4 : 8, left: 8, bottom: header ? 4 : 8, right: 8)
    line.heightAnchor.constraint(greaterThanOrEqualToConstant: header ? 24 : 45).isActive = true
    placeField.widthAnchor.constraint(equalToConstant: 47).isActive = true
    timeField.widthAnchor.constraint(equalToConstant: 78).isActive = true
    if own {
      line.wantsLayer = true
      line.layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.12).cgColor
      line.layer?.cornerRadius = 7
      name.textColor = .controlAccentColor
    }
    return line
  }

  private func categoryName(_ value: String) -> String {
    guard !value.isEmpty else { return t("Unavailable", "Недоступна") }
    return value.replacingOccurrences(of: "apple-max-ultra", with: "Apple Max / Ultra")
      .replacingOccurrences(of: "apple-pro", with: "Apple Pro")
      .replacingOccurrences(of: "apple-base", with: "Apple M")
      .replacingOccurrences(of: "intel", with: "Intel")
      .replacingOccurrences(of: "-small", with: t(" · ≤16 GiB", " · ≤16 ГиБ"))
      .replacingOccurrences(of: "-medium", with: t(" · >16–48 GiB", " · >16–48 ГиБ"))
      .replacingOccurrences(of: "-large", with: t(" · >48 GiB", " · >48 ГиБ"))
  }

  private func hours(_ seconds: Double) -> String {
    String(
      format: t("%.2f h", "%.2f ч"), locale: Locale(identifier: language.russian ? "ru" : "en"),
      seconds / 3600)
  }

  private func renderEntries(_ entries: [LeaderboardEntry], track: AchievementTrack) {
    guard entries != displayedEntries || controller.track != displayedTrack else { return }
    displayedEntries = entries
    displayedTrack = controller.track
    for view in tableRows.arrangedSubviews {
      tableRows.removeArrangedSubview(view)
      view.removeFromSuperview()
    }
    for entry in entries {
      let title =
        Achievement.catalog.last {
          $0.track == track && entry.seconds >= $0.threshold
        }?.title(russian: language.russian)
        ?? (track == .load ? t("Warming up", "Разогрев") : t("Taking it easy", "Без спешки"))
      let nickname = entry.own ? entry.nickname + t(" · You", " · Вы") : entry.nickname
      let result = row(
        place: entry.place, player: nickname, detail: title, time: hours(entry.seconds),
        own: entry.own)
      tableRows.addArrangedSubview(result)
      result.widthAnchor.constraint(equalTo: tableRows.widthAnchor).isActive = true
    }
  }

  public func render() {
    let load = controller.track == "load"
    trackButtons[0].state = load ? .on : .off
    trackButtons[1].state = load ? .off : .on
    trackHeading.stringValue =
      load ? t("Load leaderboard", "Рейтинг нагрузки") : t("Idle leaderboard", "Рейтинг простоя")
    trackSummary.stringValue =
      load
      ? t(
        "Macs are ranked by time spent under high load.",
        "Места определяет время, проведённое при высокой нагрузке.")
      : t(
        "Macs are ranked by time spent at a load score of exactly 1.",
        "Места определяет время с оценкой нагрузки ровно 1.")
    trackIcon.image = NSImage(
      systemSymbolName: load ? "flame.fill" : "snowflake", accessibilityDescription: nil)?
      .withSymbolConfiguration(.init(pointSize: 29, weight: .medium))
    trackIcon.contentTintColor = load ? .systemOrange : .systemTeal
    let knownCategory =
      controller.category.isEmpty ? controller.hardwareCategory ?? "" : controller.category
    category.stringValue = categoryName(knownCategory)
    let joined = controller.participating
    guest.isHidden = joined
    board.isHidden = !joined
    management.isHidden = !joined && !controller.hasSession
    management.isEnabled = !controller.isRefreshing
    stopItem.isHidden = !joined
    deleteItem.isHidden = !controller.hasSession
    recoveryItem.isHidden = !controller.hasSession
    joinButton.title =
      controller.hasSession
      ? t("Resume participation…", "Возобновить участие…") : t("Join…", "Участвовать…")
    accountState.stringValue = !joined ? controller.message : ""
    accountState.isHidden = accountState.stringValue.isEmpty
    guard joined else { return }

    periods.selectedSegment = controller.period == "current" ? 0 : 1
    refreshButton.isEnabled = !controller.isRefreshing && controller.hasSession
    if let date = controller.season {
      let formatter = DateFormatter()
      formatter.locale = Locale(identifier: language.russian ? "ru" : "en")
      formatter.timeZone = TimeZone(secondsFromGMT: 0)
      formatter.dateFormat = "d MMM yyyy"
      season.stringValue = t("Week of ", "Неделя с ") + formatter.string(from: date) + " · UTC"
    } else {
      season.stringValue = ""
    }
    season.isHidden = season.stringValue.isEmpty

    let entries = controller.rows.map { LeaderboardEntry($0) }
    let own = controller.own.map { LeaderboardEntry($0, own: true) } ?? entries.first { $0.own }
    if let own {
      ownResult.stringValue =
        t("Your result", "Ваш результат") + "  ·  #" + own.place + "  ·  " + hours(own.seconds)
    } else if controller.season != nil && !entries.isEmpty {
      ownResult.stringValue = t(
        "Your Mac has no credited time this week.",
        "У вашего Mac пока нет зачтённого времени за эту неделю.")
    } else {
      ownResult.stringValue = ""
    }
    ownResult.isHidden = ownResult.stringValue.isEmpty

    table.isHidden = entries.isEmpty
    boardState.isHidden = !entries.isEmpty
    if entries.isEmpty {
      if !controller.hasSession {
        boardState.stringValue = t(
          "Sign in again from the Participation menu.", "Войдите снова через меню «Участие».")
      } else if controller.isRefreshing {
        boardState.stringValue = t("Loading results…", "Загружаем результаты…")
      } else if controller.season != nil {
        boardState.stringValue = t(
          "No results this week in your category yet.",
          "За эту неделю в вашей категории пока нет результатов.")
      } else {
        boardState.stringValue = t(
          "Results are unavailable. Try Refresh.", "Результаты недоступны. Нажмите «Обновить».")
      }
    }
    renderEntries(entries, track: load ? .load : .idle)
    var messages = [controller.recordingMessage]
    if !controller.message.isEmpty { messages.append(controller.message) }
    if controller.pending {
      messages.append(t("Results waiting to sync.", "Есть результаты, ожидающие отправки."))
    }
    if controller.rejectedCount > 0 {
      messages.append(
        t("Submissions rejected: ", "Не приняты результаты: ") + String(controller.rejectedCount))
    }
    syncDetail.stringValue = messages.filter { !$0.isEmpty }.joined(separator: "\n")
  }

  @objc private func selectTrack(_ sender: NSButton) {
    controller.select(track: sender.tag == 0 ? "load" : "idle", period: controller.period)
  }

  @objc private func selectPeriod() {
    controller.select(
      track: controller.track, period: periods.selectedSegment == 0 ? "current" : "previous")
  }

  @objc private func refresh() { controller.refresh() }
  @objc private func beginJoining() { showJoinSheet(create: !controller.hasSession) }
  @objc private func signInAgain() { showJoinSheet(create: false) }

  private func showJoinSheet(create: Bool) {
    guard let window, joinSheet == nil else { return }
    let sheet = LeaderboardJoinSheet(
      language: language, nickname: controller.nickname, create: create)
    joinSheet = sheet
    sheet.onCancel = { [weak window, weak sheet] in
      if let sheet { window?.endSheet(sheet, returnCode: .cancel) }
    }
    sheet.onSubmit = { [weak self, weak sheet] email, password, nickname, create, recovery in
      guard let self, let sheet else { return }
      controller.join(
        email: email, password: password, nickname: nickname, register: create, recovery: recovery
      ) {
        [weak self, weak sheet] joined in
        guard let self, let sheet else { return }
        if joined {
          self.window?.endSheet(sheet, returnCode: .OK)
        } else {
          sheet.showFailure(self.controller.message)
        }
      }
    }
    window.beginSheet(sheet) { [weak self] _ in self?.joinSheet = nil }
    sheet.makeFirstResponder(sheet.email)
  }

  @objc private func stop() {
    let alert = NSAlert()
    alert.messageText = t("Stop sending new results?", "Отключить отправку результатов?")
    alert.informativeText = t(
      "Results waiting to sync will be cleared. Results already posted stay on the leaderboard.",
      "Время, которое ещё не отправилось, будет удалено. Результаты в рейтинге сохранятся.")
    alert.addButton(withTitle: t("Cancel", "Отмена"))
    alert.addButton(withTitle: t("Stop sending", "Отключить отправку"))
    if alert.runModal() == .alertSecondButtonReturn { controller.stopSharing() }
  }

  @objc private func leave() {
    let alert = NSAlert()
    alert.alertStyle = .warning
    alert.messageText = t(
      "Delete all your leaderboard results?", "Удалить все ваши результаты рейтинга?")
    alert.informativeText = t(
      "This removes participation for every Mac on this profile. Local achievements remain.",
      "Участие всех Mac этого профиля будет удалено. Личные достижения останутся.")
    alert.addButton(withTitle: t("Cancel", "Отмена"))
    alert.addButton(withTitle: t("Delete", "Удалить"))
    if alert.runModal() == .alertSecondButtonReturn { controller.leave() }
  }

  @objc private func showRecovery() {
    if controller.recoveryCode.isEmpty {
      controller.regenerateRecovery()
    } else {
      displayRecovery()
    }
  }

  public func displayRecovery() {
    let alert = NSAlert()
    alert.messageText = t("Save your recovery code", "Сохраните код восстановления")
    alert.informativeText = t(
      "Keep this code private. To move your leaderboard profile to another email, open Join and turn on Transfer a profile. Ordinary sign-in uses your email and password.",
      "Храните код в секрете. Чтобы перенести профиль рейтинга на другой email, откройте «Участвовать» и включите «Перенести профиль». Для обычного входа достаточно email и пароля."
    )
    let field = NSTextField(string: controller.recoveryCode)
    field.isEditable = false
    field.isSelectable = true
    field.frame = NSRect(x: 0, y: 0, width: 415, height: 26)
    alert.accessoryView = field
    alert.runModal()
  }
}

private final class LeaderboardJoinSheet: NSPanel {
  private let language: InterfaceLanguage
  let email = NSTextField()
  private let password = NSSecureTextField()
  private let nickname = NSTextField()
  private let recovery = NSSecureTextField()
  private let consent = NSButton(checkboxWithTitle: "", target: nil, action: nil)
  private let transfer = NSButton(checkboxWithTitle: "", target: nil, action: nil)
  private let mode = NSSegmentedControl(
    labels: ["", ""], trackingMode: .selectOne, target: nil, action: nil)
  private let status = rankingLabel(size: 12, secondary: true)
  private let cancel = NSButton()
  private let submit = NSButton()
  private var stack: NSStackView!
  private var recoveryGroup: NSView!
  var onCancel: (() -> Void)?
  var onSubmit: ((String, String, String, Bool, String) -> Void)?

  init(language: InterfaceLanguage, nickname: String, create: Bool) {
    self.language = language
    super.init(
      contentRect: NSRect(x: 0, y: 0, width: 474, height: 400), styleMask: [.titled],
      backing: .buffered, defer: false)
    let heading = rankingLabel(
      t("Join the leaderboard", "Участие в рейтинге"), size: 23, weight: .bold)
    mode.setLabel(t("Sign in", "Войти"), forSegment: 0)
    mode.setLabel(t("Create profile", "Создать профиль"), forSegment: 1)
    mode.selectedSegment = create ? 1 : 0
    mode.setAccessibilityLabel(t("Account action", "Действие с профилем"))
    mode.target = self
    mode.action = #selector(updateMode)
    email.placeholderString = "name@example.com"
    password.placeholderString = t("At least 8 characters", "От 8 символов")
    self.nickname.stringValue = nickname
    self.nickname.placeholderString = t("2–24 characters", "2–24 символа")
    self.nickname.toolTip = t(
      "This name appears on the leaderboard.", "Это имя увидят участники рейтинга.")

    transfer.title = t("Transfer a profile with a recovery code", "Перенести профиль по коду")
    transfer.target = self
    transfer.action = #selector(updateMode)
    let recoveryField = field(recovery, title: t("Recovery code", "Код восстановления"))
    let recoveryHelp = rankingLabel(
      t(
        "Use a different email from your old account.",
        "Укажите email, отличный от адреса старого аккаунта."),
      size: 12, secondary: true)
    let recoveryStack = rankingColumn([recoveryField, recoveryHelp], spacing: 5)
    for view in [recoveryField, recoveryHelp] {
      view.widthAnchor.constraint(equalTo: recoveryStack.widthAnchor).isActive = true
    }
    recoveryGroup = recoveryStack

    let privacy = rankingLabel(
      t(
        "Participation sends your time totals, memory size and chip model. Your nickname and time appear on the leaderboard.",
        "Для участия отправляются суммарное время, объём памяти и модель чипа. В рейтинге видны ваш ник и время."
      ),
      size: 12, secondary: true)
    consent.title = t(
      "I agree to share data for the leaderboard", "Согласен отправлять данные для рейтинга")
    cancel.title = t("Cancel", "Отмена")
    cancel.target = self
    cancel.action = #selector(dismiss)
    cancel.keyEquivalent = "\u{1b}"
    submit.target = self
    submit.action = #selector(confirm)
    submit.bezelStyle = .rounded
    submit.keyEquivalent = "\r"

    let actions = NSStackView(views: [NSView(), cancel, submit])
    actions.distribution = .fill
    actions.spacing = 8
    let fullWidth = [
      field(email, title: "Email"), field(password, title: t("Password", "Пароль")),
      field(self.nickname, title: t("Public nickname", "Ник в рейтинге")),
    ]
    let views =
      [heading, mode] + fullWidth + [transfer, recoveryGroup!, privacy, consent, status, actions]
    stack = rankingColumn(views, spacing: 10)
    stack.setCustomSpacing(14, after: mode)
    stack.setCustomSpacing(4, after: privacy)
    stack.translatesAutoresizingMaskIntoConstraints = false
    let root = NSView()
    contentView = root
    root.addSubview(stack)
    for view in fullWidth + [recoveryGroup!, privacy, status, actions] {
      view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
    }
    NSLayoutConstraint.activate([
      stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 22),
      stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -22),
      stack.topAnchor.constraint(equalTo: root.topAnchor, constant: 20),
    ])
    status.isHidden = true
    updateMode()
  }

  private func t(_ en: String, _ ru: String) -> String { language.text(en, ru) }

  private func field(_ input: NSTextField, title: String) -> NSStackView {
    input.setAccessibilityLabel(title)
    input.isBezeled = true
    input.bezelStyle = .roundedBezel
    input.heightAnchor.constraint(greaterThanOrEqualToConstant: 26).isActive = true
    let label = rankingLabel(title, size: 12, weight: .medium)
    label.setAccessibilityElement(false)
    let field = rankingColumn([label, input], spacing: 3)
    input.widthAnchor.constraint(equalTo: field.widthAnchor).isActive = true
    return field
  }

  private func fit() {
    contentView?.layoutSubtreeIfNeeded()
    setContentSize(NSSize(width: 474, height: ceil(stack.fittingSize.height) + 41))
  }

  @objc private func updateMode() {
    let create = mode.selectedSegment == 1
    submit.title =
      create
      ? t("Create and join", "Создать и вступить") : t("Sign in and join", "Войти и вступить")
    recoveryGroup.isHidden = transfer.state != .on
    if recoveryGroup.isHidden { recovery.stringValue = "" }
    status.isHidden = true
    fit()
  }

  private func setWorking(_ working: Bool) {
    for control in [email, password, nickname, recovery, consent, transfer, mode, cancel, submit]
      as [NSControl]
    {
      control.isEnabled = !working
    }
  }

  private func feedback(_ message: String, focus: NSResponder? = nil) {
    status.stringValue = message
    status.textColor = .systemRed
    status.isHidden = false
    fit()
    if let focus { makeFirstResponder(focus) }
  }

  func showFailure(_ message: String) {
    setWorking(false)
    feedback(
      message.isEmpty
        ? t("Could not join. Try again.", "Не удалось вступить. Попробуйте ещё раз.") : message,
      focus: password)
  }

  @objc private func dismiss() { onCancel?() }

  @objc private func confirm() {
    makeFirstResponder(nil)
    let address = email.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let name = nickname.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    let secret = password.stringValue
    let code =
      transfer.state == .on
      ? recovery.stringValue.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    guard address.contains("@") else {
      feedback(t("Enter your email address.", "Введите адрес email."), focus: email)
      return
    }
    guard secret.count >= 8 else {
      feedback(
        t(
          "Use at least 8 characters in the password.",
          "Пароль должен содержать не менее 8 символов."), focus: password)
      return
    }
    guard name.range(of: #"^[\p{L}\p{N} _.-]{2,24}$"#, options: .regularExpression) != nil else {
      feedback(
        t(
          "Use 2–24 letters, digits, spaces, dots, hyphens or underscores.",
          "Используйте 2–24 буквы, цифры, пробелы, точки, дефисы или подчёркивания."),
        focus: nickname)
      return
    }
    guard
      transfer.state != .on
        || code.range(of: #"^[a-f0-9]{48}$"#, options: .regularExpression) != nil
    else {
      feedback(
        t("Enter the full recovery code.", "Введите код восстановления целиком."), focus: recovery)
      return
    }
    guard consent.state == .on else {
      feedback(
        t("Confirm data sharing to participate.", "Подтвердите согласие на отправку данных."),
        focus: consent)
      return
    }
    password.stringValue = ""
    recovery.stringValue = ""
    status.stringValue = t("Connecting your profile…", "Подключаем профиль…")
    status.textColor = .secondaryLabelColor
    status.isHidden = false
    setWorking(true)
    fit()
    onSubmit?(address, secret, name, mode.selectedSegment == 1, code)
  }
}
