import AppKit
import StarfenKit
import UserNotifications

/// What Starfen tells through the system's notifications, and what the user answers right there.
@MainActor final class Notices: NSObject, UNUserNotificationCenterDelegate {
    private let model: AppModel
    /// The needs that were told and still wait, to take them back when they are answered elsewhere.
    private var open: Set<String> = []
    private var categories: Set<UNNotificationCategory> = []

    init(model: AppModel) {
        self.model = model
    }

    /// Notifications belong to an app with a name of its own: the bare program has none.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    func start() {
        guard let center else { return }
        center.delegate = self
        let name = model.world.personal.name
        categories = [
            UNNotificationCategory(identifier: "approval", actions: [
                UNNotificationAction(identifier: "deny", title: "Deny"),
                UNNotificationAction(identifier: "allow", title: "Allow", options: [.authenticationRequired]),
            ], intentIdentifiers: []),
            UNNotificationCategory(identifier: "said", actions: [
                UNTextInputNotificationAction(identifier: "answer", title: "Answer \(name)…", options: [], textInputButtonTitle: "Send", textInputPlaceholder: "Answer \(name)…"),
            ], intentIdentifiers: []),
            UNNotificationCategory(identifier: "done", actions: [
                UNNotificationAction(identifier: "open", title: "Open", options: [.foreground]),
            ], intentIdentifiers: []),
        ]
        center.setNotificationCategories(categories)
    }

    func tell(_ notice: Notice) {
        guard let center else { return }
        let content = UNMutableNotificationContent()
        content.title = notice.title
        content.body = notice.body
        content.threadIdentifier = notice.work ?? "personal"
        content.userInfo = ["work": notice.work ?? "", "need": notice.id]
        switch notice.kind {
        case .approval:
            content.categoryIdentifier = "approval"
            content.interruptionLevel = .timeSensitive
            content.sound = .default
            open.insert(notice.id)
        case .question(let question):
            content.categoryIdentifier = category(for: question)
            content.userInfo["options"] = question.options.map(\.title)
            content.interruptionLevel = .timeSensitive
            content.sound = .default
            open.insert(notice.id)
        case .there:
            content.categoryIdentifier = "done"
            content.interruptionLevel = .timeSensitive
            content.sound = .default
            open.insert(notice.id)
        case .done:
            content.categoryIdentifier = "done"
        case .said:
            content.categoryIdentifier = "said"
            content.sound = .default
        }
        let request = UNNotificationRequest(identifier: notice.id, content: content, trigger: nil)
        Task {
            // Asked when there is first something to tell, so that the user sees what for.
            guard (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) == true else { return }
            try? await center.add(request)
        }
    }

    /// Takes back what was told about needs that don't wait any more.
    func settle(_ world: World) {
        guard let center, !open.isEmpty else { return }
        let waiting = Set(world.waiting.compactMap { $0.state.need?.id })
        let gone = open.subtracting(waiting)
        guard !gone.isEmpty else { return }
        open.subtract(gone)
        center.removeDeliveredNotifications(withIdentifiers: Array(gone))
    }

    /// A question's own answers as buttons, with a field for any other answer.
    private func category(for question: Question) -> String {
        // A button is one answer. Several are chosen where the question is.
        let titles = question.several ? [] : question.options.prefix(3).map(\.title)
        let id = "question." + titles.joined(separator: "|")
        if !categories.contains(where: { $0.identifier == id }) {
            var actions: [UNNotificationAction] = titles.enumerated().map { index, title in
                UNNotificationAction(identifier: "option.\(index)", title: title)
            }
            actions.append(UNTextInputNotificationAction(identifier: "other", title: "Something else…", options: [], textInputButtonTitle: "Send", textInputPlaceholder: "Tell it another way…"))
            categories.insert(UNNotificationCategory(identifier: id, actions: actions, intentIdentifiers: []))
            center?.setNotificationCategories(categories)
        }
        return id
    }

    // The window and the Island already show it while the app is in front: it only goes to the list.
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        await NSApp.isActive ? [.list] : [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        let work = info["work"] as? String ?? ""
        let need = info["need"] as? String ?? ""
        let options = info["options"] as? [String] ?? []
        let action = response.actionIdentifier
        let typed = (response as? UNTextInputNotificationResponse)?.userText.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        await MainActor.run { answer(action, work: work, need: need, options: options, typed: typed) }
    }

    private func answer(_ action: String, work: String, need: String, options: [String], typed: String) {
        open.remove(need)
        switch action {
        case "allow":
            model.perform(.allow(work: work, need: need, always: false))
        case "deny":
            model.perform(.deny(work: work, need: need))
        case "answer":
            if !typed.isEmpty { model.perform(.tell(typed)) }
        case "other":
            if !typed.isEmpty { model.perform(.answer(work: work, question: need, text: typed)) }
        case let option where option.hasPrefix("option."):
            guard let index = Int(option.dropFirst("option.".count)), options.indices.contains(index) else { return }
            model.perform(.answer(work: work, question: need, text: options[index]))
        case UNNotificationDismissActionIdentifier:
            break
        default:
            // The notification itself, or "Open": the window comes forward on what it was about.
            model.overlay = nil
            if work.isEmpty {
                model.openTalk()
            } else {
                model.open(work)
            }
            AppDelegate.shared?.showMain()
        }
    }
}
