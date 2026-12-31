import DuckyKit
import Foundation

// Calls: detecting them, lowering other apps, and offering to move a call off the speakers.
// Per-app volume lives here too: ducking and app volumes are applied together, as one set of taps.
extension AppModel {
    // MARK: Call switching

    /// "MacBook Pro Speakers and MacBook Pro Microphone".
    func describe(_ target: CallSwitchTarget) -> String {
        [deviceName(target.outputUID), deviceName(target.inputUID)].compactMap { $0 }.joined(separator: " and ")
    }

    func acceptCallSwitch() {
        guard let action = callSwitch.accept(snapshot: monitor.snapshot, settings: store.settings) else { return }
        perform(callActions: [action])
    }

    func dismissCallSwitch() {
        guard let action = callSwitch.dismiss(snapshot: monitor.snapshot) else { return }
        perform(callActions: [action])
    }

    /// "Move back" after a call moved: returns to the output it was on.
    func moveCallBack() {
        guard let action = callSwitch.moveBack(snapshot: monitor.snapshot) else { return }
        perform(callActions: [action])
    }

    /// The call's sound is still where Ducky moved it, and there's an output to go back to.
    var callWasMoved: Bool { switchedForCall != nil && previousCallOutput != nil }

    /// The name of the output "Move back" returns to.
    var previousCallOutput: String? { deviceName(callSwitch.previousOutput(snapshot: monitor.snapshot)) }

    func perform(callActions actions: [CallSwitchCoordinator.Action]) {
        for action in actions {
            Self.callLog.info("call action: \(String(describing: action), privacy: .public) (call: \(self.call.summary, privacy: .public))")
            switch action {
            case .suggest(let target):
                callSuggestion = target
                guard !isPreview else { continue }
                notifier.postSuggestion(callApps: call.summary, devices: describe(target))
            case .switchTo(let target):
                callSuggestion = nil
                if !isPreview { notifier.removeSuggestion() }
                switchedForCall = target
                switchDevices(target)
            case .restore(let target):
                switchedForCall = nil
                switchDevices(target)
            case .clearSuggestion:
                callSuggestion = nil
                if !isPreview { notifier.removeSuggestion() }
            }
        }
        if !call.isActive { switchedForCall = nil }
    }

    /// Switches output and/or input as Ducky (not a manual pick: no lock move).
    func switchDevices(_ target: CallSwitchTarget) {
        for direction in DeviceDirection.allCases {
            guard let uid = target.uid(for: direction) else { continue }
            autoSwitch.userDidSelect(direction)
            do {
                try apply(uid, direction: direction)
            } catch {
                actionError = "Couldn't switch \(direction.rawValue) to \(deviceName(uid) ?? uid): \(error.description)"
            }
        }
    }

    func setCallSwitchMode(_ mode: CallSwitchMode) { store.setCallSwitchMode(mode) }

    // MARK: Per-app volume and ducking

    /// The app's own volume (0…1), app-wide (Settings) or on one device (popover cards).
    func appVolume(_ appKey: String, deviceUID: String? = nil) -> Float {
        guard let deviceUID else { return store.settings.appVolumes[appKey] ?? 1 }
        return AppVolumePlan.ownVolume(appKey: appKey, deviceUID: deviceUID, settings: store.settings)
    }
    func isAppMuted(_ appKey: String) -> Bool { store.settings.mutedApps.contains(appKey) }
    /// Being lowered right now on this device because of a call.
    func isAppLowered(_ appKey: String, deviceUID: String) -> Bool {
        AppVolumePlan.isLowered(appKey: appKey, deviceUID: deviceUID, settings: store.settings, call: call, snapshot: heard)
    }

    /// What the app plays at on this device right now: lowered during a call, else its own volume.
    func shownAppVolume(_ appKey: String, on deviceUID: String) -> Float {
        AppVolumePlan.effectiveVolume(appKey: appKey, deviceUID: deviceUID, settings: store.settings, call: call,
                                      callLevels: callLevels, snapshot: heard)
    }

    /// From the menu. While an app is lowered for a call, its new level counts for this call only; its own
    /// volume comes back afterwards. `ownDevice`: set when the app plays on several devices.
    func setShownAppVolume(_ volume: Float, appKey: String, on deviceUID: String, ownDevice: String?) {
        guard isAppLowered(appKey, deviceUID: deviceUID) else {
            setAppVolume(volume, appKey: appKey, deviceUID: ownDevice)
            return
        }
        callLevels[TapSpec.key(appKey: appKey, deviceUID: deviceUID)] = min(max(volume, 0), 1)
        if volume > 0.01, isAppMuted(appKey) { store.setAppMuted(false, appKey: appKey) }
        ensureCapturePermissionThenApply()
    }

    var needsCapturePermission: Bool {
        captureStatus != .authorized && (!store.settings.appVolumes.isEmpty || !store.settings.mutedApps.isEmpty || !store.settings.movieModeApps.isEmpty || !store.settings.appOutputs.isEmpty || call.isActive && store.settings.lowerOthersDuringCalls)
    }

    func setAppVolume(_ volume: Float, appKey: String, deviceUID: String? = nil) {
        store.setAppVolume(volume, appKey: appKey, deviceUID: deviceUID)
        if volume > 0.01, isAppMuted(appKey) { store.setAppMuted(false, appKey: appKey) }
        ensureCapturePermissionThenApply()
    }

    /// Back to 100% and unmuted (on one device, or everywhere).
    func resetAppVolume(_ appKey: String, deviceUID: String? = nil) {
        store.setAppVolume(1, appKey: appKey, deviceUID: deviceUID)
        if store.settings.appVolumes[appKey] != nil, deviceUID != nil {
            // A leftover app-wide level would still apply on this device; clear it too.
            store.setAppVolume(1, appKey: appKey)
        }
        store.setAppMuted(false, appKey: appKey)
        applyVolumes()
    }

    func toggleAppMute(_ appKey: String) {
        store.setAppMuted(!isAppMuted(appKey), appKey: appKey)
        ensureCapturePermissionThenApply()
    }

    // MARK: One app on another output

    /// What's playing, as it's heard: apps with an output of their own are on that one.
    var heard: AudioSnapshot {
        captureStatus == .authorized ? AppRoutes.heard(monitor.snapshot, settings: store.settings) : monitor.snapshot
    }

    /// Plays one app on `uid` and leaves the rest where they are.
    func setAppOutput(_ uid: String, appKey: String) {
        store.setAppOutput(AppRoutes.choice(uid, appKey: appKey, snapshot: monitor.snapshot), appKey: appKey)
        // The user has just said where the call goes.
        if callSuggestion != nil, callHasOwnOutput { dismissCallSwitch() }
        ensureCapturePermissionThenApply()
    }

    /// The user sent the app in the call to an output, so there's nothing to offer.
    var callHasOwnOutput: Bool {
        guard call.isActive, captureStatus == .authorized else { return false }
        let routes = AppRoutes.active(settings: store.settings, snapshot: monitor.snapshot)
        return !call.callApps.isEmpty && call.callApps.keys.allSatisfy { routes[$0] != nil }
    }

    func isMovieModeOn(_ appKey: String) -> Bool { store.settings.movieModeApps.contains(appKey) }

    func toggleMovieMode(_ appKey: String) {
        store.setMovieMode(!isMovieModeOn(appKey), appKey: appKey)
        ensureCapturePermissionThenApply()
    }

    func setLowerOthersDuringCalls(_ on: Bool) {
        store.setLowerOthersDuringCalls(on)
        ensureCapturePermissionThenApply()
    }

    func setDuckLevel(_ level: Float) {
        store.setDuckLevel(level)
        applyVolumes()
    }

    /// Asks for the permission the first time it's needed; taps start once it's granted.
    func ensureCapturePermissionThenApply() {
        guard !isPreview else { return }
        captureStatus = AudioCapturePermission.status
        if captureStatus == .authorized {
            applyVolumes()
            return
        }
        Task {
            let granted = await AudioCapturePermission.request()
            captureStatus = granted ? .authorized : AudioCapturePermission.status
            applyVolumes(force: true)
        }
    }

    /// From the popover/Settings "Allow…" button.
    func requestCapturePermission() {
        if captureStatus == .denied {
            AudioCapturePermission.openSettings()
        } else {
            ensureCapturePermissionThenApply()
        }
    }

    func openCapturePermissionSettings() {
        AudioCapturePermission.openSettings()
    }

    /// Re-checks the permission (after the user changed it in System Settings) and applies.
    func refreshCapturePermission() {
        let status = AudioCapturePermission.status
        // A granted request outranks an "unknown" preflight answer.
        if status != captureStatus, !(captureStatus == .authorized && status == .unknown) {
            captureStatus = status
            applyVolumes(force: true)
        }
    }

    /// Updates the call state and makes the running taps match volumes, mutes and ducking.
    /// Taps run ONLY with the permission confirmed: a tap without it would mute the app and
    /// deliver silence, turning "quieter" into "silent".
    func applyVolumes(force: Bool = false) {
        guard !isPreview else { return }
        let evaluation = callDetector.evaluate(snapshot: monitor.snapshot, settings: store.settings, now: Date())
        let wasOnCall = call.isActive
        if evaluation.state != call { call = evaluation.state }
        if wasOnCall != call.isActive {
            Self.callLog.info("call \(self.call.isActive ? "started" : "ended", privacy: .public): \(self.call.summary, privacy: .public); output \(self.monitor.snapshot.defaultOutputUID ?? "none", privacy: .public)")
        }
        if !wasOnCall && call.isActive {
            if !callHasOwnOutput { perform(callActions: callSwitch.callStarted(snapshot: monitor.snapshot, settings: store.settings)) }
        } else if wasOnCall && !call.isActive {
            perform(callActions: callSwitch.callEnded(snapshot: monitor.snapshot))
        }
        if !call.isActive, !callLevels.isEmpty { callLevels = [:] }
        scheduleCallRecheck(at: evaluation.recheckAt)
        if wasOnCall != call.isActive { updateMicContext() }

        let playingNow = AppVolumePlan.playingKeys(snapshot: heard)
        let alreadyPlaying = lastPlayingKeys ?? playingNow
        lastPlayingKeys = playingNow
        let specs = captureStatus == .authorized ? AppVolumePlan.specs(snapshot: monitor.snapshot, settings: store.settings, call: call, callLevels: callLevels) : []
        let routes = captureStatus == .authorized ? AppRoutes.active(settings: store.settings, snapshot: monitor.snapshot) : [:]
        guard force || specs != appliedSpecs || routes != appliedRoutes else { return }
        appliedSpecs = specs
        appliedRoutes = routes
        AppVolumeEngine.shared.apply(specs, alreadyPlaying: alreadyPlaying, playing: playingNow, routes: routes) { [weak self] failures in
            guard let self, let (appKey, message) = failures.first else { return }
            let name = self.store.settings.knownApps[appKey] ?? appKey
            if let uid = routes[appKey], specs.contains(where: { $0.appKey == appKey && $0.isMoved }) {
                // It plays where everything else does after all: say so, and show it that way.
                self.store.setAppOutput(nil, appKey: appKey)
                self.applyVolumes()
                self.actionError = "Couldn't play \(name) on \(self.deviceName(uid) ?? uid): \(message)"
                return
            }
            self.actionError = "Couldn't change \(name)'s volume: \(message)"
        }
    }

    /// When a call's grace period ends with no other change, re-evaluate then.
    func scheduleCallRecheck(at date: Date?) {
        callRecheck?.cancel()
        guard let date else { return }
        callRecheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(date.timeIntervalSinceNow, 0) + 0.05))
            guard !Task.isCancelled else { return }
            self?.applyVolumes()
        }
    }
}
