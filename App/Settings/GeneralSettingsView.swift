import AppKit
import DuckyKit
import SwiftUI

/// Settings › General: launch at login and alert-sound behaviour.
struct GeneralSettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            Section {
                Toggle("Launch at login", isOn: Binding(
                    get: { model.launchAtLogin.isOn },
                    set: { model.launchAtLogin.setEnabled($0) }
                ))
                LabeledContent("Status") {
                    Text(model.launchAtLogin.statusDescription)
                        .foregroundStyle(.secondary)
                }
                if model.launchAtLogin.needsApproval {
                    Button("Open Login Items Settings…") {
                        model.launchAtLogin.openLoginItemsSettings()
                    }
                }
                if let error = model.launchAtLogin.lastError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }
            }

            Section {
                Toggle("Alert sounds follow output", isOn: Binding(
                    get: { model.store.settings.alertSoundsFollowOutput },
                    set: { model.store.setAlertSoundsFollowOutput($0) }
                ))
            } footer: {
                Text("When you pick an output in the menu, system alerts and sound effects move to it too.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Show which browser tab is playing or using the mic", isOn: Binding(
                    get: { model.store.settings.showBrowserTabs },
                    set: { model.setShowBrowserTabs($0) }
                ))
                LabeledContent("Accessibility") {
                    if model.browserTabs.isTrusted {
                        Label("Allowed", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(.green)
                    } else {
                        Button("Allow…") { model.requestAccessibility() }
                    }
                }
            } header: {
                Text("Browser tabs")
            } footer: {
                Text("Brave, Chrome, Edge and Arc play every tab through one process, so macOS only knows the browser is playing. With Accessibility allowed, Ducky reads the browser's tab strip (read-only) to name the tab. Nothing is sent anywhere.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                Toggle("Check for updates automatically", isOn: Binding(
                    get: { model.store.settings.checkForUpdates },
                    set: { model.store.setCheckForUpdates($0) }
                ))
                LabeledContent("Status") {
                    HStack {
                        Text(model.updates.status ?? "Ducky \(model.updates.currentVersion)")
                            .foregroundStyle(.secondary)
                        if model.updates.availableUpdate != nil {
                            Button("Download") { model.updates.openDownloadPage() }
                        } else {
                            Button("Check Now") { Task { await model.updates.check() } }
                        }
                    }
                }
            } header: {
                Text("Updates")
            } footer: {
                Text("Once a day Ducky asks GitHub whether a newer version exists. Nothing about you or your Mac is sent.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section {
                LabeledContent("Settings file") {
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([model.store.fileURL])
                    }
                    .disabled(!FileManager.default.fileExists(atPath: model.store.fileURL.path(percentEncoded: false)))
                }
                LabeledContent("Version") {
                    Text(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .onAppear {
            model.launchAtLogin.refresh()
            model.browserTabs.refreshTrust()
        }
        // The user may approve or remove the login item in System Settings while we're open.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            model.launchAtLogin.refresh()
            model.browserTabs.refreshTrust()
        }
    }
}
