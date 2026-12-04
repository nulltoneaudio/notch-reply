import Foundation
import NotchShared
import SQLite3

/// Claude's real quota and the route actually serving it.
///
/// Claude Code's own `/usage` screen is fed by `api.anthropic.com/api/oauth/usage`
/// with the OAuth token Claude Code keeps in the login keychain, so the panel
/// asks the same endpoint instead of guessing. OmniRoute sits in front of Claude
/// here (`ANTHROPIC_BASE_URL`), and it is the only thing that knows when a
/// request fell back to another provider, so the model line comes from its
/// request history.
enum ClaudeQuota {
    struct Quota: Equatable {
        var session: Double
        var week: Double
        var sessionReset: String?
        var weekReset: String?
    }

    struct Route: Equatable {
        var model: String
        var provider: String
    }

    /// Claude Code's credential item. Reading it raises a keychain dialog the
    /// first time a given build asks, so the token is cached until shortly
    /// before it expires: rebuilding the app (which changes its ad-hoc
    /// signature, and with it the keychain identity macOS checks) no longer
    /// means another dialog on every launch.
    private static let credentialService = "Claude Code-credentials"
    private static let usageURL = URL(string: "https://api.anthropic.com/api/oauth/usage")!
    private static let omnirouteDatabase = ("~/.omniroute/storage.sqlite" as NSString).expandingTildeInPath

    // MARK: quota

    static func fetchQuota(completion: @escaping (Quota?) -> Void) {
        DispatchQueue.global(qos: .utility).async {
            guard let token = accessToken() else {
                NotchIO.log("claude usage: no credential in the keychain")
                completion(nil)
                return
            }
            var request = URLRequest(url: usageURL, timeoutInterval: 15)
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            request.setValue("oauth-2025-04-20", forHTTPHeaderField: "anthropic-beta")
            request.setValue("claude-code/2.0", forHTTPHeaderField: "User-Agent")
            URLSession.shared.dataTask(with: request) { data, response, error in
                let quota = data.flatMap(parseQuota)
                if quota == nil {
                    let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                    NotchIO.log(
                        "claude usage: no data status=\(status) err=\(error?.localizedDescription ?? "-")"
                    )
                }
                completion(quota)
            }.resume()
        }
    }

    private struct CachedToken: Codable {
        var token: String
        /// Unix seconds. Claude Code stores milliseconds, converted on write.
        var expiresAt: Double
    }

    private static var tokenCacheFile: URL {
        NotchPaths.dir.appendingPathComponent("claude-token.json")
    }

    private static func cachedToken() -> String? {
        guard let data = try? Data(contentsOf: tokenCacheFile),
              let cached = try? JSONDecoder().decode(CachedToken.self, from: data),
              !cached.token.isEmpty else { return nil }
        // Five minutes of slack, so a request never goes out with a token that
        // expires while it is in flight.
        guard cached.expiresAt > Date().timeIntervalSince1970 + 300 else { return nil }
        return cached.token
    }

    private static func storeToken(_ token: String, expiresAt: Double) {
        NotchPaths.ensureDir()
        let value = CachedToken(token: token, expiresAt: expiresAt)
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: tokenCacheFile, options: .atomic)
        try? FileManager.default.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: tokenCacheFile.path
        )
    }

    private static func accessToken() -> String? {
        if let cached = cachedToken() { return cached }

        NotchIO.log("claude usage: reading the credential from the keychain")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/security")
        process.arguments = ["find-generic-password", "-s", credentialService, "-w"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0,
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let oauth = object["claudeAiOauth"] as? [String: Any],
              let token = oauth["accessToken"] as? String,
              !token.isEmpty else {
            return nil
        }

        let milliseconds = (oauth["expiresAt"] as? NSNumber)?.doubleValue ?? 0
        let expiresAt = milliseconds > 0
            ? milliseconds / 1000
            : Date().timeIntervalSince1970 + 3600
        storeToken(token, expiresAt: expiresAt)
        return token
    }

    private static func parseQuota(_ data: Data) -> Quota? {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        guard let session = percent(object["five_hour"] as? [String: Any]),
              let week = percent(object["seven_day"] as? [String: Any]) else {
            return nil
        }
        return Quota(
            session: session,
            week: week,
            sessionReset: resetLabel((object["five_hour"] as? [String: Any])?["resets_at"] as? String),
            weekReset: resetLabel((object["seven_day"] as? [String: Any])?["resets_at"] as? String)
        )
    }

    /// `utilization` is the rounded number the UI shows; the precise variant
    /// keeps small values from sitting on 0%.
    private static func percent(_ window: [String: Any]?) -> Double? {
        guard let window else { return nil }
        if let precise = (window["utilization_precise"] as? NSNumber)?.doubleValue { return precise }
        return (window["utilization"] as? NSNumber)?.doubleValue
    }

    private static let isoFractional: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter
    }()

    private static let iso: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    /// The bars show when the window resets the way the CLI does: "2h 10m",
    /// "4d 3h".
    private static func resetLabel(_ raw: String?) -> String? {
        guard let raw, let date = isoFractional.date(from: raw) ?? iso.date(from: raw) else { return nil }
        let seconds = date.timeIntervalSinceNow
        guard seconds > 0 else { return "now" }
        let minutes = Int(seconds / 60)
        let days = minutes / (60 * 24)
        let hours = (minutes % (60 * 24)) / 60
        if days > 0 { return "\(days)d \(hours)h" }
        if hours > 0 { return "\(hours)h \(minutes % 60)m" }
        return "\(max(minutes, 1))m"
    }

    // MARK: route

    /// The provider and model behind the most recent request OmniRoute served.
    /// When the subscription window is exhausted OmniRoute answers from another
    /// provider, and this is where that shows up.
    static func readRoute() -> Route? {
        var handle: OpaquePointer?
        guard sqlite3_open_v2(omnirouteDatabase, &handle, SQLITE_OPEN_READONLY, nil) == SQLITE_OK,
              let database = handle else {
            sqlite3_close(handle)
            return nil
        }
        defer { sqlite3_close(database) }

        var statement: OpaquePointer?
        let sql = "select provider, model_str from session_model_history order by used_at desc limit 1"
        guard sqlite3_prepare_v2(database, sql, -1, &statement, nil) == SQLITE_OK,
              let query = statement else {
            return nil
        }
        defer { sqlite3_finalize(query) }
        guard sqlite3_step(query) == SQLITE_ROW,
              let providerText = sqlite3_column_text(query, 0),
              let modelText = sqlite3_column_text(query, 1) else {
            return nil
        }

        let provider = String(cString: providerText)
        var model = String(cString: modelText)
        // OmniRoute stores "claude/claude-sonnet-5"; the prefix just repeats the
        // provider.
        if model.hasPrefix(provider + "/") { model.removeFirst(provider.count + 1) }
        guard !model.isEmpty else { return nil }
        return Route(model: model, provider: provider)
    }
}
