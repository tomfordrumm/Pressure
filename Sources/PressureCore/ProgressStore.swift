import Foundation
import CryptoKit

/// Owned by a serial queue. Corrupt/future data is preserved and never overwritten implicitly.
public final class ProgressStore {
    public enum Failure: Error { case invalid, checksum, recoveryRequired, futureSchema }
    private struct Envelope: Codable { let format: Int; let payload: Data; let sha256: String }
    public let directory: URL
    private var writable = false
    private var loaded = false
    public init(directory: URL) { self.directory = directory }
    public var file: URL { directory.appendingPathComponent("achievements.json") }
    public var backup: URL { directory.appendingPathComponent("achievements.backup.json") }
    private func checksum(_ data: Data) -> String { SHA256.hash(data:data).map { String(format:"%02x",$0) }.joined() }
    private func decode(_ data: Data) throws -> AchievementProgress {
        let envelope = try JSONDecoder().decode(Envelope.self,from:data)
        guard envelope.format == 1 else { throw Failure.futureSchema }
        guard checksum(envelope.payload) == envelope.sha256 else { throw Failure.checksum }
        var value = try JSONDecoder().decode(AchievementProgress.self,from:envelope.payload)
        guard value.schemaVersion <= 2 else { throw Failure.futureSchema }
        try value.validate()
        // v1 contained the same totals/award facts. v2 explicitly forbids restoring an interval baseline.
        value.schemaVersion = 2
        return value
    }
    public func load() throws -> AchievementProgress {
        loaded = true; writable = false
        guard FileManager.default.fileExists(atPath:file.path) else {
            guard !FileManager.default.fileExists(atPath:backup.path) else { throw Failure.recoveryRequired }
            writable = true; return AchievementProgress()
        }
        let value = try decode(Data(contentsOf:file)); writable = true; return value
    }
    public func recoveryCandidate() -> AchievementProgress? { try? decode(Data(contentsOf:backup)) }
    public func restoreBackup() throws -> AchievementProgress {
        let data = try Data(contentsOf:backup), value = try decode(data)
        if FileManager.default.fileExists(atPath:file.path) {
            try FileManager.default.copyItem(at:file,to:directory.appendingPathComponent("achievements.damaged-\(UUID().uuidString).json"))
        }
        try data.write(to:file,options:.atomic); loaded = true; writable = true
        return value
    }
    public func save(_ progress: AchievementProgress) throws {
        guard loaded, writable else { throw Failure.recoveryRequired }
        try progress.validate()
        try FileManager.default.createDirectory(at:directory,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let payload = try JSONEncoder().encode(progress)
        let data = try JSONEncoder().encode(Envelope(format:1,payload:payload,sha256:checksum(payload)))
        if FileManager.default.fileExists(atPath:file.path) {
            let previous = try Data(contentsOf:file)
            _ = try decode(previous)
            try previous.write(to:backup,options:.atomic)
            try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:backup.path)
        }
        try data.write(to:file,options:.atomic)
        try FileManager.default.setAttributes([.posixPermissions:0o600],ofItemAtPath:file.path)
    }
}
