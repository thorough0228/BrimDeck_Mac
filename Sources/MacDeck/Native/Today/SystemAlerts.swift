import Foundation
import UserNotifications

@MainActor
protocol SystemAlerting: AnyObject {
    func authorize() async throws -> Bool
    func schedule(id: String, at: Date) async throws
    func cancel(ids: [String])
}

@MainActor
final class SystemAlerts: NSObject, SystemAlerting, UNUserNotificationCenterDelegate {
    private nonisolated static let prefix = "app.macdeck.today."
    // UNUserNotificationCenter holds a weak delegate. Keep this separate from the
    // short-lived service instances produced for dashboards and offline previews.
    private static var launchDelegate: SystemAlerts?
    private var openInbox: (() -> Void)?
    private var center: UNUserNotificationCenter?
    // Keep the ID reserved until add() returns, including when cancelled in flight.
    private var adding: [String: Bool] = [:]

    static func install(openInbox: @escaping () -> Void) {
        guard Bundle.main.bundleURL.pathExtension == "app", Bundle.main.bundleIdentifier != nil else { return }
        let delegate = SystemAlerts()
        let service = UNUserNotificationCenter.current()
        delegate.center = service
        delegate.openInbox = openInbox
        launchDelegate = delegate
        service.delegate = delegate
    }

    static func uninstall() {
        launchDelegate?.center?.delegate = nil
        launchDelegate?.openInbox = nil
        launchDelegate = nil
    }

    func authorize() async throws -> Bool {
        try Task.checkCancellation()
        guard let service = Self.launchDelegate?.center else { return false }
        let granted = try await service.requestAuthorization(options: [.alert])
        try Task.checkCancellation()
        guard granted else { return false }
        center = service
        return true
    }

    func schedule(id: String, at: Date) async throws {
        try Task.checkCancellation()
        guard let center, !id.isEmpty else { throw AlertError.unavailable }
        let identifier = Self.prefix + id
        guard adding[identifier] == nil else { throw AlertError.duplicate }
        adding[identifier] = true
        defer { adding[identifier] = nil }
        let settings = await center.notificationSettings()
        guard settings.authorizationStatus == .authorized else { throw AlertError.unavailable }
        guard !Task.isCancelled, adding[identifier] == true else { throw CancellationError() }
        let delay = at.timeIntervalSinceNow
        guard delay.isFinite, delay > 0 else { throw AlertError.expired }
        let content = UNMutableNotificationContent()
        content.title = "MacDeck 提醒"
        content.body = "时间到了，打开「今日」查看。"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
        try await center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
        if Task.isCancelled || adding[identifier] != true {
            center.removePendingNotificationRequests(withIdentifiers: [identifier])
            throw CancellationError()
        }
    }

    func cancel(ids: [String]) {
        guard let center, !ids.isEmpty else { return }
        let identifiers = ids.filter { !$0.isEmpty }.map { Self.prefix + $0 }
        for id in identifiers where adding[id] != nil { adding[id] = false }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    nonisolated static func opensInbox(identifier: String, action: String) -> Bool {
        action == UNNotificationDefaultActionIdentifier && identifier.hasPrefix(prefix) && identifier != prefix
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse) async {
        let request = response.notification.request
        guard request.trigger is UNTimeIntervalNotificationTrigger,
              Self.opensInbox(identifier: request.identifier, action: response.actionIdentifier) else { return }
        await MainActor.run { self.openInbox?() }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter,
        willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        notification.request.identifier.hasPrefix(Self.prefix) ? [.banner, .list] : []
    }

    private enum AlertError: Error { case unavailable, duplicate, expired }
}
