import Foundation
import Observation
import ServiceManagement

/// Launch at login via SMAppService.mainApp. The toggle reflects the real system status
/// (which the user can change in System Settings), not a stored flag.
@MainActor
@Observable
final class LaunchAtLogin {
    private(set) var status: SMAppService.Status = .notRegistered
    private(set) var lastError: String?

    init() {
        refresh()
    }

    func refresh() {
        status = SMAppService.mainApp.status
    }

    /// On when registered, including "registered but waiting for the user's approval".
    var isOn: Bool {
        status == .enabled || status == .requiresApproval
    }

    var needsApproval: Bool { status == .requiresApproval }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            lastError = nil
        } catch {
            lastError = error.localizedDescription
        }
        refresh()
    }

    func openLoginItemsSettings() {
        SMAppService.openSystemSettingsLoginItems()
    }

    var statusDescription: String {
        switch status {
        case .enabled: "Ducky opens when you log in."
        case .requiresApproval: "Allow Ducky in System Settings › General › Login Items."
        case .notRegistered: "Ducky doesn't open at login."
        case .notFound: "Launch at login isn't available for this copy of the app."
        @unknown default: "Unknown status."
        }
    }
}
