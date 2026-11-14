import AppKit
import DuckyKit
import Foundation
import Observation

/// Checks GitHub for a newer Ducky: shortly after launch, then once a day, while the setting is on.
@MainActor
@Observable
final class UpdateModel {
    /// A newer Ducky release on GitHub, if the last check found one.
    private(set) var availableUpdate: AvailableUpdate?
    /// Result of the last check, for Settings › General.
    private(set) var status: String?
    @ObservationIgnored private var task: Task<Void, Never>?

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// `isEnabled` is read before every daily check, so turning the setting off takes effect.
    func start(isEnabled: @escaping @MainActor () -> Bool) {
        task = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            while !Task.isCancelled {
                guard let self else { return }
                if isEnabled() { await self.check() }
                try? await Task.sleep(for: .seconds(24 * 60 * 60))
            }
        }
    }

    func check() async {
        do {
            availableUpdate = try await UpdateChecker.check(current: currentVersion)
            let time = Date().formatted(date: .omitted, time: .shortened)
            status = availableUpdate.map { "Ducky \($0.version) is available." }
                ?? "Ducky \(currentVersion) is up to date (checked \(time))."
        } catch {
            status = "Couldn't check for updates. Try again later."
        }
    }

    func openDownloadPage() {
        NSWorkspace.shared.open(availableUpdate?.pageURL ?? UpdateChecker.releasesPage)
    }
}
