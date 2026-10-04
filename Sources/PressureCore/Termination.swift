import AppKit
import CPressure
import Darwin

public enum TargetValidity: Equatable { case valid, exited, changed, unavailable, forbidden }
public enum TerminationState: Equatable {
    case idle, requested, stillRunning, exited, rejected, invalid(TargetValidity)
}

/// A retained application instance, never a table index or a PID-only command.
public protocol TerminationHandle: AnyObject {
    func validate() -> TargetValidity
    var hasExited: Bool { get }
    func request(force: Bool) -> Bool
}

public final class TerminationSession {
    private let handle: TerminationHandle
    private var requestedAt: TimeInterval?
    public private(set) var state: TerminationState = .idle
    public init(handle: TerminationHandle) { self.handle = handle }
    public func request(force: Bool, now: TimeInterval) {
        let validity = handle.validate()
        guard validity == .valid else { state = .invalid(validity); return }
        guard handle.request(force: force) else { state = .rejected; return }
        requestedAt = now
        state = .requested
    }
    public func poll(now: TimeInterval) {
        guard requestedAt != nil else { return }
        if handle.hasExited { state = .exited; requestedAt = nil }
        else if now - requestedAt! >= 8 { state = .stillRunning }
    }
}

public final class AppTerminationTarget: TerminationHandle {
    private let reading: AppReading
    private let application: NSRunningApplication?
    public init(_ reading: AppReading) {
        self.reading = reading
        application = NSRunningApplication(processIdentifier: reading.root.pid)
    }
    public static func isEligible(_ reading: AppReading) -> Bool {
        reading.identity != nil && reading.root.pid != getpid() &&
        reading.root.bundleID != "com.apple.finder" &&
        reading.root.bundleID != Bundle.main.bundleIdentifier &&
        !reading.root.bundlePath.hasPrefix("/System/Library/")
    }
    public var hasExited: Bool { application?.isTerminated == true }
    public func validate() -> TargetValidity {
        guard Self.isEligible(reading) else { return .forbidden }
        guard let identity = reading.identity, let application else { return .unavailable }
        guard !application.isTerminated else { return .exited }
        guard application.activationPolicy == .regular else { return .forbidden }
        guard application.processIdentifier == identity.pid,
              let current = NSRunningApplication(processIdentifier: identity.pid),
              current.isEqual(application),
              current.bundleIdentifier == reading.root.bundleID,
              let bundle = current.bundleURL, canonical(bundle) == reading.root.bundlePath,
              let executable = current.executableURL else { return .changed }
        var raw = PMProcess()
        guard pm_process(identity.pid, &raw) == 0, raw.path_error == 0 else { return .unavailable }
        guard raw.uid == getuid() else { return .forbidden }
        guard raw.start_sec == identity.startSeconds, raw.start_usec == identity.startMicroseconds else { return .changed }
        let path = withUnsafePointer(to: &raw.path) { pointer in
            pointer.withMemoryRebound(to: CChar.self, capacity: 4096) { String(cString: $0) }
        }
        guard canonical(URL(fileURLWithPath:path)) == canonical(executable),
              canonical(executable).hasPrefix(reading.root.bundlePath + "/") else { return .changed }
        return .valid
    }
    private func canonical(_ url: URL) -> String { url.resolvingSymlinksInPath().standardizedFileURL.path }
    public func request(force: Bool) -> Bool {
        // Validate again immediately adjacent to the AppKit call, including after confirmation.
        guard validate() == .valid, let application else { return false }
        return force ? application.forceTerminate() : application.terminate()
    }
}
