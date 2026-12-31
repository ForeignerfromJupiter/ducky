import DuckyKit
import Foundation

// The keyboard's volume keys while the output is a monitor whose volume only Ducky can set (DDC).
extension AppModel {
    /// Listens for the keys only while they'd do something. Call when the output, the monitor's volume,
    /// the setting or the Accessibility permission may have changed.
    func updateVolumeKeys() {
        volumeKeys.setRunning(!isPreview && store.settings.volumeKeysControlDisplay && outputVolumeIsDisplay)
    }

    func setVolumeKeysControlDisplay(_ on: Bool) {
        store.setVolumeKeysControlDisplay(on)
        if on, outputVolumeIsDisplay, !browserTabs.isTrusted { requestAccessibility() }
        updateVolumeKeys()
    }

    /// Returns whether Ducky took the key.
    func handleVolumeKey(_ press: VolumeKeyPress) -> Bool {
        guard outputVolumeIsDisplay, let uid = monitor.snapshot.defaultOutputUID else { return false }
        if press.key == .mute, outputVolume?.canMute != true { return false }
        guard press.isDown, !(press.key == .mute && press.isRepeat) else { return true }
        // The monitor's own buttons may have moved the volume since the last read, so read it before the
        // first press; the next ones carry on from there.
        if let lastVolumeKey, lastVolumeKey.uid == uid, Date().timeIntervalSince(lastVolumeKey.date) < 5 {
            apply(press, uid: uid)
            return true
        }
        waitingVolumeKeys.append(press)
        guard waitingVolumeKeys.count == 1 else { return true }
        Task {
            await readDisplayVolume(uid: uid)
            let presses = waitingVolumeKeys
            waitingVolumeKeys = []
            guard outputVolumeIsDisplay, monitor.snapshot.defaultOutputUID == uid else { return }
            for press in presses { apply(press, uid: uid) }
        }
        return true
    }

    private func apply(_ press: VolumeKeyPress, uid: String) {
        lastVolumeKey = (uid, Date())
        guard let volume = outputVolume, let level = volume.level else { return }
        switch press.key {
        case .mute: toggleMute()
        case .up, .down: setVolume(VolumeKeyPress.level(from: level, key: press.key, fine: press.isFine))
        }
        guard let now = outputVolume else { return }
        volumeHUD.show(name: deviceName(uid) ?? "Monitor", level: now.level ?? 0, muted: now.isMuted)
    }
}
