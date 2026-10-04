import Foundation

public enum AchievementTrack: String, Codable, CaseIterable { case load, idle }
public struct Achievement: Identifiable {
  public let track: AchievementTrack
  public let hours: Int
  public let titleEN, titleRU, phraseEN, phraseRU: String
  public var id: String { String(format: "%@-%03dh", track.rawValue, hours) }
  public var asset: String { id }
  public let ruleVersion = 1
  public var threshold: Double { Double(hours) * 3600 }
  public func title(russian: Bool) -> String { russian ? titleRU : titleEN }
  public func phrase(russian: Bool) -> String { russian ? phraseRU : phraseEN }
  public func condition(russian: Bool) -> String {
    let time =
      hours == 24
      ? (russian ? "Накопленные сутки" : "One accumulated day")
      : hours == 168
        ? (russian ? "Накопленные семь суток" : "Seven accumulated days")
        : "\(hours) " + (russian ? (hours == 1 ? "час" : "часов") : (hours == 1 ? "hour" : "hours"))
    return time
      + (track == .load
        ? (russian ? " при высокой нагрузке" : " at high load")
        : (russian ? " с оценкой ровно 1" : " at score exactly 1"))
  }
  public static let catalog: [Achievement] = {
    let hours = [1, 10, 24, 100, 168, 500]
    let fire = [
      ("First roast", "Первый прожар", "Just getting warmed up.", "Мы только разогреваемся."),
      (
        "Warming the audience", "Прогрев аудитории", "An audience of one MacBook.",
        "Аудитория из одного MacBook. Уже прогрелась."
      ),
      (
        "Worth every penny", "На все деньги", "Every penny has a job to do.",
        "Каждый рубль должен отработать."
      ),
      (
        "Getting it all", "Выжимает всё", "Bought the whole processor. Using the whole processor.",
        "Купил весь процессор. Использую весь процессор."
      ),
      (
        "This roast is on me", "Прожарка за мой счёт", "Aluminum is on the menu.",
        "В меню сегодня алюминий."
      ),
      (
        "Industrial scale", "Промышленный масштаб", "A laptop on paper. A factory in practice.",
        "По документам ноутбук. По факту завод."
      ),
    ]
    let ice = [
      ("Quiet hour", "Тихий час", "Nothing urgent. Finally.", "Ничего срочного. Наконец-то."),
      ("Low-key", "На минималках", "Plenty of power. No rush.", "Возможности есть. Спешки нет."),
      ("Expensive wallpaper", "Дорогие обои", "At least it looks good.", "Зато как красиво стоит."),
      (
        "Untapped potential", "Потенциал не раскрыт", "We have that in common.",
        "Мы с ним в этом похожи."
      ),
      (
        "Room to spare", "Взял с запасом", "Still waiting for the future.",
        "На будущее хватит. Будущее пока не пришло."
      ),
      (
        "Cupertino retirement", "Пенсия в Купертино", "Retirement came early.",
        "На пенсию раньше срока."
      ),
    ]
    return [(AchievementTrack.load, fire), (.idle, ice)].flatMap { track, names in
      zip(hours, names).map { h, n in
        Achievement(
          track: track, hours: h, titleEN: n.0, titleRU: n.1, phraseEN: n.2, phraseRU: n.3)
      }
    }
  }()
}
public struct AchievementAward: Codable, Equatable {
  public let id: String
  public let ruleVersion: Int
  public let earnedAt: Date
  public init(id: String, ruleVersion: Int, earnedAt: Date) {
    self.id = id
    self.ruleVersion = ruleVersion
    self.earnedAt = earnedAt
  }
}
public struct AchievementProgress: Codable, Equatable {
  public var schemaVersion = 2
  public var loadSeconds: Double = 0
  public var idleSeconds: Double = 0
  public var awards: [AchievementAward] = []
  public init() {}
  public func seconds(_ track: AchievementTrack) -> Double {
    track == .load ? loadSeconds : idleSeconds
  }
  public func award(_ id: String) -> AchievementAward? { awards.first { $0.id == id } }
  public func validate() throws {
    guard (1...2).contains(schemaVersion), loadSeconds.isFinite, idleSeconds.isFinite,
      loadSeconds >= 0, idleSeconds >= 0, loadSeconds + idleSeconds <= 100 * 366 * 86400,
      Set(awards.map(\.id)).count == awards.count,
      awards.allSatisfy({
        !$0.id.isEmpty && $0.ruleVersion > 0 && $0.earnedAt.timeIntervalSince1970.isFinite
      })
    else { throw ProgressStore.Failure.invalid }
  }
}
public struct ObservedInterval {
  public let start, end: Double
  public let track: AchievementTrack
  public var seconds: Double { end - start }
}
/// One accumulator per collector session. No wall-clock duration and no persisted baseline.
public struct AchievementAccumulator {
  public private(set) var progress: AchievementProgress
  public private(set) var reliable = false
  private var last: (generation: UInt64, time: Double, track: AchievementTrack?, version: Int)?
  private var highestGeneration: UInt64?
  public init(progress: AchievementProgress = AchievementProgress()) { self.progress = progress }
  public mutating func interrupt() {
    last = nil
    reliable = false
  }
  public mutating func consume(
    _ snapshot: Snapshot, assessment: LoadAssessment?, now: Double, date: Date = Date(),
    version: Int = LoadPolicy.version
  ) -> (ObservedInterval?, [AchievementAward]) {
    if let generation = highestGeneration, snapshot.generation <= generation { return (nil, []) }
    highestGeneration = snapshot.generation
    guard !snapshot.isStale(now: now), let assessment, (0...10).contains(assessment.score) else {
      interrupt()
      return (nil, [])
    }
    reliable = true
    let track: AchievementTrack? =
      assessment.zone == .high ? .load : assessment.score == 1 ? .idle : nil
    let old = last
    last = (snapshot.generation, snapshot.timestamp, track, version)
    guard let old, old.version == version, let track, old.track == track,
      snapshot.timestamp > old.time, snapshot.timestamp - old.time <= LoadPolicy.staleAfter
    else { return (nil, []) }
    let interval = ObservedInterval(start: old.time, end: snapshot.timestamp, track: track)
    if track == .load {
      progress.loadSeconds += interval.seconds
    } else {
      progress.idleSeconds += interval.seconds
    }
    let awards = Achievement.catalog.filter {
      $0.track == track && progress.seconds(track) >= $0.threshold && progress.award($0.id) == nil
    }.map { AchievementAward(id: $0.id, ruleVersion: $0.ruleVersion, earnedAt: date) }
    progress.awards += awards
    return (interval, awards)
  }
}
