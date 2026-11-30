import AppKit
import UserNotifications

@MainActor
final class HubTodoReminders: NSObject, UNUserNotificationCenterDelegate {
    private static let prefix = "filedock.todo."
    private let center = UNUserNotificationCenter.current()
    private var desired: [UUID: HubTodoReminder] = [:]
    private var requested = false
    private var syncTask: Task<Void, Never>?
    var isSynchronizing: Bool { syncTask != nil }
    var openTask: ((UUID) -> Void)?
    var onFailure: (() -> Void)?

    func start() { center.delegate = self }

    static func authorize() async throws -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        if settings.authorizationStatus == .notDetermined {
            return try await center.requestAuthorization(options: [.alert, .sound])
        }
        return allowsReminders(settings.authorizationStatus)
    }

    static func validationMessage(for deadline: HubTodoDeadline?, lead: Int?) async -> String? {
        guard let lead else { return nil }
        let calendar = HubTodoDeadline.localCalendar
        guard let components = deadline?.reminderComponents(before: lead, in: calendar),
              let fire = calendar.date(from: components), fire > Date() else {
            return L("提醒时间必须晚于现在。")
        }
        do {
            return try await authorize() ? nil : L("请在系统设置 → 通知中允许 FileDock，然后再保存提醒。")
        } catch {
            return L("暂时无法设置待办提醒，请稍后重试。")
        }
    }

    private static func allowsReminders(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional
    }

    func synchronize(_ plan: [UUID: HubTodoReminder]) {
        desired = plan
        requested = true
        guard syncTask == nil else { return }
        syncTask = Task { [weak self] in
            guard let self else { return }
            while self.requested {
                self.requested = false
                await self.reconcile(self.desired)
            }
            self.syncTask = nil
        }
    }

    private func reconcile(_ plan: [UUID: HubTodoReminder]) async {
        let pending = await center.pendingNotificationRequests()
        guard !requested else { return }
        let owned = pending.filter { $0.identifier.hasPrefix(Self.prefix) }
        let desired = Dictionary(uniqueKeysWithValues: plan.map { (Self.prefix + $0.key.uuidString, $0.value) })
        let obsolete = owned.filter { desired[$0.identifier] == nil }
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsolete.map(\.identifier)) }
        guard !desired.isEmpty else { return }
        let settings = await center.notificationSettings()
        guard !requested else { return }
        guard Self.allowsReminders(settings.authorizationStatus) else {
            onFailure?()
            return
        }

        let existing = Dictionary(uniqueKeysWithValues: owned.map { ($0.identifier, $0) })
        var failed = false
        for (identifier, reminder) in desired {
            guard !requested else { return }
            let body = L("待办提醒")
            if let current = existing[identifier], let trigger = current.trigger as? UNCalendarNotificationTrigger,
               current.content.title == reminder.title, current.content.body == body,
               trigger.dateComponents == reminder.components { continue }
            let trigger = UNCalendarNotificationTrigger(dateMatching: reminder.components, repeats: false)
            guard let fire = trigger.nextTriggerDate(), fire > Date() else {
                center.removePendingNotificationRequests(withIdentifiers: [identifier])
                continue
            }
            let content = UNMutableNotificationContent()
            content.title = reminder.title
            content.body = body
            content.sound = .default
            // Replace in place so an edited task cannot leave an extra alert.
            do { try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger)) }
            catch {
                center.removePendingNotificationRequests(withIdentifiers: [identifier])
                failed = true
            }
        }
        if failed && !requested { onFailure?() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
                                            didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        await openReminder(response.notification.request.identifier)
    }

    private func openReminder(_ identifier: String) {
        guard identifier.hasPrefix(Self.prefix),
              let id = UUID(uuidString: String(identifier.dropFirst(Self.prefix.count))) else { return }
        openTask?(id)
    }
}
