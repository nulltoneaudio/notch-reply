import Foundation

/// Everything the panel and the agent share lives in one directory as plain
/// JSON files, so either side can be stopped and restarted without a socket.
public enum NotchPaths {
    public static var dir: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".notch-reply", isDirectory: true)
    }

    public static var askFile: URL { dir.appendingPathComponent("ask.json") }
    public static var replyFile: URL { dir.appendingPathComponent("reply.json") }
    public static var sayFile: URL { dir.appendingPathComponent("say.json") }
    public static var logFile: URL { dir.appendingPathComponent("debug.log") }

    public static func ensureDir() {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
}

/// A question from the agent, rendered in the card.
public struct Ask: Codable, Equatable {
    public var id: String
    public var text: String
    public var options: [String]?
    public var ts: Double

    public init(
        id: String = UUID().uuidString,
        text: String,
        options: [String]? = nil,
        ts: Double = Date().timeIntervalSince1970
    ) {
        self.id = id
        self.text = text
        self.options = options
        self.ts = ts
    }
}

/// The human's answer, written by the panel.
public struct Reply: Codable, Equatable {
    public var id: String
    public var text: String
    public var ts: Double

    public init(id: String, text: String, ts: Double = Date().timeIntervalSince1970) {
        self.id = id
        self.text = text
        self.ts = ts
    }
}

/// A status line from the agent shown above the composer, so the card can act
/// as a read-only feed when there is nothing to answer.
public struct Say: Codable, Equatable {
    public var text: String
    public var ts: Double

    public init(text: String, ts: Double = Date().timeIntervalSince1970) {
        self.text = text
        self.ts = ts
    }
}

public enum NotchIO {
    public static func write<T: Encodable>(_ value: T, to url: URL) {
        ensureDirAt(url)
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url, options: .atomic)
    }

    public static func readAsk() -> Ask? {
        guard let data = try? Data(contentsOf: NotchPaths.askFile) else { return nil }
        return try? JSONDecoder().decode(Ask.self, from: data)
    }

    public static func readReply() -> Reply? {
        guard let data = try? Data(contentsOf: NotchPaths.replyFile) else { return nil }
        return try? JSONDecoder().decode(Reply.self, from: data)
    }

    public static func readSay() -> Say? {
        guard let data = try? Data(contentsOf: NotchPaths.sayFile) else { return nil }
        return try? JSONDecoder().decode(Say.self, from: data)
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
