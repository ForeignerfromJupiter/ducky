import AppKit
import DuckyKit
import Foundation
import Observation
import os

/// Checks GitHub for a newer Ducky (shortly after launch, then once a day; sooner after a failed check) and, where this copy
/// can update itself, downloads, verifies and installs it, then reopens Ducky.
///
/// Automatic installs wait for a quiet moment (no call, popover closed). A copy that can't
/// verify or replace itself (ad-hoc or Apple Development build, translocated, folder not
/// writable) only offers the download page.
@MainActor
@Observable
final class UpdateModel {
    enum Phase: Equatable {
        case idle
        case downloading
        /// Downloaded and verified; installs at the next quiet moment.
        case ready
        case installing
        case failed(String)
    }

    /// A newer Ducky release on GitHub, if the last check found one.
    private(set) var availableUpdate: AvailableUpdate?
    private(set) var phase = Phase.idle
    /// Result of the last check, for Settings › General.
    private(set) var status: String?
    /// Set on the first launch after Ducky updated itself, until the popover has shown it.
    private(set) var justUpdatedTo: String?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var prepared: PreparedUpdate?
    @ObservationIgnored private let identity = SigningIdentity.current()
    @ObservationIgnored private let log = Logger(subsystem: "com.ashik.audiorouter", category: "updates")
    private static let updatedFromKey = "updatedFromVersion"

    init() {
        let defaults = UserDefaults.standard
        if let from = defaults.string(forKey: Self.updatedFromKey) {
            defaults.removeObject(forKey: Self.updatedFromKey)
            if from != currentVersion { justUpdatedTo = currentVersion }
        }
    }

    var currentVersion: String {
        #if DEBUG
        if let pretend = Self.debugPretendVersion { return pretend }
        #endif
        return Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    #if DEBUG
    /// `--debug-update-from <version>`: act as that version and allow updating a Development-signed
    /// copy, to test the whole update path from a Debug build.
    static let debugPretendVersion: String? = {
        let args = CommandLine.arguments
        guard let i = args.firstIndex(of: "--debug-update-from"), i + 1 < args.count else { return nil }
        return args[i + 1]
    }()
    #endif

    #if DEBUG
    /// Sample data for the menu: an update that could be installed. Nothing is downloaded.
    @ObservationIgnored private var isShowingPreview = false
    func showPreview(version: String) {
        let page = URL(string: "https://github.com/ForeignerfromJupiter/ducky/releases")!
        availableUpdate = AvailableUpdate(version: version, pageURL: page, downloadURL: page, checksumURL: page)
        isShowingPreview = true
    }
    #endif

    /// Whether this copy can install updates itself; otherwise updates open the download page.
    var canUpdateInPlace: Bool {
        #if DEBUG
        if isShowingPreview { return true }
        #endif
        guard identity.teamID != nil, UpdateInstaller.canReplace(Bundle.main.bundleURL) else { return false }
        #if DEBUG
        if Self.debugPretendVersion != nil { return true }
        #endif
        // An Apple Development build (the developer's own) would lose its macOS permissions when
        // replaced by a Developer ID release, so it isn't updated in place.
        return identity.isDeveloperID
    }

    /// Runs the daily check. Closures are read every time, so setting changes take effect.
    /// `isQuiet`: no call on and the popover closed, so an automatic relaunch interrupts nothing.
    func start(isEnabled: @escaping @MainActor () -> Bool,
               installAutomatically: @escaping @MainActor () -> Bool,
               isQuiet: @escaping @MainActor () -> Bool) {
        task = Task { [weak self] in
            var delay: Duration = .seconds(15)
            #if DEBUG
            if Self.debugPretendVersion != nil { delay = .seconds(3) }
            #endif
            try? await Task.sleep(for: delay)
            var failures = 0
            while !Task.isCancelled {
                guard let self else { return }
                if isEnabled() {
                    failures = await self.check() ? 0 : failures + 1
                    await self.installWhenQuiet(installAutomatically: installAutomatically, isQuiet: isQuiet)
                }
                try? await Task.sleep(for: UpdateSchedule.delay(afterFailures: failures))
            }
        }
    }

    /// Returns false when GitHub couldn't be asked.
    @discardableResult
    func check() async -> Bool {
        guard phase != .downloading, phase != .installing else { return true }
        do {
            let found = try await UpdateChecker.check(current: currentVersion)
            if found?.version != availableUpdate?.version, let old = prepared {
                UpdateInstaller.discard(old)
                prepared = nil
                phase = .idle
            }
            availableUpdate = found
            let time = Date().formatted(date: .omitted, time: .shortened)
            status = found.map { "Ducky \($0.version) is available." }
                ?? "Ducky \(currentVersion) is up to date (checked \(time))."
            return true
        } catch {
            log.info("update check failed: \(error.localizedDescription, privacy: .public)")
            status = "Couldn't check for updates. Ducky will try again soon."
            return false
        }
    }

    /// Automatic path: download and verify now, install once it's quiet (checked every 30 s).
    private func installWhenQuiet(installAutomatically: @MainActor () -> Bool, isQuiet: @MainActor () -> Bool) async {
        guard let update = availableUpdate, update.canInstall, canUpdateInPlace, installAutomatically() else { return }
        guard await prepare(update) != nil else { return }
        while !Task.isCancelled, prepared != nil, installAutomatically() {
            if isQuiet() {
                install()
                return
            }
            try? await Task.sleep(for: .seconds(30))
        }
    }

    /// "Install and Relaunch" button: download if needed, then install and reopen right away.
    func updateNow() {
        guard let update = availableUpdate else { return }
        guard update.canInstall, canUpdateInPlace else {
            openDownloadPage()
            return
        }
        Task {
            if await prepare(update) != nil { install() }
        }
    }

    private func prepare(_ update: AvailableUpdate) async -> PreparedUpdate? {
        if let prepared, prepared.version == update.version { return prepared }
        guard phase != .downloading, phase != .installing, let teamID = identity.teamID,
              let bundleID = Bundle.main.bundleIdentifier else { return nil }
        phase = .downloading
        do {
            let result = try await UpdateInstaller.prepare(update, replacing: Bundle.main.bundleURL, bundleID: bundleID, teamID: teamID)
            prepared = result
            phase = .ready
            log.info("update \(update.version, privacy: .public) downloaded and verified")
            return result
        } catch {
            fail(error)
            return nil
        }
    }

    private func install() {
        guard let prepared else { return }
        phase = .installing
        let installed = Bundle.main.bundleURL
        do {
            try UpdateInstaller.install(prepared, replacing: installed)
        } catch {
            self.prepared = nil
            fail(error)
            return
        }
        self.prepared = nil
        log.info("installed \(prepared.version, privacy: .public); relaunching")
        UserDefaults.standard.set(currentVersion, forKey: Self.updatedFromKey)
        Self.relaunch(installed)
    }

    private func fail(_ error: Error) {
        let message = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        log.error("update failed: \(message, privacy: .public)")
        phase = .failed(message)
        status = message
    }

    /// Reopens the app at `url` once this process has ended (a second copy would quit at once),
    /// then quits normally, so the crash watcher sees a clean exit.
    private static func relaunch(_ url: URL) {
        let script = """
        pid="$1"; app="$2"
        while kill -0 "$pid" 2>/dev/null; do sleep 0.2; done
        /usr/bin/open "$app"
        """
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", script, "sh", String(getpid()), url.path(percentEncoded: false)]
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try? process.run()
        NSApp.terminate(nil)
    }

    func openDownloadPage() {
        NSWorkspace.shared.open(availableUpdate?.pageURL ?? UpdateChecker.releasesPage)
    }

    func openReleaseNotes(for version: String) {
        let url = URL(string: "https://github.com/ForeignerfromJupiter/ducky/releases/tag/v\(version)") ?? UpdateChecker.releasesPage
        NSWorkspace.shared.open(url)
    }

    func dismissJustUpdated() {
        justUpdatedTo = nil
    }
}
