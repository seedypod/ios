import ActivityKit
import BackgroundTasks
import UIKit
import UserNotifications

final class AlertPresenter: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

@MainActor
enum GardenUpdates {
    static let taskID = "com.jonathanng.seedypod.alerts"

    static func enabledKey(_ url: URL) -> String { "alerts.\(url.absoluteString)" }

    static func setEnabled(_ enabled: Bool, unit: URL, defaults: UserDefaults) {
        let key = enabledKey(unit)
        if enabled && !defaults.bool(forKey: key) {
            defaults.removeObject(forKey: "seen.\(unit.absoluteString)")
        }
        defaults.set(enabled, forKey: key)
    }

    /// Remember active identities, including the raise time in case the database is restored.
    static func newAlerts(_ alerts: [CoreAlert], unit: URL, defaults: UserDefaults) -> [CoreAlert] {
        let key = "seen.\(unit.absoluteString)"
        let previous = defaults.stringArray(forKey: key)
        let active = alerts.filter { $0.active && $0.dismissedAt == nil && $0.acknowledgedAt == nil }
        defaults.set(active.map(identity), forKey: key)
        guard let previous else { return [] }
        let seen = Set(previous)
        return active.filter { !seen.contains(identity($0)) }
    }

    private static func identity(_ alert: CoreAlert) -> String { "\(alert.id)-\(alert.raisedAt)" }

    static func schedule() {
        let scheduler = BGTaskScheduler.shared
        scheduler.cancel(taskRequestWithIdentifier: taskID)
        let connection = Connection()
        guard case .unit(let url) = connection.target, UserDefaults.standard.bool(forKey: enabledKey(url)) else { return }
        let request = BGAppRefreshTaskRequest(identifier: taskID)
        request.earliestBeginDate = Date.now.addingTimeInterval(15 * 60)
        try? scheduler.submit(request)
    }

    static func check() async {
        schedule()
        let connection = Connection()
        guard case .unit(let url) = connection.target, let client = connection.api as? CoreClient,
              UserDefaults.standard.bool(forKey: enabledKey(url)),
              let alerts = try? await client.activeAlerts(), !Task.isCancelled else { return }
        await notify(alerts, unit: url)
    }

    static func notify(_ alerts: [CoreAlert], unit: URL) async {
        guard Connection().target == .unit(unit), UserDefaults.standard.bool(forKey: enabledKey(unit)) else { return }
        let fresh = newAlerts(alerts, unit: unit, defaults: .standard)
        guard let first = fresh.first else { return }
        let content = UNMutableNotificationContent()
        content.title = fresh.count == 1 ? first.kind.replacingOccurrences(of: "_", with: " ") : "\(fresh.count) garden alerts"
        content.body = fresh.count == 1 ? first.detail : "Open seedypod to review the new alerts."
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }

    nonisolated static func watering(_ pump: ActuatorState?, enabled: Bool) async {
        let foreground = await MainActor.run { UIApplication.shared.applicationState == .active }
        guard !Task.isCancelled else { return }
        let run = enabled && pump?.on == true ? pump?.since : nil
        let seconds = pump?.remainingS ?? 0
        let end = Date.now.addingTimeInterval(Double(seconds))
        for activity in Activity<WateringAttributes>.activities {
            if activity.attributes.run != run || seconds <= 0 {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        guard let run, seconds > 0, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = WateringAttributes.ContentState(expectedEnd: end)
        let content = ActivityContent(state: state, staleDate: end)
        if let current = Activity<WateringAttributes>.activities.first(where: { $0.attributes.run == run }) {
            if abs(current.content.state.expectedEnd.timeIntervalSince(end)) > 2 { await current.update(content) }
        } else if foreground && !Task.isCancelled {
            _ = try? Activity.request(attributes: WateringAttributes(run: run), content: content)
        }
    }
}
