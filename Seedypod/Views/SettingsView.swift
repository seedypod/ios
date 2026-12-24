import SwiftUI
import UserNotifications

/// The unit, the connection and its key, and a way back to the connect screen.
struct SettingsView: View {
    @Environment(Connection.self) private var connection
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    let system: SystemInfo?
    @AppStorage("wateringActivity") private var wateringActivity = false
    @State private var alerts = false
    @State private var denied = false
    @State private var key = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Unit") {
                    row("Name", connection.name ?? "—")
                    switch connection.target {
                    case .unit(let url): row("Address", url.absoluteString)
                    case .demo: row("Address", "Demo on this phone")
                    case nil: EmptyView()
                    }
                    if let hal = system?.system {
                        row("Model", hal.model)
                        if let board = hal.board { row("Board", board) }
                        row("Unit ID", hal.unitId)
                        row("HAL", hal.halVersion)
                    }
                    if let system {
                        row("Core", system.coreVersion)
                        row("Hardware daemon", system.halOnline ? "online" : "offline")
                    }
                }

                if case .unit(let url) = connection.target {
                    Section {
                        Toggle("Garden alerts", isOn: Binding(
                            get: { alerts },
                            set: { setAlerts($0, for: url) }
                        ))
                        if denied, let settings = URL(string: UIApplication.openSettingsURLString) {
                            Link("Allow notifications in iOS Settings", destination: settings)
                        }
                        Toggle("Watering Live Activity for all units", isOn: $wateringActivity)
                    } header: {
                        Text("Local updates")
                    } footer: {
                        Text("The first check is silent. Background checks depend on iOS and local network access. Open the app during watering to start an estimated countdown.")
                    }
                    .task(id: scenePhase) {
                        guard scenePhase == .active else { return }
                        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
                        guard !Task.isCancelled else { return }
                        denied = status == .denied
                        alerts = !denied && UserDefaults.standard.bool(forKey: GardenUpdates.enabledKey(url))
                    }
                }

                if !connection.isDemo {
                    Section {
                        SecureField("API key", text: $key)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .font(Theme.mono(15))
                            .onSubmit { connection.apiKey = key }
                        Button("Save key") { connection.apiKey = key }
                            .disabled(key == connection.apiKey)
                    } header: {
                        Text("API key")
                    } footer: {
                        Text("Only needed when the unit has one set under Settings › API access on its web UI. It's kept in this iPhone's Keychain.")
                    }
                }

                Section {
                    Button(connection.isDemo ? "Leave the demo" : "Connect to another unit", role: .destructive) {
                        dismiss()
                        connection.disconnect()
                        GardenUpdates.schedule()
                        GardenUpdates.watering(nil, unit: nil, observed: .now)
                    }
                }

                Section {
                    Link("seedypod docs", destination: URL(string: "https://seedypod.github.io")!)
                    Link("Source (AGPL-3.0)", destination: URL(string: "https://github.com/seedypod/ios")!)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.app)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { key = connection.apiKey }
        }
    }

    private func setAlerts(_ enabled: Bool, for url: URL) {
        alerts = enabled
        denied = false
        if !enabled {
            GardenUpdates.setEnabled(false, unit: url, defaults: .standard)
            GardenUpdates.schedule()
            return
        }
        Task {
            let center = UNUserNotificationCenter.current()
            let allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) == true
            guard alerts, connection.target == .unit(url) else { return }
            denied = !allowed
            alerts = allowed
            GardenUpdates.setEnabled(allowed, unit: url, defaults: .standard)
            await GardenUpdates.check()
        }
    }

    private func row(_ label: String, _ value: String) -> some View {
        LabeledContent(label) {
            Text(value)
                .font(Theme.mono(13))
                .foregroundStyle(Theme.text2)
                .textSelection(.enabled)
        }
    }
}
