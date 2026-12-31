import AppKit
import DuckyKit
import Foundation
import Observation
import os

/// App-wide state: the live device monitor, persisted settings and launch-at-login, plus the
/// actions the UI calls. Views read from here; they never talk to Core Audio directly.
@MainActor
@Observable
final class AppModel {
    /// The running app's model, for the Shortcuts app's actions (nil in previews).
    private(set) static weak var shared: AppModel?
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
    /// Levels picked for lowered apps during this call (by `TapSpec.key`); forgotten when it ends.
    var callLevels: [String: Float] = [:]
    /// The "System Audio Recording" permission per-app volume needs.
    var captureStatus = AudioCapturePermission.status
    /// Last switching/volume error, shown in the popover until the next successful action.
    var actionError: String?
    @ObservationIgnored var autoSwitch = AutoSwitchEngine()
    @ObservationIgnored var headphonesGuard = HeadphonesGuard()
    /// What the mic was last chosen for (call on, lid closed).
    @ObservationIgnored private(set) var micContext = MicContext(lidClosed: MacLid.isClosed)
    @ObservationIgnored var callDetector = CallDetector()
    @ObservationIgnored var callSwitch = CallSwitchCoordinator()
    @ObservationIgnored let notifier = CallNotifier()
    @ObservationIgnored var callRecheck: Task<Void, Never>?
    /// The taps last handed to the engine, so unchanged plans aren't re-applied.
    @ObservationIgnored var appliedSpecs: [TapSpec]?
    @ObservationIgnored var appliedRoutes: [String: String] = [:]
    /// What was playing at the last `applyVolumes` (nil before the first): decides whether a new tap
    /// fades from full volume or starts at the app's own.
    @ObservationIgnored var lastPlayingKeys: Set<String>?

    /// Monitor volumes read over DDC, for display outputs macOS can't control (keyed by audio UID).
    private(set) var displayVolumes: [String: OutputVolume] = [:]
    @ObservationIgnored let volumeKeys = VolumeKeyTap()
    @ObservationIgnored private var displayVolumeRead: Task<Void, Never>?
    @ObservationIgnored var sceneVolume: Task<Void, Never>?
    @ObservationIgnored let volumeHUD = VolumeHUD()
    /// The last volume key Ducky handled, and presses waiting for the monitor's volume to be read.
    @ObservationIgnored var lastVolumeKey: (uid: String, date: Date)?
    @ObservationIgnored var waitingVolumeKeys: [VolumeKeyPress] = []
    /// While the popover is open an automatic update waits (it would close it by relaunching). A closed
    /// popover's window is only hidden, so nothing in it may keep drawing.
    private(set) var popoverIsOpen = false
    /// Output devices macOS refuses to run (they take audio but play nothing), by UID.
    private(set) var silentOutputs: Set<String> = []
    @ObservationIgnored private var outputHealth = OutputHealth()
    @ObservationIgnored private var outputHealthRecheck: Task<Void, Never>?
    @ObservationIgnored private var outputHealthProbing = false
    /// What auto-switch last did, shown briefly in the popover ("Switched output to …").
    var lastAutoSwitch: (message: String, date: Date)?

    /// `previewSettingsURL`: build a sample-data model whose settings live in that throwaway file
    /// and which never touches audio hardware or the network.
    init(previewSettingsURL: URL? = nil) {
        store = previewSettingsURL.map { SettingsStore(fileURL: $0) } ?? SettingsStore()
        isPreview = previewSettingsURL != nil
        guard !isPreview else { return }
        Self.shared = self
        // Set before start() so the initial snapshot is recorded too.
        monitor.onUpdate = { [weak self] old, new in
            self?.handleUpdate(old: old, new: new)
        }
        notifier.onSwitch = { [weak self] in self?.acceptCallSwitch() }
        notifier.onDismiss = { [weak self] in self?.dismissCallSwitch() }
        volumeKeys.onKey = { [weak self] in self?.handleVolumeKey($0) ?? false }
        monitor.start()
        // Closing the lid with a monitor attached changes the screens, and disconnects the Mac's mic.
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.updateMicContext() }
        }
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
                     displayVolumes: [String: OutputVolume] = [:], tabs: [String: [BrowserTab]] = [:], silent: Set<String> = []) {
        silentOutputs = silent
        precondition(isPreview)
        monitor.showPreview(snapshot)
        browserTabs.showPreview(tabs: tabs)
        self.call = call
        self.callSuggestion = suggestion
        if suggestion != nil { _ = callSwitch.callStarted(snapshot: snapshot, settings: store.settings) }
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

    private static let popoverLog = Logger(subsystem: "com.ashik.audiorouter", category: "popover")

    func popoverDidAppear() {
        Self.popoverLog.info("opened")
        popoverIsOpen = true
        guard !isPreview else { return }
        if crashReporter.pending == nil { crashReporter.scanReports() }
        refreshDisplayVolume()
        refreshCapturePermission()
        checkOutputHealth()
        browserTabs.refreshTrust()
        updateVolumeKeys()
        browserTabs.isVisible = true
    }

    func popoverDidDisappear() {
        Self.popoverLog.info("closed")
        popoverIsOpen = false
        guard !isPreview else { return }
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
        AppActivityList.apps(on: uid, direction: direction, snapshot: heard)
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
        displayVolumeRead?.cancel()
        displayVolumeRead = Task {
            // A monitor that just woke or was plugged in may not answer for a few seconds.
            for wait in [0.0, 2, 6] {
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled, monitor.snapshot.defaultOutputUID == uid else { return }
                if await readDisplayVolume(uid: uid) { return }
            }
            guard !Task.isCancelled else { return }
            displayVolumes[uid] = nil
            updateVolumeKeys()
        }
    }

    /// Returns false if the monitor didn't answer. What was known then stays, so one missed answer
    /// doesn't take the slider and the volume keys away; `refreshDisplayVolume` gives up after a few.
    @discardableResult
    func readDisplayVolume(uid: String) async -> Bool {
        guard var volume = await DisplayAudio.shared.volume(forAudioUID: uid) else { return false }
        // A muted monitor may report level 0; keep the level it comes back to.
        if volume.isMuted, let level = displayVolumes[uid]?.level, level > 0 { volume.level = level }
        displayVolumes[uid] = volume
        updateVolumeKeys()
        return true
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
        select(uid: entry.uid, as: direction)
    }

    func select(uid: String, as direction: DeviceDirection) {
        autoSwitch.userDidSelect(direction)
        if direction == .output { headphonesGuard.userDidSelect(now: Date()) }
        store.moveLock(to: uid, direction: direction)
        if direction == .output { store.clearAppOutputs(to: uid) }
        perform { () throws(DeviceSwitcher.SwitchError) in
            try apply(uid, direction: direction)
        }
    }

    func setAutoSwitch(_ on: Bool) {
        store.setAutoSwitch(on)
    }

    // MARK: Outputs that can't play

    /// A silent device the sound is going to (the default output, or one apps play on), for the banner.
    var silentOutputWarning: (name: String, fallback: DeviceEntry?)? {
        let snapshot = heard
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
        let due = outputHealth.devicesToProbe(snapshot: heard, now: Date())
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
        sceneVolume?.cancel()
        guard let uid = monitor.snapshot.defaultOutputUID else { return }
        if isPreview {
            displayVolumes[uid] = OutputVolume(level: level, canMute: true)
            return
        }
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

    /// Sets a connected output's volume whether or not it's the one in use, unmuting it.
    func setVolume(_ level: Float, of device: AudioDevice) {
        if let volume = volumeControl.volume(uid: device.uid), volume.canSetLevel {
            perform { () throws(DeviceSwitcher.SwitchError) in
                try volumeControl.setLevel(level, uid: device.uid)
                if level > 0, volume.isMuted { try volumeControl.setMuted(false, uid: device.uid) }
            }
        } else if DisplayAudio.canTry(device.transport) {
            if level > 0, displayVolumes[device.uid]?.isMuted == true {
                DisplayAudio.shared.setMuted(false, forAudioUID: device.uid)
                displayVolumes[device.uid]?.isMuted = false
            }
            displayVolumes[device.uid]?.level = level
            DisplayAudio.shared.setVolume(level, forAudioUID: device.uid)
        }
    }

    /// Headphones just disconnected while playing: lower the output the sound moves to, before it gets
    /// there when Ducky does the moving.
    private func lowerIfHeadphonesLeft(movingTo uid: String?) {
        let snapshot = monitor.snapshot
        guard headphonesGuard.shouldLower(uid, snapshot: snapshot, settings: store.settings, now: Date()),
              let uid, let device = snapshot.device(uid: uid) else { return }
        let limit = store.settings.headphonesDisconnectLevel
        sceneVolume?.cancel()
        if let volume = volumeControl.volume(uid: uid), volume.canSetLevel {
            lower(device, from: volume, to: limit)
        } else if DisplayAudio.canTry(device.transport) {
            Task {
                // Its own buttons may have changed it, so ask the monitor first.
                guard await readDisplayVolume(uid: uid), let volume = displayVolumes[uid] else { return }
                lower(device, from: volume, to: limit)
            }
        }
    }

    private func lower(_ device: AudioDevice, from volume: OutputVolume, to limit: Float) {
        guard !volume.isMuted, let level = volume.level, level > limit + 0.005 else { return }
        setVolume(limit, of: device)
        Logger(subsystem: "com.ashik.audiorouter", category: "outputs")
            .notice("headphones disconnected while playing: \(device.uid, privacy: .public) \(level) → \(limit)")
        volumeHUD.show(name: deviceName(device.uid) ?? device.name, level: limit, muted: false)
    }

    func toggleMute() {
        guard let uid = monitor.snapshot.defaultOutputUID, let volume = outputVolume, volume.canMute else { return }
        if isPreview {
            displayVolumes[uid]?.isMuted.toggle()
            return
        }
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

    func perform(_ action: () throws(DeviceSwitcher.SwitchError) -> Void) {
        do {
            try action()
            actionError = nil
        } catch {
            actionError = error.description
        }
    }

    func apply(_ uid: String, direction: DeviceDirection) throws(DeviceSwitcher.SwitchError) {
        if isPreview {
            var snapshot = monitor.snapshot
            if direction == .output {
                // Sample apps follow the output, as real ones do.
                let old = snapshot.defaultOutputUID
                snapshot.clients = snapshot.clients.map { $0.outputDeviceUIDs == [old] ? $0.playing(on: uid) : $0 }
                snapshot.defaultOutputUID = uid
            } else {
                snapshot.defaultInputUID = uid
            }
            monitor.showPreview(snapshot)
            return
        }
        switch direction {
        case .output: try switcher.setOutput(uid: uid, alsoAlerts: store.settings.alertSoundsFollowOutput)
        case .input: try switcher.setDefault(.input, uid: uid)
        }
    }

    // MARK: Mic

    func setHeadsetMicOnlyForCalls(_ on: Bool) {
        store.setHeadsetMicOnlyForCalls(on)
    }

    /// Call after a call starts or ends, or the lid may have moved: a headset's mic is used for calls,
    /// the Mac's for everything else.
    func updateMicContext() {
        let old = micContext
        micContext = MicContext(isOnCall: call.isActive, lidClosed: MacLid.isClosed)
        guard old != micContext,
              let uid = autoSwitch.micAfterChange(from: old, to: micContext, snapshot: monitor.snapshot, settings: store.settings) else { return }
        Self.callLog.info("mic → \(uid, privacy: .public) (call: \(self.call.isActive), lid closed: \(self.micContext.lidClosed))")
        perform { () throws(DeviceSwitcher.SwitchError) in try apply(uid, direction: .input) }
    }

    // MARK: Monitor updates

    private func handleUpdate(old: AudioSnapshot, new: AudioSnapshot) {
        // Remember every device (and add new ones to the priority lists) before deciding.
        store.recordSeen(new.devices)
        browserTabs.isEnabled = store.settings.showBrowserTabs
        browserTabs.update(for: new)
        if old.defaultOutputUID != new.defaultOutputUID {
            refreshDisplayVolume()
            updateVolumeKeys()
        }
        headphonesGuard.observe(old: AppRoutes.heard(old, settings: store.settings), new: heard, settings: store.settings, now: Date())
        if old.clients != new.clients { store.recordSeenApps(new.clients) }
        applyVolumes()
        checkOutputHealth()
        // Mid-call output change (headphones connected, a speaker took over): re-check the offer.
        if call.isActive, !callHasOwnOutput, old.defaultOutputUID != new.defaultOutputUID {
            perform(callActions: callSwitch.outputChanged(snapshot: new, settings: store.settings))
        }
        if isLocked {
            // Locked: put the chosen devices back if something else took over; no auto-switch.
            let corrections = DeviceLock.corrections(snapshot: new, settings: store.settings)
            lowerIfHeadphonesLeft(movingTo: corrections.outputUID ?? new.defaultOutputUID)
            if !corrections.isEmpty { switchDevices(corrections) }
            return
        }
        let switches = autoSwitch.evaluate(old: old, new: new, settings: store.settings, mic: micContext, now: Date())
        lowerIfHeadphonesLeft(movingTo: switches[.output] ?? new.defaultOutputUID)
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
