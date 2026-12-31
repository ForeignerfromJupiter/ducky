import Foundation
import Observation
import os

/// Loads and saves `AppSettings` as JSON in Application Support. Every mutation goes through
/// `update(_:)`, which writes the file atomically only when something actually changed.
@MainActor
@Observable
public final class SettingsStore {
    public private(set) var settings: AppSettings
    /// The last load/save problem, for display; nil when healthy.
    public private(set) var lastError: String?
    public let fileURL: URL

    /// ~/Library/Application Support/AudioRouter/settings.json
    public nonisolated static var defaultFileURL: URL {
        URL.applicationSupportDirectory
            .appending(path: "AudioRouter", directoryHint: .isDirectory)
            .appending(path: "settings.json", directoryHint: .notDirectory)
    }

    public init(fileURL: URL = SettingsStore.defaultFileURL) {
        self.fileURL = fileURL
        let (settings, error) = Self.load(from: fileURL)
        self.settings = settings
        self.lastError = error
        // Files from before priority lists existed get lists built from their device records
        // (saved only if that changed anything).
        update { DevicePriority.normalize(&$0) }
    }

    // MARK: Mutations

    public func update(_ change: (inout AppSettings) -> Void) {
        var copy = settings
        change(&copy)
        guard copy != settings else { return }
        settings = copy
        save()
    }

    /// Remembers every device currently connected (name, model, directions) without touching
    /// the user's hide/rename choices, and adds new devices to the priority lists.
    public func recordSeen(_ devices: [AudioDevice]) {
        update { settings in
            for device in devices {
                if var record = settings.devices[device.uid] {
                    record.observe(device)
                    settings.devices[device.uid] = record
                } else {
                    settings.devices[device.uid] = DeviceRecord(device: device)
                }
            }
            DevicePriority.normalize(&settings)
        }
    }

    /// Remembers apps seen playing or using the mic (not background processes), for Settings.
    public func recordSeenApps(_ clients: [AudioClient]) {
        let seen = clients.filter { !$0.isBackground }.map { ($0.appBundleID ?? $0.appName, $0.appName) }
        guard seen.contains(where: { settings.knownApps[$0.0] != $0.1 }) else { return }
        update { settings in
            for (key, name) in seen { settings.knownApps[key] = name }
        }
    }

    /// Forgets an app's volume, mute and call settings.
    public func resetApp(_ appKey: String) {
        update { settings in
            settings.appVolumes[appKey] = nil
            settings.appDeviceVolumes = settings.appDeviceVolumes.filter { !$0.key.hasPrefix(appKey + "|") }
            settings.mutedApps.remove(appKey)
            settings.movieModeApps.remove(appKey)
            settings.appOutputs[appKey] = nil
            settings.callTriggerExclusions.remove(appKey)
            settings.callTriggerInclusions.remove(appKey)
            settings.neverLowerApps.remove(appKey)
        }
    }

    /// nil returns the device to its automatic icon.
    public func setIcon(_ icon: DeviceIcon?, uid: String) {
        update { $0.devices[uid, default: DeviceRecord(lastKnownName: uid)].icon = icon }
    }

    /// Volume 1.0 (100%) removes the entry, so the app goes back to being untouched. With a
    /// device, sets the app's volume on that device only (for apps playing on several devices).
    public func setAppVolume(_ volume: Float, appKey: String, deviceUID: String? = nil) {
        let clamped = min(max(volume, 0), 1)
        update { settings in
            if let deviceUID {
                let key = TapSpec.key(appKey: appKey, deviceUID: deviceUID)
                // Equal to the app-wide volume → no override needed.
                let appWide = settings.appVolumes[appKey] ?? 1
                settings.appDeviceVolumes[key] = abs(clamped - appWide) < 0.005 ? nil : clamped
            } else {
                settings.appVolumes[appKey] = clamped >= 0.995 ? nil : clamped
                // An app-wide change replaces per-device ones.
                settings.appDeviceVolumes = settings.appDeviceVolumes.filter { !$0.key.hasPrefix(appKey + "|") }
            }
        }
    }

    public func setAppMuted(_ muted: Bool, appKey: String) {
        update { settings in
            if muted { settings.mutedApps.insert(appKey) } else { settings.mutedApps.remove(appKey) }
        }
    }

    /// The output an app plays on instead of the Mac's; nil: the same as everything else.
    public func setAppOutput(_ uid: String?, appKey: String) {
        update { settings in settings.appOutputs[appKey] = uid }
    }

    /// Everything now plays on `uid`, so apps sent there have nothing special about them any more.
    public func clearAppOutputs(to uid: String) {
        guard settings.appOutputs.values.contains(uid) else { return }
        update { settings in settings.appOutputs = settings.appOutputs.filter { $0.value != uid } }
    }

    public func setMovieMode(_ on: Bool, appKey: String) {
        update { settings in
            if on { settings.movieModeApps.insert(appKey) } else { settings.movieModeApps.remove(appKey) }
        }
    }

    /// Adds the scene, or gives its setup to the one that already has that name. Returns its id. The saved
    /// setup is the one in use, so it becomes the last scene used.
    @discardableResult
    public func saveScene(_ scene: AudioScene) -> UUID {
        var id = scene.id
        update { settings in
            if let index = settings.scenes.firstIndex(where: { $0.name.localizedCaseInsensitiveCompare(scene.name) == .orderedSame }) {
                settings.scenes[index].takeSetup(from: scene)
                id = settings.scenes[index].id
            } else {
                settings.scenes.append(scene)
            }
            settings.lastSceneID = id
        }
        return id
    }

    public func setLastScene(_ id: UUID) { update { $0.lastSceneID = id } }

    public func updateScene(_ id: UUID, _ change: (inout AudioScene) -> Void) {
        update { settings in
            guard let index = settings.scenes.firstIndex(where: { $0.id == id }) else { return }
            change(&settings.scenes[index])
        }
    }

    public func deleteScene(_ id: UUID) {
        update { settings in
            settings.scenes.removeAll { $0.id == id }
            if settings.lastSceneID == id { settings.lastSceneID = nil }
        }
    }

    public func moveScenes(fromOffsets: IndexSet, toOffset: Int) {
        update { settings in
            let moved = fromOffsets.map { settings.scenes[$0] }
            let target = toOffset - fromOffsets.count { $0 < toOffset }
            settings.scenes = settings.scenes.enumerated().filter { !fromOffsets.contains($0.offset) }.map(\.element)
            settings.scenes.insert(contentsOf: moved, at: target)
        }
    }

    public func setLowerOthersDuringCalls(_ value: Bool) { update { $0.lowerOthersDuringCalls = value } }
    public func setDuckLevel(_ value: Float) { update { $0.duckLevel = min(max(value, 0), 1) } }
    public func setCallEndGrace(_ seconds: Double) { update { $0.callEndGraceSeconds = min(max(seconds, 0), 60) } }

    /// Whether this app's mic use counts as a call. Stored as an explicit choice, so it wins over
    /// the dictation-app default either way.
    public func setTriggersCall(_ triggers: Bool, appKey: String) {
        update { settings in
            if triggers {
                settings.callTriggerExclusions.remove(appKey)
                settings.callTriggerInclusions.insert(appKey)
            } else {
                settings.callTriggerExclusions.insert(appKey)
                settings.callTriggerInclusions.remove(appKey)
            }
        }
    }

    /// Whether this app is lowered when a call starts.
    public func setLowersDuringCalls(_ lowers: Bool, appKey: String) {
        update { settings in
            if lowers { settings.neverLowerApps.remove(appKey) } else { settings.neverLowerApps.insert(appKey) }
        }
    }

    public func setCheckForUpdates(_ value: Bool) { update { $0.checkForUpdates = value } }
    public func setInstallUpdatesAutomatically(_ value: Bool) { update { $0.installUpdatesAutomatically = value } }
    public func setCallSwitchMode(_ mode: CallSwitchMode) { update { $0.callSwitchMode = mode } }

    /// Locks to the given devices (the current ones), or unlocks.
    public func setLock(_ locked: Bool, outputUID: String?, inputUID: String?) {
        update { settings in
            settings.lockDevices = locked
            settings.lockedOutputUID = locked ? outputUID : nil
            settings.lockedInputUID = locked ? inputUID : nil
        }
    }

    /// While locked, choosing a device in Ducky moves the lock to it.
    public func moveLock(to uid: String, direction: DeviceDirection) {
        update { settings in
            guard settings.lockDevices else { return }
            if direction == .output { settings.lockedOutputUID = uid } else { settings.lockedInputUID = uid }
        }
    }

    public func setShowBrowserTabs(_ value: Bool) {
        update { $0.showBrowserTabs = value }
    }

    public func setAutoSwitch(_ value: Bool) {
        update { $0.autoSwitch = value }
    }

    public func setMicFollowsOutput(_ value: Bool) {
        update { $0.micFollowsOutput = value }
    }

    public func setHeadsetMicOnlyForCalls(_ value: Bool) { update { $0.headsetMicOnlyForCalls = value } }
    public func setVolumeKeysControlDisplay(_ value: Bool) { update { $0.volumeKeysControlDisplay = value } }
    public func setLowerWhenHeadphonesDisconnect(_ value: Bool) { update { $0.lowerWhenHeadphonesDisconnect = value } }
    public func setHeadphonesDisconnectLevel(_ value: Float) { update { $0.headphonesDisconnectLevel = min(max(value, 0), 1) } }

    /// Applies a drag in the Settings list (which hides hidden devices) to the stored list.
    public func movePriority(_ direction: DeviceDirection, visible: [String], fromOffsets: IndexSet, toOffset: Int) {
        update { settings in
            let moved = DevicePriority.move(visible: visible, fromOffsets: fromOffsets, toOffset: toOffset, in: settings.priority(for: direction))
            settings.setPriority(moved, for: direction)
        }
    }

    /// `hidden == nil` returns the device to the default rule.
    public func setHidden(_ hidden: Bool?, uid: String) {
        update { $0.devices[uid, default: DeviceRecord(lastKnownName: uid)].hidden = hidden }
    }

    /// Blank or whitespace-only names clear the custom name.
    public func setCustomName(_ name: String?, uid: String) {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        update { $0.devices[uid, default: DeviceRecord(lastKnownName: uid)].customName = (trimmed?.isEmpty ?? true) ? nil : trimmed }
    }

    /// Clears hide/rename/icon choices for a device.
    public func resetOverrides(uid: String) {
        update { settings in
            settings.devices[uid]?.hidden = nil
            settings.devices[uid]?.customName = nil
            settings.devices[uid]?.icon = nil
        }
    }

    /// Removes a disconnected device's record and its place in the priority lists.
    public func forget(uid: String) {
        update { settings in
            settings.devices[uid] = nil
            DevicePriority.normalize(&settings)
        }
    }

    public func setAlertSoundsFollowOutput(_ value: Bool) {
        update { $0.alertSoundsFollowOutput = value }
    }

    // MARK: Persistence

    private func save() {
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Self.encoder.encode(settings).write(to: fileURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Could not save settings: \(error.localizedDescription)"
            Logger(subsystem: "com.ashik.audiorouter", category: "settings").error("save failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return encoder
    }

    /// Missing file → defaults. Unreadable/corrupt file → moved aside as
    /// `settings.corrupt-<timestamp>.json` and defaults used, so the user's data isn't overwritten silently.
    nonisolated static func load(from url: URL) -> (AppSettings, String?) {
        guard FileManager.default.fileExists(atPath: url.path(percentEncoded: false)) else {
            return (AppSettings(), nil)
        }
        do {
            let data = try Data(contentsOf: url)
            return (try JSONDecoder().decode(AppSettings.self, from: data), nil)
        } catch {
            let stamp = Int(Date().timeIntervalSince1970)
            let backup = url.deletingPathExtension().appendingPathExtension("corrupt-\(stamp).json")
            try? FileManager.default.moveItem(at: url, to: backup)
            return (AppSettings(), "Settings file was unreadable and was moved to \(backup.lastPathComponent).")
        }
    }
}
