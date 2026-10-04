import AppKit

#if canImport(PressureCore)
  import PressureCore
#endif

public final class LeaderboardWindow: NSWindowController {
  private unowned let controller: LeaderboardController
  private let language: InterfaceLanguage
  private let email = NSTextField(), password = NSSecureTextField(), nickname = NSTextField(),
    recovery = NSSecureTextField()
  private let consent = NSButton(checkboxWithTitle: "", target: nil, action: nil)
  private let status = NSTextField(wrappingLabelWithString: "")
  private let details = NSTextField(wrappingLabelWithString: "")
  private let list = NSTextField(wrappingLabelWithString: "")
  private let credentials = NSStackView()
  private var reauth = false
  private let tracks = NSSegmentedControl(
    labels: ["", ""], trackingMode: .selectOne, target: nil, action: nil)
  private let periods = NSSegmentedControl(
    labels: ["", ""], trackingMode: .selectOne, target: nil, action: nil)
  public init(controller: LeaderboardController, language: InterfaceLanguage = InterfaceLanguage())
  {
    self.language = language
    self.controller = controller
    let w = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 650, height: 790),
      styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
    super.init(window: w)
    w.title = t("Pressure · Weekly leaderboards", "Pressure · Недельные рейтинги")
    w.minSize = NSSize(width: 600, height: 680)
    let root = NSView()
    w.contentView = root
    let scroll = NSScrollView()
    scroll.hasVerticalScroller = true
    scroll.translatesAutoresizingMaskIntoConstraints = false
    root.addSubview(scroll)
    let stack = PressureDocumentStack()
    stack.orientation = .vertical
    stack.alignment = .leading
    stack.spacing = 12
    stack.edgeInsets = NSEdgeInsets(top: 24, left: 24, bottom: 24, right: 24)
    stack.translatesAutoresizingMaskIntoConstraints = false
    scroll.documentView = stack
    let heading = NSTextField(
      labelWithString: t("A little friendly competition", "Немного дружеского соревнования"))
    heading.font = .systemFont(ofSize: 23, weight: .bold)
    stack.addArrangedSubview(heading)
    let note = NSTextField(
      wrappingLabelWithString: t(
        "Weekly seasons start Monday at 00:00 UTC. Each Mac competes in its hardware category. Client measurements, no prizes. This does not measure performance or whether you are away.",
        "Сезон начинается в понедельник, 00:00 UTC. Каждый Mac соревнуется в своей категории железа. Клиентские измерения, без призов. Это не измерение производительности или вашего отсутствия."
      ))
    stack.addArrangedSubview(note)
    credentials.orientation = .vertical
    credentials.alignment = .leading
    credentials.spacing = 8
    for (field, en, ru) in [
      (email, "Email", "Email"),
      (password, "Password, at least 8 characters", "Пароль, от 8 символов"),
      (nickname, "Nickname, 2–24 characters", "Ник, 2–24 символа"),
      (
        recovery, "Recovery code, only to transfer an old profile",
        "Код восстановления, только для переноса профиля"
      ),
    ] {
      field.placeholderString = t(en, ru)
      field.setAccessibilityLabel(t(en, ru))
      field.widthAnchor.constraint(equalToConstant: 560).isActive = true
      credentials.addArrangedSubview(field)
    }
    consent.title = t(
      "I agree to send new aggregate results and RAM/chip details",
      "Я согласен отправлять новые агрегаты и данные RAM/чипа")
    credentials.addArrangedSubview(consent)
    let actions = NSStackView(views: [
      button(t("Sign in and join", "Войти и участвовать"), #selector(login)),
      button(t("Create profile and join", "Создать профиль и участвовать"), #selector(register)),
    ])
    credentials.addArrangedSubview(actions)
    stack.addArrangedSubview(credentials)
    tracks.setLabel(t("Load", "Нагрузка"), forSegment: 0)
    tracks.setLabel(t("Idle", "Простой"), forSegment: 1)
    tracks.selectedSegment = 0
    tracks.target = self
    tracks.action = #selector(change)
    periods.setLabel(t("This week", "Эта неделя"), forSegment: 0)
    periods.setLabel(t("Previous week", "Прошлая неделя"), forSegment: 1)
    periods.selectedSegment = 0
    periods.target = self
    periods.action = #selector(change)
    stack.addArrangedSubview(
      NSStackView(views: [tracks, periods, button(t("Refresh", "Обновить"), #selector(refresh))]))
    details.font = .systemFont(ofSize: 13, weight: .medium)
    stack.addArrangedSubview(details)
    status.textColor = .secondaryLabelColor
    stack.addArrangedSubview(status)
    list.font = .monospacedDigitSystemFont(ofSize: 14, weight: .regular)
    list.maximumNumberOfLines = 0
    list.isSelectable = true
    stack.addArrangedSubview(list)
    stack.addArrangedSubview(
      NSStackView(views: [
        button(t("Stop sending", "Отключить отправку"), #selector(stop)),
        button(t("Delete participation…", "Удалить участие…"), #selector(leave)),
      ]))
    stack.addArrangedSubview(button(t("Sign in again…", "Войти снова…"), #selector(signInAgain)))
    stack.addArrangedSubview(
      button(t("Recovery code…", "Код восстановления…"), #selector(showRecovery)))
    for v in [note, details, status, list] {
      v.widthAnchor.constraint(equalToConstant: 560).isActive = true
    }
    NSLayoutConstraint.activate([
      scroll.leadingAnchor.constraint(equalTo: root.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: root.trailingAnchor),
      scroll.topAnchor.constraint(equalTo: root.topAnchor),
      scroll.bottomAnchor.constraint(equalTo: root.bottomAnchor),
      stack.widthAnchor.constraint(equalToConstant: 608),
    ])
    w.center()
    render()
  }
  required init?(coder: NSCoder) { fatalError() }
  private func t(_ en: String, _ ru: String) -> String { language.text(en, ru) }
  private func button(_ title: String, _ action: Selector) -> NSButton {
    let b = NSButton(title: title, target: self, action: action)
    b.bezelStyle = .rounded
    return b
  }
  @objc private func signInAgain() {
    reauth = true
    render()
  }
  @objc private func login() { join(false) }
  @objc private func register() { join(true) }
  private func join(_ register: Bool) {
    guard consent.state == .on else {
      status.stringValue = t(
        "Choose whether to participate before joining.", "Для вступления нужно согласие на участие."
      )
      return
    }
    controller.join(
      email: email.stringValue, password: password.stringValue, nickname: nickname.stringValue,
      register: register, recovery: recovery.stringValue)
    password.stringValue = ""
    recovery.stringValue = ""
  }
  @objc private func refresh() { controller.refresh() }
  @objc private func change() {
    controller.select(
      track: tracks.selectedSegment == 0 ? "load" : "idle",
      period: periods.selectedSegment == 0 ? "current" : "previous")
  }
  @objc private func stop() { controller.stopSharing() }
  @objc private func leave() {
    let a = NSAlert()
    a.messageText = t(
      "Delete all your leaderboard results?", "Удалить все ваши результаты рейтинга?")
    a.informativeText = t(
      "This removes participation for every Mac on this profile. Local achievements remain.",
      "Участие всех Mac этого профиля будет удалено. Личные достижения останутся.")
    a.addButton(withTitle: t("Cancel", "Отмена"))
    a.addButton(withTitle: t("Delete", "Удалить"))
    if a.runModal() == .alertSecondButtonReturn { controller.leave() }
  }
  @objc private func showRecovery() {
    if controller.recoveryCode.isEmpty {
      controller.regenerateRecovery()
    } else {
      displayRecovery()
    }
  }
  public func displayRecovery() {
    let a = NSAlert()
    a.messageText = t("Save your recovery code", "Сохраните код восстановления")
    a.informativeText = t(
      "Keep this code private. If you lose access, create a new YHub app account with a different email and enter this code when joining. It transfers your leaderboard profile. Ordinary sign-in uses your email and password. There is no email reset in this backend.",
      "Храните код в секрете. Если потеряете доступ, создайте новый аккаунт приложения с другим email и введите код при вступлении. Он перенесёт профиль рейтинга. Обычный вход использует email и пароль. Сброса по почте в этом backend нет."
    )
    let field = NSTextField(string: controller.recoveryCode)
    field.isEditable = false
    field.isSelectable = true
    field.frame = NSRect(x: 0, y: 0, width: 500, height: 26)
    a.accessoryView = field
    a.runModal()
  }
  public func render() {
    credentials.isHidden = controller.participating && !reauth
    status.stringValue =
      controller.recordingMessage + "\n" + controller.message
      + (controller.pending ? t(" Pending submission.", " Отправка ожидается.") : "")
    if controller.rejectedCount > 0 {
      status.stringValue +=
        " " + t("Rejected packets: ", "Отклонено пакетов: ") + String(controller.rejectedCount)
    }
    let category = controller.category.replacingOccurrences(
      of: "apple-max-ultra", with: "Apple Max / Ultra"
    ).replacingOccurrences(of: "apple-pro", with: "Apple Pro").replacingOccurrences(
      of: "apple-base", with: "Apple M"
    ).replacingOccurrences(of: "intel", with: "Intel").replacingOccurrences(
      of: "-small", with: t(" · ≤16 GiB", " · ≤16 ГиБ")
    ).replacingOccurrences(of: "-medium", with: t(" · >16–48 GiB", " · >16–48 ГиБ"))
      .replacingOccurrences(of: "-large", with: t(" · >48 GiB", " · >48 ГиБ"))
    details.stringValue = t("Category: ", "Категория: ") + category
    if let date = controller.season {
      let f = DateFormatter()
      f.dateFormat = "yyyy-MM-dd"
      f.timeZone = TimeZone(secondsFromGMT: 0)
      details.stringValue += " · " + f.string(from: date) + " 00:00 UTC"
    }
    func line(_ row: [String: Any]) -> String {
      let ms = (row["milliseconds"] as? NSNumber)?.doubleValue ?? 0
      let hours = ms / 3_600_000
      let track: AchievementTrack = controller.track == "load" ? .load : .idle
      let title =
        Achievement.catalog.filter { $0.track == track && $0.threshold <= ms / 1000 }.last?.title(
          russian: language.russian)
        ?? (track == .load ? t("Warming up", "Разогрев") : t("Taking it easy", "Без спешки"))
      let time = String(format: t("%.2f h", "%.2f ч"), hours)
      return "\(row["rank"] ?? "—"). \(row["nickname"] ?? "") · \(time) · \(title)"
        + ((row["own"] as? Bool == true) ? t(" · You", " · Вы") : "")
    }
    var values = controller.rows.map(line)
    if let own = controller.own, !controller.rows.contains(where: { $0["own"] as? Bool == true }) {
      values += [t("Your result", "Ваш результат"), line(own)]
    }
    if controller.own == nil, controller.participating {
      values.append(
        t(
          "Your Mac: no credited time this season.",
          "Ваш Mac: в этом сезоне ещё нет зачтённого времени."))
    }
    list.stringValue = values.joined(separator: "\n\n")
  }
}
