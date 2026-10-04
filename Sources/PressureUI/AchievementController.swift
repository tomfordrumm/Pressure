import AppKit

#if canImport(PressureCore)
  import PressureCore
#endif

/// All progress IO and mutation runs on this queue, never on the UI/collector thread.
public final class AchievementController {
  private let queue = DispatchQueue(label: "Pressure.achievements", qos: .utility)
  private let store: ProgressStore
  private var accumulator = AchievementAccumulator()
  private var failed = false
  private var loaded = false
  public lazy var window = AchievementWindow()
  public var onInterval: ((ObservedInterval) -> Void)?
  public init(directory: URL) {
    store = ProgressStore(directory: directory)
    window.onRecover = { [weak self] in self?.recover() }
    queue.async { [self] in
      do {
        accumulator = AchievementAccumulator(progress: try store.load())
        loaded = true
      } catch { failed = true }
      publish()
    }
  }
  public func consume(_ snapshot: Snapshot, assessment: LoadAssessment?, now: Double) {
    queue.async { [self] in
      guard loaded, !failed else { return }
      var candidate = accumulator
      let (interval, awards) = candidate.consume(snapshot, assessment: assessment, now: now)
      do {
        if candidate.progress != accumulator.progress { try store.save(candidate.progress) }
        accumulator = candidate
        if let interval { DispatchQueue.main.async { [weak self] in self?.onInterval?(interval) } }
        publish(awards)
      } catch {
        failed = true
        accumulator.interrupt()
        publish()
      }
    }
  }
  public func interrupt() {
    queue.async { [self] in
      accumulator.interrupt()
      publish()
    }
  }
  public func flush() { queue.sync {} }
  private func recover() {
    queue.async { [self] in
      do {
        accumulator = AchievementAccumulator(progress: try store.restoreBackup())
        failed = false
        loaded = true
      } catch { failed = true }
      publish()
    }
  }
  private func publish(_ awards: [AchievementAward] = []) {
    let value = accumulator.progress
    let reliable = accumulator.reliable
    let error = failed
    let canRecover = failed && store.recoveryCandidate() != nil
    DispatchQueue.main.async { [weak self] in
      self?.window.update(
        value, reliable: reliable, error: error, canRecover: canRecover, newAwards: awards)
    }
  }
  public func show() {
    window.showWindow(nil)
    NSApp.activate(ignoringOtherApps: true)
  }
}
