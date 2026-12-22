import Foundation

/// What gets written to meta.json for each dictation. Later milestones add
/// fields (LLM output, style); readers must tolerate missing keys.
public struct DictationRecord: Codable, Equatable {
    public var date: Date
    public var app: String?
    public var model: String
    public var raw: String
    public var cleaned: String
    public var pasted: Bool
    public var streamed: Bool?
    public var audioSeconds: Double
    public var timingsMs: [String: Int]

    public init(
        date: Date,
        app: String?,
        model: String,
        raw: String,
        cleaned: String,
        pasted: Bool,
        streamed: Bool? = nil,
        audioSeconds: Double,
        timingsMs: [String: Int]
    ) {
        self.date = date
        self.app = app
        self.model = model
        self.raw = raw
        self.cleaned = cleaned
        self.pasted = pasted
        self.streamed = streamed
        self.audioSeconds = audioSeconds
        self.timingsMs = timingsMs
    }
}

public struct History {
    public let root: URL

    public init(root: URL = History.defaultRoot) { self.root = root }

    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("dictate/history")
    }

    static let folderFormat: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss-SSS"
        return f
    }()

    /// Creates the folder for one dictation and writes meta.json. Returns the
    /// folder so the caller can put audio.wav in it.
    @discardableResult
    public func save(_ record: DictationRecord) throws -> URL {
        let dir = root.appendingPathComponent(Self.folderFormat.string(from: record.date))
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(record).write(to: dir.appendingPathComponent("meta.json"))
        return dir
    }

    /// Deletes dictations older than `days`. Folder names carry the date, so
    /// nothing has to be opened.
    public func prune(olderThanDays days: Int, now: Date = Date()) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: root.path) else { return }
        let cutoff = now.addingTimeInterval(-Double(days) * 86400)
        for name in names {
            guard let date = Self.folderFormat.date(from: name), date < cutoff else { continue }
            try? fm.removeItem(at: root.appendingPathComponent(name))
        }
    }
}
