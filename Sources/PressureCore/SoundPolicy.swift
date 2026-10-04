import Foundation

public enum SoundEvent: String { case load, launch }
public enum SoundPack: String, CaseIterable { case calm, comic }

/// Monotonic clock supplied by the caller. Suppressed events are consumed, never queued.
public struct SoundPolicy {
    private var redSince: TimeInterval?
    private var calmSince: TimeInterval?
    private var armed = true
    private var lastSample: TimeInterval?
    private var lastSound: TimeInterval?
    public init() {}
    public func isSustained(now: TimeInterval) -> Bool {
        guard let redSince, let lastSample, now >= lastSample, now - lastSample <= LoadPolicy.staleAfter else { return false }
        return now - redSince >= 10
    }
    public mutating func reset() {
        redSince = nil; calmSince = nil; armed = true; lastSample = nil
        // Keep the global cooldown across unknown data and sleep.
    }
    public mutating func update(now: TimeInterval, high: Bool?, launched: Bool = false, muted: Bool = false) -> SoundEvent? {
        guard now.isFinite, let high else { reset(); return nil }
        if let previous = lastSample, now < previous || now - previous > LoadPolicy.staleAfter { reset() }
        let wasSustained = redSince.map { now - $0 >= 10 } == true && lastSample != nil
        lastSample = now
        var load = false
        if high {
            calmSince = nil
            if redSince == nil { redSince = now }
            if now - redSince! >= 10, armed { load = true; armed = false }
        } else {
            redSince = nil
            if calmSince == nil { calmSince = now }
            if now - calmSince! >= 30 { armed = true }
        }
        let event: SoundEvent? = high && wasSustained && launched ? .launch : load ? .load : nil
        guard let event, !muted, lastSound.map({now - $0 >= 60}) ?? true else { return nil }
        lastSound = now
        return event
    }
}

public final class SoundSettings {
    private let defaults: UserDefaults
    public var pack: SoundPack {
        get { SoundPack(rawValue: defaults.string(forKey:"soundPack") ?? "") ?? .calm }
        set { defaults.set(newValue.rawValue,forKey:"soundPack") }
    }
    public var muted: Bool {
        get { defaults.bool(forKey:"soundMuted") }
        set { defaults.set(newValue,forKey:"soundMuted") }
    }
    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        defaults.set(1,forKey:"settingsVersion")
        if SoundPack(rawValue:defaults.string(forKey:"soundPack") ?? "") == nil { defaults.set(SoundPack.calm.rawValue,forKey:"soundPack") }
    }
}
