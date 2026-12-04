import Foundation
import NotchShared

func usage() -> String {
    """
    usage:
      notch ask "<question>" [--options "Yes,No"] [--timeout 300]
      notch say "<status line>"
      notch status
      notch dismiss
    """
}

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(2)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else { fail(usage()) }

switch command {
case "ask":
    var parts: [String] = []
    var options: [String]?
    var timeout: TimeInterval = 300
    var index = 1

    while index < args.count {
        let arg = args[index]
        switch arg {
        case "--options":
            guard index + 1 < args.count else { fail("--options needs a value") }
            options = args[index + 1]
                .split(separator: ",")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            index += 2
        case "--timeout":
            guard index + 1 < args.count, let value = Double(args[index + 1]) else {
                fail("--timeout needs a number")
            }
            timeout = value
            index += 2
        default:
            parts.append(arg)
            index += 1
        }
    }

    let text = parts.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { fail("ask needs a question") }

    NotchPaths.ensureDir()
    let ask = Ask(text: text, options: options)
    NotchIO.write(ask, to: NotchPaths.askFile)
    NotchIO.log("cli ask \(ask.id)")

    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if let reply = NotchIO.readReply(), reply.id == ask.id {
            print(reply.text)
            exit(0)
        }
        usleep(200_000)
    }

    FileHandle.standardError.write(Data("no reply within \(Int(timeout))s\n".utf8))
    try? FileManager.default.removeItem(at: NotchPaths.askFile)
    exit(1)

case "say":
    let text = args.dropFirst().joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
    guard !text.isEmpty else { fail("say needs a message") }
    NotchPaths.ensureDir()
    NotchIO.write(Say(text: text), to: NotchPaths.sayFile)
    NotchIO.log("cli say")
    print("said")

case "status":
    if let say = NotchIO.readSay() {
        print("last message: \(say.text)")
    }
    if let ask = NotchIO.readAsk() {
        print("open question (\(ask.id)): \(ask.text)")
    } else {
        print("no open question")
    }
    if let reply = NotchIO.readReply() {
        print("last reply (\(reply.id)): \(reply.text)")
    }

case "dismiss":
    try? FileManager.default.removeItem(at: NotchPaths.askFile)
    print("dismissed")

case "-h", "--help", "help":
    print(usage())

default:
    fail("unknown command '\(command)'\n\n" + usage())
}
