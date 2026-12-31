/// A process currently playing or recording audio, attributed to the app the user knows.
public struct AudioClient: Identifiable, Hashable, Sendable {
    public var id: UInt32 { objectID }
    /// Transient Core Audio process object ID.
    public let objectID: UInt32
    public let pid: Int32
    /// The audio process's own bundle ID (may be a helper, e.g. com.brave.Browser.helper).
    public let bundleID: String?
    /// The owning app's bundle ID (e.g. com.brave.Browser), if found.
    public let appBundleID: String?
    public let appName: String
    /// Path of the owning app bundle, for its icon.
    public let appPath: String?
    public let isPlaying: Bool
    public let isRecording: Bool
    /// A system or background process (e.g. CoreSpeech for Siri), not an app the user runs.
    /// Hidden in the popover; still shown by the CLI.
    public let isBackground: Bool
    /// Devices it's playing to / recording from. Can be empty when the HAL doesn't say.
    public let outputDeviceUIDs: [String]
    public let inputDeviceUIDs: [String]

    public init(
        objectID: UInt32 = 0,
        pid: Int32,
        bundleID: String? = nil,
        appBundleID: String? = nil,
        appName: String,
        appPath: String? = nil,
        isPlaying: Bool = false,
        isRecording: Bool = false,
        isBackground: Bool = false,
        outputDeviceUIDs: [String] = [],
        inputDeviceUIDs: [String] = []
    ) {
        self.objectID = objectID
        self.pid = pid
        self.bundleID = bundleID
        self.appBundleID = appBundleID
        self.appName = appName
        self.appPath = appPath
        self.isPlaying = isPlaying
        self.isRecording = isRecording
        self.isBackground = isBackground
        self.outputDeviceUIDs = outputDeviceUIDs
        self.inputDeviceUIDs = inputDeviceUIDs
    }

    /// What Ducky calls the app in its settings: its bundle ID, or its name when it has none.
    public var appKey: String { appBundleID ?? appName }

    /// The same app heard on another output.
    public func playing(on outputUID: String) -> AudioClient {
        AudioClient(objectID: objectID, pid: pid, bundleID: bundleID, appBundleID: appBundleID, appName: appName, appPath: appPath,
                    isPlaying: isPlaying, isRecording: isRecording, isBackground: isBackground,
                    outputDeviceUIDs: [outputUID], inputDeviceUIDs: inputDeviceUIDs)
    }
}

/// One app's activity on a device, merged across its processes (e.g. several browser helpers).
public struct AppActivity: Identifiable, Hashable, Sendable {
    public var id: String { key }
    /// appBundleID, or the name when there's no bundle ID.
    public let key: String
    public let name: String
    public let appPath: String?
    /// Every device the app is playing to / recording from (across all its processes).
    public let outputDeviceUIDs: Set<String>
    public let inputDeviceUIDs: Set<String>

    public init(key: String, name: String, appPath: String?, outputDeviceUIDs: Set<String> = [], inputDeviceUIDs: Set<String> = []) {
        self.key = key
        self.name = name
        self.appPath = appPath
        self.outputDeviceUIDs = outputDeviceUIDs
        self.inputDeviceUIDs = inputDeviceUIDs
    }

    /// Whether tab details can be read for this app (a supported Chromium browser).
    public var isSupportedBrowser: Bool { SupportedBrowsers.bundleIDs.contains(key) }
}

public enum AppActivityList {
    /// Apps playing on (`.output`) or recording from (`.input`) the device `uid`, sorted by name.
    /// A client that doesn't report its devices is attributed to the current default.
    /// Background processes (e.g. CoreSpeech) are left out.
    public static func apps(on uid: String, direction: DeviceDirection, snapshot: AudioSnapshot) -> [AppActivity] {
        func devices(_ client: AudioClient, _ direction: DeviceDirection) -> [String] {
            let reported = direction == .output ? client.outputDeviceUIDs : client.inputDeviceUIDs
            if !reported.isEmpty { return reported }
            return snapshot.defaultUID(for: direction.role).map { [$0] } ?? []
        }
        var byKey: [String: (name: String, path: String?, outputs: Set<String>, inputs: Set<String>, onThisDevice: Bool)] = [:]
        for client in snapshot.clients where !client.isBackground && (client.isPlaying || client.isRecording) {
            let key = client.appBundleID ?? client.appName
            var entry = byKey[key] ?? (client.appName, client.appPath, [], [], false)
            if client.isPlaying { entry.outputs.formUnion(devices(client, .output)) }
            if client.isRecording { entry.inputs.formUnion(devices(client, .input)) }
            let active = direction == .output ? client.isPlaying : client.isRecording
            if active, devices(client, direction).contains(uid) { entry.onThisDevice = true }
            byKey[key] = entry
        }
        return byKey
            .filter { $0.value.onThisDevice }
            .map { AppActivity(key: $0.key, name: $0.value.name, appPath: $0.value.path, outputDeviceUIDs: $0.value.outputs, inputDeviceUIDs: $0.value.inputs) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

/// Decides which of a browser's tabs to show under which device. Core Audio only knows the
/// browser's devices, not each tab's, so this uses how browsers route audio: ordinary pages
/// (YouTube, music) always play on the system output; only call apps (Meet, web Zoom) can pick a
/// specific device. Chromium also labels a tab in a call only as "recording", never "playing",
/// so recording tabs count as audible.
public enum BrowserTabPlacement {
    public static func tabs(_ tabs: [BrowserTab], for app: AppActivity, on uid: String, direction: DeviceDirection, defaultUID: String?) -> [BrowserTab] {
        switch direction {
        case .input:
            return tabs.filter(\.isRecording)
        case .output:
            let audible = tabs.filter { $0.isPlaying || $0.isRecording }
            // Playing on one device (or we can't tell which is the default): every audible tab is there.
            guard app.outputDeviceUIDs.count > 1, let defaultUID, app.outputDeviceUIDs.contains(defaultUID) else { return audible }
            let calls = audible.filter(\.isRecording)
            let media = audible.filter { !$0.isRecording }
            if uid == defaultUID {
                // Media follows the system output; a call is here too only if it isn't elsewhere.
                return media
            }
            return calls
        }
    }
}
