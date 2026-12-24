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
        guard let previous else {
            remember(active, unit: unit, defaults: defaults)
            return []
        }
        let seen = Set(previous)
        return active.filter { !seen.contains(identity($0)) }
    }

    static func remember(_ alerts: [CoreAlert], unit: URL, defaults: UserDefaults) {
        let key = "seen.\(unit.absoluteString)"
        let previous = defaults.stringArray(forKey: key) ?? []
        let ids = alerts.map(identity)
        let current = Set(ids)
        defaults.set(Array((previous.filter { !current.contains($0) } + ids).suffix(max(512, ids.count))), forKey: key)
    }

    private static var submitting = Set<URL>()

    private static func identity(_ alert: CoreAlert) -> String { "\(alert.id)-\(alert.raisedAt)" }

    static func schedule() {
        let scheduler = BGTaskScheduler.shared
        let connection = Connection()
        guard case .unit(let url) = connection.target, UserDefaults.standard.bool(forKey: enabledKey(url)) else {
            scheduler.cancel(taskRequestWithIdentifier: taskID)
            return
        }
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
        guard submitting.insert(unit).inserted else { return }
        defer { submitting.remove(unit) }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard [.authorized, .provisional, .ephemeral].contains(settings.authorizationStatus),
              !Task.isCancelled, Connection().target == .unit(unit), UserDefaults.standard.bool(forKey: enabledKey(unit)) else { return }
        let fresh = newAlerts(alerts, unit: unit, defaults: .standard)
        guard let first = fresh.first else { return }
        let content = UNMutableNotificationContent()
        content.title = fresh.count == 1 ? first.kind.replacingOccurrences(of: "_", with: " ") : "\(fresh.count) garden alerts"
        content.body = fresh.count == 1 ? first.detail : "Open seedypod to review the new alerts."
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        do {
            try await center.add(request)
            remember(fresh, unit: unit, defaults: .standard)
        } catch {
            // The next snapshot retries still-active alerts.
            return
        }
    }

    private static var reconciliation: Task<Void, Never>?

    nonisolated static func expectedEnd(_ pump: ActuatorState?, observed: Date, now: Date) -> Date? {
        guard let pump, pump.on, let seconds = pump.remainingS, seconds > 0 else { return nil }
        let end = observed.addingTimeInterval(Double(seconds))
        return end > now ? end : nil
    }

    static func watering(_ pump: ActuatorState?, unit: URL?, observed: Date) {
        let previous = reconciliation
        previous?.cancel()
        reconciliation = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            await reconcile(pump, unit: unit, observed: observed)
        }
    }

    nonisolated private static func reconcile(_ pump: ActuatorState?, unit: URL?, observed: Date) async {
        let enabled = UserDefaults.standard.bool(forKey: "wateringActivity")
        let end = enabled ? expectedEnd(pump, observed: observed, now: .now) : nil
        let run = unit.flatMap { url in pump.map { "\(url.absoluteString)|\($0.since)" } }
        for activity in Activity<WateringAttributes>.activities {
            guard !Task.isCancelled else { return }
            if activity.attributes.run != run || end == nil {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        guard let unit, await MainActor.run(body: { Connection().target == .unit(unit) }), !Task.isCancelled,
              let run, let end, end > .now, ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let state = WateringAttributes.ContentState(expectedEnd: end)
        let content = ActivityContent(state: state, staleDate: end)
        if let current = Activity<WateringAttributes>.activities.first(where: { $0.attributes.run == run }) {
            if abs(current.content.state.expectedEnd.timeIntervalSince(end)) > 2 { await current.update(content) }
        } else if await MainActor.run(body: { UIApplication.shared.applicationState == .active }), !Task.isCancelled {
            _ = try? Activity.request(attributes: WateringAttributes(run: run), content: content)
        }
    }
}
