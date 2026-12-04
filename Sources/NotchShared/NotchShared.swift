import Foundation

/// The two agents the panel can talk to. Each one gets its own ask/say/inbox
/// files, so a question from Claude never overwrites one from Freebuff.
public enum Agent: String, CaseIterable, Codable {
    case freebuff
    case claude

    public var displayName: String {
        switch self {
        case .freebuff: return "Freebuff"
        case .claude: return "Claude"
        }
    }

    public var tag: String {
        switch self {
        case .freebuff: return "FREEBUFF"
        case .claude: return "CLAUDE"
        }
    }

    public init(name: String?) {
        let lowered = (name ?? "").lowercased()
        self = lowered == "claude" ? .claude : .freebuff
    }
}

/// Everything the panel and the agents share lives in one directory as plain
/// JSON files, so either side can be stopped and restarted without a socket.
public enum NotchPaths {
    public static var dir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".notch-reply", isDirectory: true)
    }

    public static func askFile(_ agent: Agent) -> URL {
        dir.appendingPathComponent("ask-\(agent.rawValue).json")
    }

    public static func sayFile(_ agent: Agent) -> URL {
        dir.appendingPathComponent("say-\(agent.rawValue).json")
    }

    /// Messages typed in the panel and waiting for that agent's agent loop.
    public static func inboxFile(_ agent: Agent) -> URL {
        dir.appendingPathComponent("inbox-\(agent.rawValue).json")
    }

    public static var replyFile: URL { dir.appendingPathComponent("reply.json") }
    public static var usageFile: URL { dir.appendingPathComponent("usage.json") }
    public static var logFile: URL { dir.appendingPathComponent("debug.log") }

    public static func ensureDir() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}

/// A question from an agent, rendered in the card.
public struct Ask: Codable, Equatable {
    public var id: String
    public var text: String
    public var options: [String]?
    public var source: Agent
    public var ts: Double

    public init(
        id: String = UUID().uuidString,
        text: String,
        options: [String]? = nil,
        source: Agent = .freebuff,
        ts: Double = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.text = text
        self.options = options
        self.source = source
        self.ts = ts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(String.self, forKey: .id)) ?? UUID().uuidString
        text = (try? container.decode(String.self, forKey: .text)) ?? ""
        options = try? container.decodeIfPresent([String].self, forKey: .options)
        source = Agent(name: try? container.decodeIfPresent(String.self, forKey: .source))
        ts = (try? container.decode(Double.self, forKey: .ts)) ?? Date().timeIntervalSince1970
    }
}

/// The human's answer to an ask, written by the panel.
public struct Reply: Codable, Equatable {
    public var id: String
    public var text: String
    public var source: Agent
    public var ts: Double

    public init(id: String, text: String, source: Agent = .freebuff, ts: Double = Date().timeIntervalSince1970) {
        self.id = id
        self.text = text
        self.source = source
        self.ts = ts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(String.self, forKey: .id)) ?? "compose"
        text = (try? container.decode(String.self, forKey: .text)) ?? ""
        source = Agent(name: try? container.decodeIfPresent(String.self, forKey: .source))
        ts = (try? container.decode(Double.self, forKey: .ts)) ?? Date().timeIntervalSince1970
    }
}

/// A status line from an agent shown above the composer, so the card can act
/// as a read-only feed when there is nothing to answer.
public struct Say: Codable, Equatable {
    public var text: String
    public var source: Agent
    public var ts: Double

    public init(text: String, source: Agent = .freebuff, ts: Double = Date().timeIntervalSince1970) {
        self.text = text
        self.source = source
        self.ts = ts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        text = (try? container.decode(String.self, forKey: .text)) ?? ""
        source = Agent(name: try? container.decodeIfPresent(String.self, forKey: .source))
        ts = (try? container.decode(Double.self, forKey: .ts)) ?? Date().timeIntervalSince1970
    }
}

/// A free-text message typed in the panel, waiting to be picked up by the
/// agent it was addressed to (`notch next --from <agent>`).
public struct PanelMessage: Codable, Equatable {
    public var id: String
    public var text: String
    public var source: Agent
    public var ts: Double

    public init(id: String = UUID().uuidString, text: String, source: Agent, ts: Double = Date().timeIntervalSince1970) {
        self.id = id
        self.text = text
        self.source = source
        self.ts = ts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? container.decode(String.self, forKey: .id)) ?? UUID().uuidString
        text = (try? container.decode(String.self, forKey: .text)) ?? ""
        source = Agent(name: try? container.decodeIfPresent(String.self, forKey: .source))
        ts = (try? container.decode(Double.self, forKey: .ts)) ?? Date().timeIntervalSince1970
    }
}

/// One agent's current quota consumption, as percentages. There is no public
/// API for either product's quota, so the values are pushed in by whoever does
/// know them (`notch usage ...`); the panel never invents numbers.
public struct Usage: Codable, Equatable {
    public var session: Double
    public var week: Double
    public var sessionReset: String?
    public var weekReset: String?
    public var ts: Double

    public init(
        session: Double,
        week: Double,
        sessionReset: String? = nil,
        weekReset: String? = nil,
        ts: Double = Date().timeIntervalSince1970
    ) {
        self.session = session
        self.week = week
        self.sessionReset = sessionReset
        self.weekReset = weekReset
        self.ts = ts
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        session = (try? container.decode(Double.self, forKey: .session)) ?? 0
        week = (try? container.decode(Double.self, forKey: .week)) ?? 0
        sessionReset = try? container.decodeIfPresent(String.self, forKey: .sessionReset)
        weekReset = try? container.decodeIfPresent(String.self, forKey: .weekReset)
        ts = (try? container.decode(Double.self, forKey: .ts)) ?? 0
    }
}

public struct UsageBook: Codable, Equatable {
    public var entries: [String: Usage]

    public init(entries: [String: Usage] = [:]) {
        self.entries = entries
    }

    public func usage(for agent: Agent) -> Usage? { entries[agent.rawValue] }

    public mutating func set(_ usage: Usage?, for agent: Agent) {
        entries[agent.rawValue] = usage
    }
}

public enum NotchIO {
    public static func write<T: Encodable>(_ value: T, to url: URL) {
        ensureDirAt(url)
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    public static func readAsk(_ agent: Agent) -> Ask? {
        guard let data = try? Data(contentsOf: NotchPaths.askFile(agent)) else { return nil }
        return try? JSONDecoder().decode(Ask.self, from: data)
    }

    public static func readReply() -> Reply? {
        guard let data = try? Data(contentsOf: NotchPaths.replyFile) else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: data)
    }

    public static func readSay(_ agent: Agent) -> Say? {
        guard let data = try? Data(contentsOf: NotchPaths.sayFile(agent)) else { return nil }
        return try? JSONDecoder().decode(Say.self, from: data)
    }

    public static func readInbox(_ agent: Agent) -> PanelMessage? {
        guard let data = try? Data(contentsOf: NotchPaths.inboxFile(agent)) else { return nil }
        return try? JSONDecoder().decode(PanelMessage.self, from: data)
    }

    public static func readUsageBook() -> UsageBook {
        guard let data = try? Data(contentsOf: NotchPaths.usageFile) else { return UsageBook() }
        return (try? JSONDecoder().decode(UsageBook.self, from: data)) ?? UsageBook()
    }

    public static func writeUsageBook(_ book: UsageBook) {
        write(book, to: NotchPaths.usageFile)
    }

    /// Append-only trace so the app's behaviour can be checked without a GUI.
    public static func log(_ message: String) {
        NotchPaths.ensureDir()
        let stamp = ISO8601DateFormatter().string(from: Date())
        let line = "\(stamp) \(message)\n"
        guard let data = line.data(using: .utf8) else { return }
        let url = NotchPaths.logFile

        if let handle = try? FileHandle(forWritingTo: url) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: data)
        } else {
            try? data.write(to: url)
        }
    }

    private static func ensureDirAt(_ url: URL) {
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
    }
}
