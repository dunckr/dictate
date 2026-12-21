import Foundation

/// Settings read from ~/.config/dictate/config.json. Every key is optional.
public struct Config: Codable, Equatable {
    /// Speech model: parakeet-v2 (English), parakeet-v3 (multilingual) or bark3-clean
    /// (English, drops fillers and false starts itself).
    public var model: String = "parakeet-v2"
    /// Holding the hotkey longer than this stops recording on release.
    public var holdThresholdMs: Int = 300
    /// Bundle IDs where Cmd+K keeps its normal job.
    public var excludeApps: [String] = []
    /// Days to keep saved dictations; 0 keeps nothing.
    public var historyDays: Int = 30
    /// Delay before the previous clipboard is put back after a paste.
    public var pasteRestoreMs: Int = 250
    /// Clips with less speech than this are dropped.
    public var minSpeechMs: Int = 300
    /// Type words into the app while still talking, instead of pasting at the end.
    public var stream: Bool = true
    /// How often to re-transcribe while streaming.
    public var streamIntervalMs: Int = 100

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Config()
        model = try c.decodeIfPresent(String.self, forKey: .model) ?? d.model
        holdThresholdMs = try c.decodeIfPresent(Int.self, forKey: .holdThresholdMs) ?? d.holdThresholdMs
        excludeApps = try c.decodeIfPresent([String].self, forKey: .excludeApps) ?? d.excludeApps
        historyDays = try c.decodeIfPresent(Int.self, forKey: .historyDays) ?? d.historyDays
        pasteRestoreMs = try c.decodeIfPresent(Int.self, forKey: .pasteRestoreMs) ?? d.pasteRestoreMs
        minSpeechMs = try c.decodeIfPresent(Int.self, forKey: .minSpeechMs) ?? d.minSpeechMs
        stream = try c.decodeIfPresent(Bool.self, forKey: .stream) ?? d.stream
        streamIntervalMs = try c.decodeIfPresent(Int.self, forKey: .streamIntervalMs) ?? d.streamIntervalMs
    }

    public static var url: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/dictate/config.json")
    }

    /// Missing file gives the defaults; a broken file is an error so typos don't go unnoticed.
    public static func load(from url: URL = Config.url) throws -> Config {
        guard let data = try? Data(contentsOf: url) else { return Config() }
        return try JSONDecoder().decode(Config.self, from: data)
    }
}
