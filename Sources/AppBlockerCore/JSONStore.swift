import Foundation

public enum AppSupport {
    /// ~/Library/Application Support/AppBlocker, created if needed.
    public static func directory(fileManager: FileManager = .default) throws -> URL {
        let base = try fileManager.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true
        )
        let dir = base.appendingPathComponent("AppBlocker", isDirectory: true)
        try fileManager.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

/// A single Codable value stored as pretty-printed JSON with atomic writes.
public struct JSONStore<Value: Codable & Sendable>: Sendable {
    public enum LoadOutcome: Equatable, Sendable {
        case loaded
        case missingUsedDefault
        /// The file couldn't be decoded. It was moved aside to `backupURL` and defaults were used.
        case corruptUsedDefault(backupURL: URL)
    }

    public let url: URL

    public init(url: URL) {
        self.url = url
    }

    /// Returns nil if the file doesn't exist. Throws on read/decode errors.
    public func load() throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        let data = try Data(contentsOf: url)
        return try JSONDecoder.store.decode(Value.self, from: data)
    }

    public func save(_ value: Value) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let data = try JSONEncoder.store.encode(value)
        try data.write(to: url, options: [.atomic])
    }

    /// Loads the value, or falls back to `defaultValue`. A corrupt file is moved aside instead of overwritten,
    /// so a bad edit or a future-version file never gets silently lost.
    public func loadOrDefault(_ defaultValue: Value) -> (Value, LoadOutcome) {
        do {
            if let value = try load() { return (value, .loaded) }
            return (defaultValue, .missingUsedDefault)
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = url.deletingPathExtension()
                .appendingPathExtension("corrupt-\(stamp)")
                .appendingPathExtension(url.pathExtension)
            try? FileManager.default.moveItem(at: url, to: backup)
            return (defaultValue, .corruptUsedDefault(backupURL: backup))
        }
    }
}

extension JSONEncoder {
    static var store: JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }
}

extension JSONDecoder {
    static var store: JSONDecoder {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }
}
