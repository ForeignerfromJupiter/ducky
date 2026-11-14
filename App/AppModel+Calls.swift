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

    func perform(callActions actions: [CallSwitchCoordinator.Action]) {
        for action in actions {
            Self.callLog.info("call action: \(String(describing: action), privacy: .public) (call: \(self.call.summary, privacy: .public))")
            switch action {
            case .suggest(let target):
                callSuggestion = target
                notifier.postSuggestion(callApps: call.summary, devices: describe(target))
            case .switchTo(let target):
                callSuggestion = nil
                notifier.removeSuggestion()
                switchedForCall = target
                switchDevices(target)
            case .restore(let target):
                switchedForCall = nil
                switchDevices(target)
            case .clearSuggestion:
                callSuggestion = nil
                notifier.removeSuggestion()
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
        AppVolumePlan.isLowered(appKey: appKey, deviceUID: deviceUID, settings: store.settings, call: call, snapshot: monitor.snapshot)
    }

    var needsCapturePermission: Bool {
        captureStatus != .authorized && (!store.settings.appVolumes.isEmpty || !store.settings.mutedApps.isEmpty || call.isActive && store.settings.lowerOthersDuringCalls)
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
        let evaluation = callDetector.evaluate(snapshot: monitor.snapshot, settings: store.settings, now: Date())
        let wasOnCall = call.isActive
        if evaluation.state != call { call = evaluation.state }
        if wasOnCall != call.isActive {
            Self.callLog.info("call \(self.call.isActive ? "started" : "ended", privacy: .public): \(self.call.summary, privacy: .public); output \(self.monitor.snapshot.defaultOutputUID ?? "none", privacy: .public)")
        }
        if !wasOnCall && call.isActive {
            perform(callActions: callSwitch.callStarted(snapshot: monitor.snapshot, settings: store.settings))
        } else if wasOnCall && !call.isActive {
            perform(callActions: callSwitch.callEnded(snapshot: monitor.snapshot))
        }
        scheduleCallRecheck(at: evaluation.recheckAt)

        let specs = captureStatus == .authorized ? AppVolumePlan.specs(snapshot: monitor.snapshot, settings: store.settings, call: call) : []
        guard force || specs != appliedSpecs else { return }
        appliedSpecs = specs
        AppVolumeEngine.shared.apply(specs) { [weak self] failures in
            guard let self, let (appKey, message) = failures.first else { return }
            let name = self.store.settings.knownApps[appKey] ?? appKey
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
