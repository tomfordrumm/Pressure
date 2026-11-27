import AppKit

#if canImport(PressureCore)
  import PressureCore
#endif

public final class LeaderboardController {
  private let file: URL
  private let io = DispatchQueue(label: "Pressure.outbox", qos: .utility)
  private var state: LeaderboardOutbox
  private var batcher = LeaderboardBatcher()
  private var token: String?
  private var busy = false, failedStore = false
  private let readHardware: () -> HardwareClass
  private var now: () -> Double = { Collector.now }
  private var request: (String, [String: Any]?, String?) async throws -> [String: Any] = {
    try await PressureAPI.request($0, body: $1, token: $2)
  }
  private var readSecret: (String) -> String? = { PressureKeychain.read($0) }
  private var writeSecret: (String?, String) throws -> Void = {
    try PressureKeychain.write($0, account: $1)
  }
  private var renderUpdates = true
  var isRefreshing: Bool { busy }
  private func render() { if renderUpdates { window.render() } }

  // Fixtures use an isolated outbox, hardware, clock and transport, never Keychain or timers.
  init(
    directory: URL, state: LeaderboardOutbox, token: String?,
    now: @escaping () -> Double,
    renderUpdates: Bool = false, language: InterfaceLanguage = InterfaceLanguage(),
    request: @escaping (String, [String: Any]?, String?) async throws -> [String: Any]
  ) {
    file = directory.appendingPathComponent("leaderboard-outbox.json")
    self.state = state
    readHardware = { state.hardware }
    self.token = token
    self.now = now
    self.request = request
    self.renderUpdates = renderUpdates
    self.language = language
    var secrets: [String: String] = [:]
    readSecret = { secrets[$0] }
    writeSecret = { value, account in secrets[account] = value }
    if let draft = self.state.draft {
      self.state.packets.append(draft)
      self.state.draft = nil
    }
  }
  private var epoch = 0
  private var retryRead = false
  private var timer: Timer?
  private var lastRead: Date?
  public lazy var window = LeaderboardWindow(controller: self, language: language)
  public var participating: Bool { state.participating }
  public var category: String { state.category }
  var hardwareCategory: String? { state.hardware.category }
  var hasSession: Bool { token != nil }
  public var nickname: String { state.nickname }
  public var recoveryCode: String { readSecret("recovery") ?? "" }
  public private(set) var message = ""
  public private(set) var rows: [[String: Any]] = []
  public private(set) var own: [String: Any]?
  public private(set) var season: Date?
  public var track = "load", period = "current"
  private var language = InterfaceLanguage()
  public init(directory: URL) {
    file = directory.appendingPathComponent("leaderboard-outbox.json")
    readHardware = HardwareClass.current
    let device = PressureKeychain.read("device") ?? UUID().uuidString.lowercased()
    state = LeaderboardOutbox(device: device, hardware: HardwareClass.current())
    if FileManager.default.fileExists(atPath: file.path) {
      do {
        state = try JSONDecoder().decode(LeaderboardOutbox.self, from: Data(contentsOf: file))
        guard state.schemaVersion == 1, state.packets.count <= 512,
          state.packets.allSatisfy({ $0.isValid && $0.device == state.device }),
          state.draft.map({ $0.isValid && $0.device == state.device }) ?? true
        else { throw ProgressStore.Failure.invalid }
        if let draft = state.draft {
          state.packets.append(draft)
          state.draft = nil
        }
      } catch {
        failedStore = true
        state.participating = false
      }
    }
    token = readSecret("session")
    if readSecret("consent") != "on" { state.participating = false }
    timer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
      self?.refresh()
    }
    if participating { DispatchQueue.main.async { [weak self] in self?.refresh() } }
  }
  public func show() {
    if !participating && failedStore {
      message = language.text(
        "Cannot read the sync queue. The original file is preserved.",
        "Не удалось прочитать очередь. Исходный файл сохранён.")
    }
    window.showWindow(nil)
    render()
    NSApp.activate(ignoringOtherApps: true)
    if participating { refresh() }
  }
  private func persist() {
    guard !failedStore else { return }
    do {
      let data = try JSONEncoder().encode(state)
      let file = self.file
      io.async { [weak self] in
        do {
          try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700])
          try data.write(to: file, options: .atomic)
          try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
        } catch {
          DispatchQueue.main.async {
            self?.failedStore = true
            self?.message =
              self?.language.text(
                "Sync queue could not be saved. Sending paused.",
                "Очередь не сохранена. Отправка приостановлена.") ?? ""
            self?.render()
          }
        }
      }
    } catch { failedStore = true }
  }
  public func flush() { io.sync {} }
  public func accept(_ interval: ObservedInterval) {
    guard participating, !failedStore else { return }
    state.packets += batcher.append(interval, device: state.device)
    state.draft = batcher.current
    if state.packets.count > 512 {
      state.packets = Array(state.packets.suffix(512))
      message = language.text(
        "Some pending results expired.", "Часть ожидающих результатов устарела.")
    }
    persist()
    if renderUpdates && window.window?.isVisible == true { render() }
  }
  public var rejectedCount: Int { state.rejectedCount ?? 0 }
  public var recordingMessage: String {
    guard participating else { return "" }
    if failedStore {
      return language.text(
        "New leaderboard time is not being recorded: storage unavailable.",
        "Новое время рейтинга не учитывается: хранилище недоступно.")
    }
    return batcher.canRecord(now: now())
      ? language.text(
        "Observed time is being recorded. Pending results can sync within 48 hours.",
        "Наблюдаемое время учитывается. Ожидающие результаты можно дослать в течение 48 часов.")
      : language.text(
        "New leaderboard time is not being recorded until server time is confirmed. Local achievements continue.",
        "Новое время рейтинга не учитывается до подтверждения времени сервера. Личные достижения продолжаются."
      )
  }
  public var pending: Bool { state.draft != nil || !state.packets.isEmpty }
  public func interrupt() {
    if let packet = batcher.interrupt() { state.packets.append(packet) }
    state.draft = nil
    epoch += 1
    persist()
  }
  public func join(
    email: String, password: String, nickname: String, register: Bool, recovery: String = "",
    completion: ((Bool) -> Void)? = nil
  ) {
    guard !busy, !failedStore else {
      completion?(false)
      return
    }
    busy = true
    let generation = epoch
    message = language.text("Signing in…", "Входим…")
    render()
    Task { @MainActor in
      var joined = false
      defer {
        busy = false
        render()
        completion?(joined)
      }
      do {
        var body: [String: Any] = ["email": email, "password": password]
        if register { body["name"] = nickname }
        let auth = try await request(register ? "/api/auth/register" : "/api/auth/login", body, nil)
        guard epoch == generation else { return }
        guard let session = auth["token"] as? String else {
          throw PressureAPI.Failure(status: 0, code: "invalid_session")
        }
        try writeSecret(session, "session")
        token = session
        if !recovery.isEmpty {
          let r = try await request(
            "/index.php?action=recover", ["recoveryCode": recovery], session)
          if let c = r["recoveryCode"] as? String {
            try writeSecret(c, "recovery")
          }
        }
        guard epoch == generation else { return }
        let hardware = readHardware()
        guard hardware.category != nil else {
          throw PressureAPI.Failure(status: 422, code: "unknown_hardware")
        }
        let r = try await request(
          "/index.php?action=join",
          [
            "nickname": nickname, "device": state.device,
            "hardware": ["ramBytes": hardware.ramBytes, "chip": hardware.chip],
          ], session)
        guard epoch == generation else { return }
        if let c = r["recoveryCode"] as? String {
          try writeSecret(c, "recovery")
        }
        try writeSecret(state.device, "device")
        try writeSecret("on", "consent")
        state.participating = true
        joined = true
        state.nickname = nickname
        state.hardware = hardware
        state.category = r["category"] as? String ?? ""
        state.draft = nil
        setAnchor(r)
        persist()
        message = language.text(
          "Joined. Only new observed time counts.",
          "Вы участвуете. Считается только новое наблюдаемое время.")
        DispatchQueue.main.async { [weak self] in self?.refresh() }
      } catch { showError(error, joining: true) }
    }
  }
  func setAnchor(_ response: [String: Any]) {
    guard let time = response["serverTime"] as? NSNumber else { return }
    guard time.int64Value >= max(state.packets.map(\.end).max() ?? 0, state.draft?.end ?? 0) else {
      return
    }
    guard batcher.setAnchor(server: time.int64Value, uptime: now()) else { return }
    let cutoff = time.int64Value - 172_800_000
    let original = state.packets.count
    state.packets.removeAll { $0.start < cutoff }
    if state.packets.count < original {
      message = language.text(
        "Results older than 48 hours expired.", "Результаты старше 48 часов больше не принимаются.")
    }
  }
  public func refresh() {
    guard participating, !busy, !failedStore, let token else { return }
    if let packet = batcher.sealIfAged(now: now()) {
      state.packets.append(packet)
      state.draft = nil
      persist()
    }
    // Refresh is advisory until it succeeds; offline observation keeps the existing anchor.
    busy = true
    let generation = epoch
    let requestedTrack = track
    let requestedPeriod = period
    render()
    Task { @MainActor in
      defer {
        busy = false
        render()
        if retryRead {
          retryRead = false
          refresh()
        }
      }
      do {
        if HardwareClass.current() != state.hardware {
          throw PressureAPI.Failure(status: 409, code: "hardware_changed")
        }
        if batcher.needsAnchor(now: now()) {
          let r = try await request("/index.php?action=health", nil, nil)
          guard epoch == generation, participating else { return }
          setAnchor(r)
        }
        while let packet = state.packets.first {
          let body =
            try JSONSerialization.jsonObject(with: JSONEncoder().encode(packet)) as! [String: Any]
          do { _ = try await request("/index.php?action=submit", body, token) } catch let error
            as PressureAPI.Failure where [409, 422].contains(error.status)
          {
            guard epoch == generation, participating else { return }
            state.packets.removeFirst()
            state.rejectedCount = (state.rejectedCount ?? 0) + 1
            state.lastRejection = error.code
            persist()
            throw error
          }
          guard epoch == generation, participating else { return }
          state.packets.removeFirst()
          persist()
          // One write per timer tick respects both site and platform limits.
          break
        }
        let r = try await request(
          "/index.php?action=board&device=\(state.device)&track=\(requestedTrack)&period=\(requestedPeriod)",
          nil, token)
        guard epoch == generation, participating else { return }
        guard requestedTrack == track, requestedPeriod == period else {
          retryRead = true
          return
        }
        rows = r["rows"] as? [[String: Any]] ?? []
        own = r["own"] as? [String: Any]
        season = (r["season"] as? NSNumber).map {
          Date(timeIntervalSince1970: $0.doubleValue / 1000)
        }
        lastRead = Date()
        if let time = r["serverTime"] as? NSNumber {
          state.packets.removeAll { $0.start < time.int64Value - 172_800_000 }
          persist()
        }
        message = language.text("Updated just now.", "Только что обновлено.")
      } catch { showError(error) }
    }
  }
  private func showError(_ error: Error, joining: Bool = false) {
    if let e = error as? PressureAPI.Failure {
      if e.code == "unknown_hardware" {
        message = language.text(
          "This Mac has no supported hardware category yet.",
          "Для этого Mac пока нет поддерживаемой категории железа.")
      } else if joining && e.code == "invalid_recovery" {
        message = language.text(
          "Check the recovery code and try again.",
          "Проверьте код восстановления и попробуйте ещё раз.")
      } else if joining && e.code == "already_participating" {
        message = language.text(
          "Transfer requires an email without a leaderboard profile.",
          "Для переноса нужен email, с которым ещё не создан профиль рейтинга.")
      } else if joining && e.status == 422 {
        message = language.text(
          "Check your email, password (at least 8 characters), and nickname (2–24 letters or digits).",
          "Проверьте email, пароль от 8 символов и ник из 2–24 букв или цифр.")
      } else if e.status == 429 {
        message = language.text(
          "Sending pending. Server asked to retry later.",
          "Отправка ожидается. Сервер просит повторить позже.")
      } else if e.code == "excluded" {
        message = language.text(
          "This result was excluded. Local achievements are unaffected.",
          "Результат исключён. Личные достижения продолжают работать.")
      } else if e.code == "hardware_changed" {
        message = language.text(
          "Hardware changed. Leave participation and rejoin to register a new category.",
          "Железо изменилось. Удалите участие и вступите заново для новой категории.")
      } else if [401, 403].contains(e.status) {
        message = language.text(
          "Sign in again. Local achievements are still available.",
          "Войдите снова. Личные достижения доступны.")
      } else if [409, 422].contains(e.status) {
        message = language.text(
          "Result rejected. It was not added to your ranking.",
          "Результат отклонён и не добавлен в рейтинг.")
      } else {
        message = language.text(
          "Server unavailable. Sending is pending.", "Сервер недоступен. Отправка ожидается.")
      }
    } else {
      message = language.text("No connection. Sending is pending.", "Нет сети. Отправка ожидается.")
    }
    if let lastRead {
      message +=
        language.text(" Cached data: ", " Устаревшие данные: ")
        + DateFormatter.localizedString(from: lastRead, dateStyle: .short, timeStyle: .short)
    }
  }
  public func select(track: String, period: String) {
    self.track = track
    self.period = period
    rows = []
    own = nil
    season = nil
    lastRead = nil
    if participating { message = language.text("Loading…", "Загружаем…") }
    render()
    guard participating else { return }
    if busy { retryRead = true } else { refresh() }
  }
  public func regenerateRecovery() {
    guard let token else { return }
    Task { @MainActor in
      do {
        let r = try await request("/index.php?action=recovery-code", [:], token)
        if let code = r["recoveryCode"] as? String {
          try writeSecret(code, "recovery")
        }
        window.displayRecovery()
      } catch {
        showError(error)
        render()
      }
    }
  }
  public func stopSharing() {
    do { try writeSecret("off", "consent") } catch {
      message = language.text(
        "Could not save participation preference in Keychain.",
        "Не удалось сохранить выбор участия в Связке ключей.")
    }
    epoch += 1
    state.participating = false
    state.packets = []
    state.draft = nil
    _ = batcher.interrupt()
    persist()
    flush()
    message = language.text(
      "Sending disabled. Use Delete participation to remove server results.",
      "Отправка отключена. Чтобы убрать серверные результаты, удалите участие.")
    render()
  }
  public func leave() {
    stopSharing()
    guard let token else { return }
    Task { @MainActor in
      do {
        _ = try await request("/index.php?action=leave", [:], token)
        _ = try? await request("/api/auth/logout", [:], token)
        try writeSecret(nil, "session")
        try writeSecret(nil, "recovery")
        self.token = nil
        rows = []
        own = nil
        message = language.text(
          "Participation deleted. Your local collection is unchanged.",
          "Участие удалено. Личная коллекция сохранена.")
      } catch {
        showError(error)
        message += language.text(
          " Sending stays disabled; retry deletion when online.",
          " Отправка отключена; повторите удаление, когда появится сеть.")
      }
      render()
    }
  }
}
