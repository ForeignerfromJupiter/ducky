import DuckyKit
import Foundation
import Observation
import os

/// App-wide state: the live device monitor, persisted settings and launch-at-login, plus the
/// actions the UI calls. Views read from here; they never talk to Core Audio directly.
@MainActor
@Observable
final class AppModel {
    let monitor = DeviceMonitor()
    let store: SettingsStore
    /// A model showing fixed sample data (README screenshots): no hardware, no network.
    @ObservationIgnored let isPreview: Bool
    let launchAtLogin = LaunchAtLogin()
    let browserTabs = BrowserTabMonitor()
    let crashReporter = CrashReporter()
    let updates = UpdateModel()
    private let switcher = DeviceSwitcher()
    private let volumeControl = VolumeControl()

    // The state below is set from AppModel+Calls.swift too, so its setters can't be private.
    // Views only read it and call AppModel's methods.

    /// Whether a call is on (any app using the mic), and which apps are in it.
    var call = CallState.none
    /// Devices offered for the current call (Suggest mode), until accepted or dismissed.
    var callSuggestion: CallSwitchTarget?
    /// Devices Ducky switched to for the current call (restored afterwards).
    var switchedForCall: CallSwitchTarget?
    /// The "System Audio Recording" permission per-app volume needs.
    var captureStatus = AudioCapturePermission.status
    /// Last switching/volume error, shown in the popover until the next successful action.
    var actionError: String?
    @ObservationIgnored var autoSwitch = AutoSwitchEngine()
    @ObservationIgnored var callDetector = CallDetector()
    @ObservationIgnored var callSwitch = CallSwitchCoordinator()
    @ObservationIgnored let notifier = CallNotifier()
    @ObservationIgnored var callRecheck: Task<Void, Never>?
    /// The taps last handed to the engine, so unchanged plans aren't re-applied.
    @ObservationIgnored var appliedSpecs: [TapSpec]?

    /// Monitor volumes read over DDC, for display outputs macOS can't control (keyed by audio UID).
    private(set) var displayVolumes: [String: OutputVolume] = [:]
    /// While the popover is open an automatic update waits (it would close it by relaunching).
    @ObservationIgnored private var popoverIsOpen = false
    /// Output devices macOS refuses to run (they take audio but play nothing), by UID.
    private(set) var silentOutputs: Set<String> = []
    @ObservationIgnored private var outputHealth = OutputHealth()
    @ObservationIgnored private var outputHealthRecheck: Task<Void, Never>?
    @ObservationIgnored private var outputHealthProbing = false
    /// What auto-switch last did, shown briefly in the popover ("Switched output to …").
    private(set) var lastAutoSwitch: (message: String, date: Date)?

    /// `previewSettingsURL`: build a sample-data model whose settings live in that throwaway file
    /// and which never touches audio hardware or the network.
    init(previewSettingsURL: URL? = nil) {
        store = previewSettingsURL.map { SettingsStore(fileURL: $0) } ?? SettingsStore()
        isPreview = previewSettingsURL != nil
        guard !isPreview else { return }
        // Set before start() so the initial snapshot is recorded too.
        monitor.onUpdate = { [weak self] old, new in
            self?.handleUpdate(old: old, new: new)
        }
        notifier.onSwitch = { [weak self] in self?.acceptCallSwitch() }
        notifier.onDismiss = { [weak self] in self?.dismissCallSwitch() }
        monitor.start()
        updates.start(
            isEnabled: { [weak self] in self?.store.settings.checkForUpdates ?? false },
            installAutomatically: { [weak self] in self?.store.settings.installUpdatesAutomatically ?? false },
            isQuiet: { [weak self] in
                guard let self else { return false }
                return !call.isActive && callSuggestion == nil && !popoverIsOpen
            }
        )
        crashReporter.start()
    }

    #if DEBUG
    /// Fills a preview model with a fixed scene (README screenshots).
    func showPreview(snapshot: AudioSnapshot, call: CallState = .none, suggestion: CallSwitchTarget? = nil,
                     displayVolumes: [String: OutputVolume] = [:], tabs: [String: [BrowserTab]] = [:]) {
        precondition(isPreview)
        monitor.showPreview(snapshot)
        browserTabs.showPreview(tabs: tabs)
        self.call = call
        self.callSuggestion = suggestion
        self.displayVolumes = displayVolumes
        self.captureStatus = .authorized
    }
    #endif

    // MARK: Lock

    func deviceName(_ uid: String?) -> String? {
        guard let uid else { return nil }
        let systemName = monitor.snapshot.device(uid: uid)?.name ?? store.settings.devices[uid]?.lastKnownName ?? uid
        return DeviceCatalog.displayName(uid: uid, systemName: systemName, settings: store.settings)
    }

    var isLocked: Bool { store.settings.lockDevices }

    /// Locks to the devices in use now, or unlocks.
    func toggleLock() {
        let snapshot = monitor.snapshot
        store.setLock(!isLocked, outputUID: snapshot.defaultOutputUID, inputUID: snapshot.defaultInputUID)
        if isLocked { dismissCallSwitch() }
    }


    static let callLog = Logger(subsystem: "com.ashik.audiorouter", category: "calls")

    // MARK: Lists

    var outputs: [DeviceEntry] {
        DeviceCatalog.menuEntries(for: .output, snapshot: monitor.snapshot, settings: store.settings)
    }

    var inputs: [DeviceEntry] {
        DeviceCatalog.menuEntries(for: .input, snapshot: monitor.snapshot, settings: store.settings)
    }

    var settingsEntries: [DeviceEntry] {
        DeviceCatalog.settingsEntries(snapshot: monitor.snapshot, settings: store.settings)
    }

    func priorityEntries(_ direction: DeviceDirection) -> [DeviceEntry] {
        DevicePriority.entries(for: direction, snapshot: monitor.snapshot, settings: store.settings)
    }

    var activeOutput: DeviceEntry? { outputs.first(where: \.isActive) }

    /// The browser tabs to show under device `uid`: call tabs under the device the call uses,
    /// media tabs under the system output (see BrowserTabPlacement).
    func tabs(for app: AppActivity, on uid: String, direction: DeviceDirection) -> [BrowserTab] {
        guard store.settings.showBrowserTabs else { return [] }
        return BrowserTabPlacement.tabs(browserTabs.tabs[app.key] ?? [], for: app, on: uid, direction: direction,
                                        defaultUID: monitor.snapshot.defaultUID(for: direction.role))
    }

    /// Show the "allow Accessibility" hint under a browser that's playing.
    func needsAccessibilityHint(for app: AppActivity) -> Bool {
        app.isSupportedBrowser && store.settings.showBrowserTabs && !browserTabs.isTrusted
    }

    func popoverDidAppear() {
        popoverIsOpen = true
        guard !isPreview else { return }
        if crashReporter.pending == nil { crashReporter.scanReports() }
        refreshDisplayVolume()
        refreshCapturePermission()
        checkOutputHealth()
        browserTabs.refreshTrust()
        browserTabs.isVisible = true
    }

    func popoverDidDisappear() {
        popoverIsOpen = false
        updates.dismissJustUpdated()
        browserTabs.isVisible = false
    }

    func requestAccessibility() {
        AccessibilityTabReader.requestTrust()
        AccessibilityTabReader.openAccessibilitySettings()
    }

    func setShowBrowserTabs(_ on: Bool) {
        store.setShowBrowserTabs(on)
        browserTabs.isEnabled = on
        browserTabs.update(for: monitor.snapshot)
    }

    /// Apps playing on (output) or recording from (input) a device right now.
    func apps(on uid: String, direction: DeviceDirection) -> [AppActivity] {
        AppActivityList.apps(on: uid, direction: direction, snapshot: monitor.snapshot)
    }

    /// The active output's volume: from macOS when it has one, else from the monitor over DDC.
    var outputVolume: OutputVolume? {
        let system = monitor.snapshot.defaultOutputVolume
        if system?.canSetLevel == true { return system }
        if let uid = monitor.snapshot.defaultOutputUID, let display = displayVolumes[uid] { return display }
        return system
    }

    /// True when the slider is driving the monitor's own volume over DDC.
    var outputVolumeIsDisplay: Bool {
        guard monitor.snapshot.defaultOutputVolume?.canSetLevel != true, let uid = monitor.snapshot.defaultOutputUID else { return false }
        return displayVolumes[uid] != nil
    }

    /// Reads the monitor volume over DDC when the active output is a display without macOS volume.
    /// The monitor's own buttons don't notify us, so this runs whenever the popover opens.
    func refreshDisplayVolume() {
        let snapshot = monitor.snapshot
        guard snapshot.defaultOutputVolume?.canSetLevel != true,
              let uid = snapshot.defaultOutputUID,
              DisplayAudio.canTry(snapshot.device(uid: uid)?.transport) else { return }
        Task {
            let volume = await DisplayAudio.shared.volume(forAudioUID: uid)
            displayVolumes[uid] = volume
        }
    }

    /// The first error worth showing in the popover, if any.
    var statusMessage: String? {
        actionError ?? monitor.lastError ?? store.lastError
    }

    /// Recent auto-switch note (last 60 s).
    var recentAutoSwitchMessage: String? {
        guard let lastAutoSwitch, Date().timeIntervalSince(lastAutoSwitch.date) < 60 else { return nil }
        return lastAutoSwitch.message
    }

    // MARK: Actions

    func select(_ entry: DeviceEntry, as direction: DeviceDirection) {
        autoSwitch.userDidSelect(direction)
        store.moveLock(to: entry.uid, direction: direction)
        perform { () throws(DeviceSwitcher.SwitchError) in
            try apply(entry.uid, direction: direction)
        }
    }

    func setAutoSwitch(_ on: Bool) {
        store.setAutoSwitch(on)
    }

    // MARK: Outputs that can't play

    /// A silent device the sound is going to (the default output, or one apps play on), for the banner.
    var silentOutputWarning: (name: String, fallback: DeviceEntry?)? {
        let snapshot = monitor.snapshot
        let playing = OutputHealth.playingOutputs(snapshot)
        let affected = silentOutputs.filter { $0 == snapshot.defaultOutputUID || playing.contains($0) }
        guard let uid = affected.contains(snapshot.defaultOutputUID ?? "") ? snapshot.defaultOutputUID : affected.sorted().first else { return nil }
        let name = DeviceCatalog.displayName(uid: uid, systemName: snapshot.device(uid: uid)?.name ?? uid, settings: store.settings)
        // Offer another output only when the silent one is the default (that's what a switch changes).
        guard uid == snapshot.defaultOutputUID,
              let fallback = OutputHealth.fallback(excluding: silentOutputs, snapshot: snapshot, settings: store.settings) else {
            return (name, nil)
        }
        return (name, outputs.first { $0.uid == fallback.uid })
    }

    /// Probes the outputs `OutputHealth` says are due, one at a time off the main thread.
    func checkOutputHealth() {
        guard !isPreview, !outputHealthProbing else { return }
        let due = outputHealth.devicesToProbe(snapshot: monitor.snapshot, now: Date())
        guard !due.isEmpty || !silentOutputs.isEmpty else { return }
        outputHealthProbing = true
        Task {
            for uid in due {
                outputHealth.record(uid: uid, canPlay: await OutputProbe.canPlay(uid: uid))
            }
            outputHealthProbing = false
            let newlySilent = outputHealth.silent.subtracting(silentOutputs)
            if silentOutputs != outputHealth.silent {
                Logger(subsystem: "com.ashik.audiorouter", category: "outputs")
                    .notice("outputs that can't play: \(self.outputHealth.silent.sorted(), privacy: .public) (was \(self.silentOutputs.sorted(), privacy: .public))")
                silentOutputs = outputHealth.silent
            }
            for uid in newlySilent where uid == monitor.snapshot.defaultOutputUID {
                let name = DeviceCatalog.displayName(uid: uid, systemName: monitor.snapshot.device(uid: uid)?.name ?? uid, settings: store.settings)
                notifier.postNotice(id: "silent-output", title: "No sound from \(name)",
                                    body: "macOS can't start its audio. Unplug and replug its cable, or turn it off and on. Ducky can move the sound to another output from its menu.")
            }
            if silentOutputs.isEmpty {
                notifier.removeNotice(id: "silent-output")
                outputHealthRecheck?.cancel()
                outputHealthRecheck = nil
            } else if outputHealthRecheck == nil {
                startOutputHealthRecheck()
            }
        }
    }

    /// Nothing else may change while a device is stuck, so look again on a timer.
    private func startOutputHealthRecheck() {
        outputHealthRecheck = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(OutputHealth.recheckSilent))
                self?.checkOutputHealth()
            }
        }
    }

    func setMicFollowsOutput(_ on: Bool) {
        store.setMicFollowsOutput(on)
    }

    func setVolume(_ level: Float) {
        guard let uid = monitor.snapshot.defaultOutputUID else { return }
        if outputVolumeIsDisplay, var display = displayVolumes[uid] {
            if level > 0, display.isMuted {
                DisplayAudio.shared.setMuted(false, forAudioUID: uid)
                display.isMuted = false
            }
            display.level = level
            displayVolumes[uid] = display
            DisplayAudio.shared.setVolume(level, forAudioUID: uid)
            return
        }
        perform { () throws(DeviceSwitcher.SwitchError) in
            try volumeControl.setLevel(level, uid: uid)
            // Dragging the slider up from mute should be audible.
            if level > 0, outputVolume?.isMuted == true { try volumeControl.setMuted(false, uid: uid) }
        }
    }

    func toggleMute() {
        guard let uid = monitor.snapshot.defaultOutputUID, let volume = outputVolume, volume.canMute else { return }
        if outputVolumeIsDisplay {
            DisplayAudio.shared.setMuted(!volume.isMuted, forAudioUID: uid)
            displayVolumes[uid]?.isMuted = !volume.isMuted
            // The monitor reports its level differently while muted; re-read once it has applied.
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                refreshDisplayVolume()
            }
            return
        }
        perform { () throws(DeviceSwitcher.SwitchError) in try volumeControl.setMuted(!volume.isMuted, uid: uid) }
    }

    private func perform(_ action: () throws(DeviceSwitcher.SwitchError) -> Void) {
        do {
            try action()
            actionError = nil
        } catch {
            actionError = error.description
        }
    }

    func apply(_ uid: String, direction: DeviceDirection) throws(DeviceSwitcher.SwitchError) {
        switch direction {
        case .output: try switcher.setOutput(uid: uid, alsoAlerts: store.settings.alertSoundsFollowOutput)
        case .input: try switcher.setDefault(.input, uid: uid)
        }
    }

    // MARK: Monitor updates

    private func handleUpdate(old: AudioSnapshot, new: AudioSnapshot) {
        // Remember every device (and add new ones to the priority lists) before deciding.
        store.recordSeen(new.devices)
        browserTabs.isEnabled = store.settings.showBrowserTabs
        browserTabs.update(for: new)
        if old.defaultOutputUID != new.defaultOutputUID { refreshDisplayVolume() }
        if old.clients != new.clients { store.recordSeenApps(new.clients) }
        applyVolumes()
        checkOutputHealth()
        // Mid-call output change (headphones connected, a speaker took over): re-check the offer.
        if call.isActive, old.defaultOutputUID != new.defaultOutputUID {
            perform(callActions: callSwitch.outputChanged(snapshot: new, settings: store.settings))
        }
        if isLocked {
            // Locked: put the chosen devices back if something else took over; no auto-switch.
            let corrections = DeviceLock.corrections(snapshot: new, settings: store.settings)
            if !corrections.isEmpty { switchDevices(corrections) }
            return
        }
        let switches = autoSwitch.evaluate(old: old, new: new, settings: store.settings, now: Date())
        for direction in DeviceDirection.allCases {
            guard let uid = switches[direction] else { continue }
            let name = DeviceCatalog.displayName(uid: uid, systemName: new.device(uid: uid)?.name ?? uid, settings: store.settings)
            do {
                try apply(uid, direction: direction)
                lastAutoSwitch = ("Switched \(direction.rawValue) to \(name)", Date())
            } catch {
                actionError = "Couldn't switch \(direction.rawValue) to \(name): \(error.description)"
            }
        }
    }
}
