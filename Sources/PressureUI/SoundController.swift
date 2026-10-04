import AppKit
#if canImport(PressureCore)
import PressureCore
#endif

/// Workspace launch notifications and fresh measurements meet here on the main thread.
public final class SoundController {
    public let settings: SoundSettings
    private var policy = SoundPolicy()
    private var knownApps: [NSRunningApplication] = []
    private var observers: [NSObjectProtocol] = []
    private var pendingLaunch = false
    private var sound: NSSound?
    private let clock: () -> TimeInterval
    private let resourceURL: (SoundPack, SoundEvent) -> URL?
    private let onEvent: ((SoundEvent) -> Void)?
    public init(settings: SoundSettings = SoundSettings(), clock: @escaping () -> TimeInterval = { Collector.now },
                resourceURL: @escaping (SoundPack, SoundEvent) -> URL? = { pack, event in
                    Bundle.main.url(forResource:"\(pack.rawValue)-\(event.rawValue)",withExtension:"wav")
                }, onEvent: ((SoundEvent) -> Void)? = nil) {
        self.settings = settings; self.clock = clock; self.resourceURL = resourceURL; self.onEvent = onEvent
        knownApps = NSWorkspace.shared.runningApplications
        let center = NSWorkspace.shared.notificationCenter
        observers.append(center.addObserver(forName:NSWorkspace.didLaunchApplicationNotification,object:nil,queue:.main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.launched(app)
        })
        observers.append(center.addObserver(forName:NSWorkspace.didTerminateApplicationNotification,object:nil,queue:.main) { [weak self] note in
            guard let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.knownApps.removeAll { $0.isEqual(app) }
        })
    }
    deinit { observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }; sound?.stop() }
    private func launched(_ app: NSRunningApplication) {
        guard !knownApps.contains(where: { $0.isEqual(app) }) else { return }
        knownApps.append(app)
        guard app.activationPolicy == .regular, !app.isTerminated,
              app.processIdentifier != getpid(), app.bundleURL != nil,
              Collector.isCurrentUserProcess(app.processIdentifier),
              !settings.muted, policy.isSustained(now:clock()) else { return }
        pendingLaunch = true
    }
    public func update(now: TimeInterval, high: Bool?) {
        let event = policy.update(now:now,high:high,launched:pendingLaunch,muted:settings.muted)
        pendingLaunch = false
        if high == nil { sound?.stop() }
        if let event { onEvent?(event); _ = play(event) }
    }
    public func reset() { policy.reset(); pendingLaunch = false; sound?.stop() }
    public func settingsChanged(muted: Bool, pack: SoundPack) {
        settings.muted = muted; settings.pack = pack
        if muted { pendingLaunch = false; sound?.stop() }
    }
    /// Explicit listening preview; does not simulate a load event or affect cooldown.
    @discardableResult public func play(_ event: SoundEvent) -> Bool {
        guard !settings.muted, let url = resourceURL(settings.pack,event),
              let next = NSSound(contentsOf:url,byReference:false) else { return false }
        sound?.stop(); sound = next
        return next.play()
    }
    public var isPlaying: Bool { sound?.isPlaying == true }
}
