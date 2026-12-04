import Foundation
import NotchShared

func usageText() -> String {
    """
    usage:
      notch ask "<question>" [--options "Yes,No"] [--approve] [--timeout 300] [--from <agent>]
      notch say "<status line>" [--from <agent>]
      notch next [--from <agent>] [--wait 300]
      notch usage [--from <agent>] [--session N] [--week N]
                  [--session-reset "2h 10m"] [--week-reset "4d"] [--clear]
      notch status [--from <agent>]
      notch dismiss [--from <agent>]

    agents: freebuff, claude, copilot, codex, gemini, cursor, opencode, terminal
            (default: freebuff; terminal is a plain shell)
    """
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

/// Flags are consumed anywhere in the argument list; everything else is text.
struct Parsed {
    var words: [String] = []
    var flags: [String: String] = [:]

    func int(_ name: String) -> Double? {
        flags[name].flatMap(Double.init)
    }
}

func parse(_ args: [String], valued: Set<String>, switches: Set<String> = []) -> Parsed {
    var parsed = Parsed()
    var index = 0
    while index < args.count {
        let arg = args[index]
        if arg.hasPrefix("--") {
            let name = String(arg.dropFirst(2))
            if switches.contains(name) {
                parsed.flags[name] = ""
                index += 1
                continue
            }
            guard valued.contains(name) else { fail("unknown flag --\(name)\n\n" + usageText()) }
            guard index + 1 < args.count else { fail("--\(name) needs a value") }
            parsed.flags[name] = args[index + 1]
            index += 2
            continue
        }
        parsed.words.append(arg)
        index += 1
    }
    return parsed
}

func agent(_ parsed: Parsed) -> Agent {
    guard let raw = parsed.flags["from"] else { return .freebuff }
    guard let found = Agent(rawName: raw) else {
        fail("unknown agent '\(raw)' — use one of: " + Agent.allCases.map(\.rawValue).joined(separator: ", "))
    }
    return found
}

func text(_ parsed: Parsed) -> String {
    parsed.words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usageText()) }
let rest = Array(args.dropFirst())

switch command {
case "ask":
    let parsed = parse(rest, valued: ["options", "timeout", "from"], switches: ["approve"])
    let question = text(parsed)
    guard !question.isEmpty else { fail("ask needs a question") }

    let source = agent(parsed)
    var options = parsed.flags["options"]?
        .split(separator: ",")
        .map { $0.trimmingCharacters(in: .whitespaces) }
        .filter { !$0.isEmpty }
    // --approve is sugar for the two buttons the panel would show anyway.
    if parsed.flags["approve"] != nil, options?.isEmpty != false {
        options = ["Approve", "Deny"]
    }
    let timeout = parsed.int("timeout") ?? 300

    NotchPaths.ensureDir()
    let ask = Ask(text: question, options: options, source: source)
    NotchIO.write(ask, to: NotchPaths.askFile(source))
    NotchIO.log("cli ask \(source.rawValue) \(ask.id)")

    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if let reply = NotchIO.readReply(), reply.id == ask.id {
            print(reply.text)
            exit(0)
        }
        usleep(200_000)
    }

    FileHandle.standardError.write(Data("no reply within \(Int(timeout))s\n".utf8))
    try? FileManager.default.removeItem(at: NotchPaths.askFile(source))
    exit(1)

case "say":
    let parsed = parse(rest, valued: ["from"])
    let line = text(parsed)
    guard !line.isEmpty else { fail("say needs a message") }
    let source = agent(parsed)
    NotchPaths.ensureDir()
    NotchIO.write(Say(text: line, source: source), to: NotchPaths.sayFile(source))
    NotchIO.log("cli say \(source.rawValue)")
    print("said")

case "next":
    // The other direction: text typed in the panel, addressed to this agent.
    let parsed = parse(rest, valued: ["from", "wait"])
    let source = agent(parsed)
    let wait = parsed.int("wait") ?? 0
    let deadline = Date().addingTimeInterval(wait)

    while true {
        if let message = NotchIO.readInbox(source) {
            try? FileManager.default.removeItem(at: NotchPaths.inboxFile(source))
            NotchIO.log("cli next \(source.rawValue) delivered \(message.id)")
            print(message.text)
            exit(0)
        }
        if Date() >= deadline { break }
        usleep(250_000)
    }
    FileHandle.standardError.write(Data("no message for \(source.rawValue)\n".utf8))
    exit(1)

case "usage":
    let parsed = parse(
        rest,
        valued: ["from", "session", "week", "session-reset", "week-reset"],
        switches: ["clear"]
    )
    let source = agent(parsed)
    var book = NotchIO.readUsageBook()

    if parsed.flags["clear"] != nil {
        guard parsed.flags["from"] != nil else { fail("--clear needs --from") }
        book.set(nil, for: source)
        NotchIO.writeUsageBook(book)
        print("cleared \(source.rawValue)")
        exit(0)
    }

    let session = parsed.int("session")
    let week = parsed.int("week")
    if session != nil || week != nil {
        guard parsed.flags["from"] != nil else { fail("usage needs --from when setting values") }
        let previous = book.usage(for: source)
        book.set(
            Usage(
                session: min(max(session ?? previous?.session ?? 0, 0), 100),
                week: min(max(week ?? previous?.week ?? 0, 0), 100),
                sessionReset: parsed.flags["session-reset"] ?? previous?.sessionReset,
                weekReset: parsed.flags["week-reset"] ?? previous?.weekReset
            ),
            for: source
        )
        NotchIO.writeUsageBook(book)
    }

    if let entry = book.usage(for: source) {
        let sessionLabel = entry.sessionReset.map { " (resets \($0))" } ?? ""
        let weekLabel = entry.weekReset.map { " (resets \($0))" } ?? ""
        print("\(source.rawValue) session: \(Int(entry.session.rounded()))%\(sessionLabel)")
        print("\(source.rawValue) week: \(Int(entry.week.rounded()))%\(weekLabel)")
    } else {
        print("no usage recorded for \(source.rawValue)")
    }

case "status":
    let parsed = parse(rest, valued: ["from"])
    let source = agent(parsed)
    if let say = NotchIO.readSay(source) {
        print("last message: \(say.text)")
    }
    if let ask = NotchIO.readAsk(source) {
        print("open question (\(ask.id)): \(ask.text)")
    } else {
        print("no open question")
    }
    if let message = NotchIO.readInbox(source) {
        print("queued for agent (\(message.id)): \(message.text)")
    }
    if let reply = NotchIO.readReply() {
        print("last reply (\(reply.source.rawValue) \(reply.id)): \(reply.text)")
    }

case "dismiss":
    let parsed = parse(rest, valued: ["from"])
    let source = agent(parsed)
    try? FileManager.default.removeItem(at: NotchPaths.askFile(source))
    print("dismissed \(source.rawValue)")

case "-h", "--help", "help":
    print(usageText())

default:
    fail("unknown command '\(command)'\n\n" + usageText())
}
