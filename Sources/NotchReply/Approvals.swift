import Foundation
import NotchShared
import UserNotifications

/// Posts a system notification when an agent asks for approval, with Approve
/// and Deny actions that answer the same `ask` the panel would. A banner only
/// appears when nobody is looking at that agent's tab, so an open card is not
/// doubled by a notification.
final class ApprovalNotifier: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ApprovalNotifier()

    /// Called after a notification answered an ask, and when one is opened, so
    /// the card can redraw or come forward.
    var onAnswer: ((Agent) -> Void)?
    var onOpen: ((Agent) -> Void)?

    private let categoryID = "app.freebuff.notchreply.approval"
    private var started = false

    /// UserNotifications throws when the process has no app bundle, which is
    /// the case for a bare `.build/debug/NotchReply` run and for snapshots.
    private var canNotify: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundlePath.hasSuffix(".app")
    }

    func start() {
        guard canNotify, !started else { return }
        started = true
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let approve = UNNotificationAction(identifier: "approve", title: "Approve", options: [])
        let deny = UNNotificationAction(identifier: "deny", title: "Deny", options: [])
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: categoryID,
                actions: [approve, deny],
                intentIdentifiers: [],
                options: []
            ),
        ])

        center.requestAuthorization(options: [.alert, .sound]) { granted, error in
            NotchIO.log(
                "notifications granted=\(granted) error=\(error?.localizedDescription ?? "-")"
            )
        }
    }

    func post(ask: Ask, agent: Agent, banner: Bool) {
        guard canNotify, started, banner else { return }
        let content = UNMutableNotificationContent()
        content.title = "\(agent.displayName) needs approval"
        content.body = ask.text
        content.sound = .default
        content.categoryIdentifier = categoryID
        content.threadIdentifier = "notch-\(agent.rawValue)"
        content.userInfo = ["ask": ask.id, "agent": agent.rawValue]

        let request = UNNotificationRequest(
            identifier: "ask-\(agent.rawValue)-\(ask.id)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error { NotchIO.log("notification failed: \(error.localizedDescription)") }
        }
    }

    func postTest() {
        start()
        let content = UNMutableNotificationContent()
        content.title = "Notch Reply"
        content.body = "Notifications work. Approvals will look like this, with Approve and Deny."
        content.sound = .default
        let request = UNNotificationRequest(
            identifier: "test-\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { error in
            if let error {
                NotchIO.log("test notification failed: \(error.localizedDescription)")
            } else {
                NotchIO.log("test notification posted")
            }
        }
    }

    /// `NotchReply --probe-notifications` reports what macOS thinks of this app
    /// and posts one test banner, then exits, so the wiring can be checked
    /// without a GUI.
    func probeAndExit() {
        guard canNotify else {
            print("not-bundled")
            exit(2)
        }
        start()
        UNUserNotificationCenter.current().getNotificationSettings { settings in
            // 0 not determined, 1 denied, 2 authorized, 3 provisional
            print("authorization \(settings.authorizationStatus.rawValue)")
            self.postTest()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { exit(0) }
        }
    }

    // MARK: - UNUserNotificationCenterDelegate

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }

        let info = response.notification.request.content.userInfo
        guard let askID = info["ask"] as? String,
              let raw = info["agent"] as? String,
              let agent = Agent(rawName: raw) else { return }

        // Tapping the banner body brings that tab up; the actions answer it.
        guard response.actionIdentifier == "approve" || response.actionIdentifier == "deny" else {
            DispatchQueue.main.async { self.onOpen?(agent) }
            return
        }
        let answer = response.actionIdentifier == "approve" ? "Approve" : "Deny"

        DispatchQueue.main.async {
            // A banner left over from an older question must not answer a newer
            // one, and must not resurrect a question the panel already cleared.
            guard let ask = NotchIO.readAsk(agent), ask.id == askID else {
                NotchIO.log("notification action for a closed ask \(askID)")
                return
            }
            NotchIO.write(
                Reply(id: askID, text: answer, source: agent),
                to: NotchPaths.replyFile
            )
            try? FileManager.default.removeItem(at: NotchPaths.askFile(agent))
            NotchIO.log("approval \(agent.rawValue) \(askID) via notification: \(answer)")
            self.onAnswer?(agent)
        }
    }
}
