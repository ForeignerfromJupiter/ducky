import DuckyKit
import Foundation
import os

// Scenes: saved setups (output, volume, app volumes, Movie mode) brought back in one click.
extension AppModel {
    var scenes: [AudioScene] { store.settings.scenes }

    /// The last scene used, as long as nothing has been changed since.
    func isSceneActive(_ scene: AudioScene) -> Bool {
        store.settings.lastSceneID == scene.id && scene.matches(snapshot: monitor.snapshot, settings: store.settings)
    }

    /// What's set right now, as a scene.
    func currentSetup(named name: String) -> AudioScene {
        AudioScene(capturing: name, snapshot: monitor.snapshot, outputVolume: outputVolume, settings: store.settings, mic: micContext)
    }

    func saveScene(named name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        store.saveScene(currentSetup(named: name))
        scenesChanged()
    }

    func updateSceneToCurrentSetup(_ id: UUID) {
        let setup = currentSetup(named: "")
        store.updateScene(id) { $0.takeSetup(from: setup) }
        store.setLastScene(id)
    }

    func editScene(_ id: UUID, name: String? = nil, symbol: String? = nil) {
        store.updateScene(id) { scene in
            if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty { scene.name = name }
            if let symbol { scene.symbol = symbol }
        }
        scenesChanged()
    }

    func deleteScene(_ id: UUID) {
        store.deleteScene(id)
        scenesChanged()
    }

    /// Lets the Shortcuts app and Spotlight know the scenes' names.
    private func scenesChanged() {
        guard !isPreview else { return }
        DuckyShortcuts.updateAppShortcutParameters()
    }

    /// Devices that aren't connected are skipped and named in the menu; everything else still applies.
    func applyScene(_ scene: AudioScene) {
        guard !isPreview else { return }
        Self.sceneLog.info("applying a scene: output \(scene.outputUID ?? "-", privacy: .public) mic \(scene.inputUID ?? "-", privacy: .public)")
        store.update { scene.applyApps(to: &$0) }
        store.setLastScene(scene.id)
        if scene.apps.values.contains(where: { !$0.isDefault }) { ensureCapturePermissionThenApply() } else { applyVolumes() }

        var missing: [String] = []
        var output = monitor.snapshot.defaultOutputUID
        if let uid = scene.outputUID {
            if let device = monitor.snapshot.device(uid: uid), device.hasOutput {
                output = uid
                // Volume first, so the sound never arrives at the old, maybe louder, level.
                if let level = scene.outputLevel { setVolume(level, of: device) }
                if uid != monitor.snapshot.defaultOutputUID { select(uid: uid, as: .output) }
                if let level = scene.outputLevel { confirmVolume(level, of: device) }
            } else {
                missing.append(sceneDeviceName(uid))
            }
        }
        if let uid = scene.inputUID {
            if monitor.snapshot.device(uid: uid)?.hasInput == true {
                select(uid: uid, as: .input)
                if let output { autoSwitch.holdMic(uid, with: output) }
            } else {
                missing.append(sceneDeviceName(uid))
            }
        } else if let uid = autoSwitch.returnMicToRules(for: output, snapshot: monitor.snapshot, settings: store.settings, mic: micContext) {
            perform { () throws(DeviceSwitcher.SwitchError) in try apply(uid, direction: .input) }
        }
        lastAutoSwitch = missing.isEmpty ? nil : ("\(scene.name): \(missing.joined(separator: " and ")) not connected. The rest is set.", Date())
    }

    /// Some Bluetooth devices bring back their own volume when the sound arrives; set it once more.
    private func confirmVolume(_ level: Float, of device: AudioDevice) {
        sceneVolume?.cancel()
        sceneVolume = Task {
            try? await Task.sleep(for: .milliseconds(700))
            guard !Task.isCancelled, monitor.snapshot.defaultOutputUID == device.uid,
                  let now = monitor.snapshot.defaultOutputVolume?.level, abs(now - level) > 0.02 else { return }
            setVolume(level, of: device)
        }
    }

    func sceneDeviceName(_ uid: String) -> String {
        guard monitor.snapshot.device(uid: uid) != nil || store.settings.devices[uid] != nil else { return "A forgotten device" }
        return deviceName(uid) ?? uid
    }

    private func sceneAppName(_ key: String) -> String {
        store.settings.knownApps[key] ?? monitor.snapshot.clients.first { ($0.appBundleID ?? $0.appName) == key }?.appName ?? key
    }

    /// "BenQ at 55% · Music 32% · Movie mode: IINA", for the save box and Settings.
    func summary(of scene: AudioScene) -> String {
        var parts: [String] = []
        if let uid = scene.outputUID {
            parts.append(sceneDeviceName(uid) + (scene.outputLevel.map { " at \(Self.percent($0))" } ?? ""))
        }
        if let uid = scene.inputUID { parts.append("Mic: \(sceneDeviceName(uid))") }
        let apps = scene.apps.map { (name: sceneAppName($0.key), state: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for app in apps where app.state.isMuted || app.state.volume < 0.995 || !app.state.deviceVolumes.isEmpty {
            let level = app.state.isMuted ? "muted" : app.state.deviceVolumes.isEmpty ? Self.percent(app.state.volume) : "set per device"
            parts.append("\(app.name) \(level)")
        }
        let movie = apps.filter(\.state.movieMode).map(\.name)
        if !movie.isEmpty { parts.append("Movie mode: \(movie.joined(separator: ", "))") }
        return parts.isEmpty ? "All apps at 100%" : parts.joined(separator: " · ")
    }

    private static func percent(_ level: Float) -> String { "\(Int((level * 100).rounded()))%" }
    private static let sceneLog = Logger(subsystem: "com.ashik.audiorouter", category: "scenes")
}
