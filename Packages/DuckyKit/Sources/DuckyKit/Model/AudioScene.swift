import Foundation

/// A saved setup the user can bring back in one click: the output and its volume, and every app's own
/// volume, mute and Movie mode. New properties must be optional, so older files keep loading.
public struct AudioScene: Codable, Equatable, Identifiable, Sendable {
    /// One app's settings in a scene.
    public struct AppState: Codable, Equatable, Sendable {
        public var volume: Float
        public var isMuted: Bool
        public var movieMode: Bool
        /// Volumes on single devices, by device UID (see `AppSettings.appDeviceVolumes`).
        public var deviceVolumes: [String: Float]
        /// The app's own output (`AppSettings.appOutputs`); nil: the same as everything else.
        public var outputUID: String?

        public init(volume: Float = 1, isMuted: Bool = false, movieMode: Bool = false, deviceVolumes: [String: Float] = [:], outputUID: String? = nil) {
            self.volume = volume
            self.isMuted = isMuted
            self.movieMode = movieMode
            self.deviceVolumes = deviceVolumes
            self.outputUID = outputUID
        }

        init(appKey: String, settings: AppSettings) {
            let prefix = TapSpec.key(appKey: appKey, deviceUID: "")
            self.init(volume: settings.appVolumes[appKey] ?? 1, isMuted: settings.mutedApps.contains(appKey),
                      movieMode: settings.movieModeApps.contains(appKey),
                      deviceVolumes: Dictionary(uniqueKeysWithValues: settings.appDeviceVolumes
                        .filter { $0.key.hasPrefix(prefix) }.map { (String($0.key.dropFirst(prefix.count)), $0.value) }),
                      outputUID: settings.appOutputs[appKey])
        }

        /// Playing untouched: 100%, not muted, no Movie mode.
        public var isDefault: Bool { self == AppState() }

        func isClose(to other: AppState) -> Bool {
            isMuted == other.isMuted && movieMode == other.movieMode && outputUID == other.outputUID && abs(volume - other.volume) < 0.005
                && deviceVolumes.keys == other.deviceVolumes.keys
                && deviceVolumes.allSatisfy { abs($0.value - (other.deviceVolumes[$0.key] ?? 0)) < 0.005 }
        }
    }

    public var id: UUID
    public var name: String
    /// SF Symbol name.
    public var symbol: String
    public var outputUID: String?
    /// 0…1. nil when the output had no volume or was muted: the volume is then left as it is.
    public var outputLevel: Float?
    /// Only set when the user had picked a mic themselves; nil leaves it to the usual rules.
    public var inputUID: String?
    /// Every app Ducky knew when the scene was saved, also those at 100%. Apps it met later aren't
    /// touched, so none of them can suddenly get loud.
    public var apps: [String: AppState]

    public init(id: UUID = UUID(), name: String, symbol: String? = nil, outputUID: String? = nil, outputLevel: Float? = nil,
                inputUID: String? = nil, apps: [String: AppState] = [:]) {
        self.id = id
        self.name = name
        self.symbol = symbol ?? Self.suggestedSymbol(for: name)
        self.outputUID = outputUID
        self.outputLevel = outputLevel
        self.inputUID = inputUID
        self.apps = apps
    }

    /// The setup in use right now.
    public init(capturing name: String, snapshot: AudioSnapshot, outputVolume: OutputVolume?, settings: AppSettings, mic context: MicContext = MicContext()) {
        var appKeys = Set(settings.knownApps.keys).union(settings.appVolumes.keys).union(settings.mutedApps).union(settings.movieModeApps).union(settings.appOutputs.keys)
        for key in settings.appDeviceVolumes.keys {
            if let appKey = key.split(separator: "|").first { appKeys.insert(String(appKey)) }
        }
        // With "mic follows the sound" the mic belongs to the scene only if it isn't the one Ducky picks.
        let automaticMic = settings.autoSwitch && settings.micFollowsOutput
            ? DevicePriority.micForOutput(snapshot.defaultOutputUID, snapshot: snapshot, settings: settings, context: context)?.uid : nil
        self.init(name: name, outputUID: snapshot.defaultOutputUID,
                  outputLevel: outputVolume?.isMuted == true ? nil : outputVolume?.level,
                  inputUID: snapshot.defaultInputUID == automaticMic ? nil : snapshot.defaultInputUID,
                  apps: Dictionary(uniqueKeysWithValues: appKeys.map { ($0, AppState(appKey: $0, settings: settings)) }))
    }

    /// Takes over another scene's setup, keeping this one's identity, name and icon.
    public mutating func takeSetup(from other: AudioScene) {
        outputUID = other.outputUID
        outputLevel = other.outputLevel
        inputUID = other.inputUID
        apps = other.apps
    }

    /// Writes the scene's app volumes, mutes and Movie mode into the settings.
    public func applyApps(to settings: inout AppSettings) {
        for (appKey, app) in apps {
            settings.appVolumes[appKey] = app.volume >= 0.995 ? nil : app.volume
            if app.isMuted { settings.mutedApps.insert(appKey) } else { settings.mutedApps.remove(appKey) }
            settings.appOutputs[appKey] = app.outputUID
            if app.movieMode { settings.movieModeApps.insert(appKey) } else { settings.movieModeApps.remove(appKey) }
            let prefix = TapSpec.key(appKey: appKey, deviceUID: "")
            settings.appDeviceVolumes = settings.appDeviceVolumes.filter { !$0.key.hasPrefix(prefix) }
            for (deviceUID, volume) in app.deviceVolumes {
                settings.appDeviceVolumes[TapSpec.key(appKey: appKey, deviceUID: deviceUID)] = volume
            }
        }
    }

    /// Whether the scene is still what's set. The output volume doesn't count: turning it up a little
    /// is part of listening, not leaving the scene.
    public func matches(snapshot: AudioSnapshot, settings: AppSettings) -> Bool {
        (outputUID == nil || outputUID == snapshot.defaultOutputUID)
            && (inputUID == nil || inputUID == snapshot.defaultInputUID)
            && apps.allSatisfy { AppState(appKey: $0.key, settings: settings).isClose(to: $0.value) }
    }

    /// Icons to choose from; `suggestedSymbol` picks one from the name.
    public static let symbols = ["slider.horizontal.3", "briefcase", "film", "moon", "music.note", "phone", "headphones", "gamecontroller", "book", "sun.max", "house", "star"]

    public static func suggestedSymbol(for name: String) -> String {
        let words = Set(name.lowercased().split { !$0.isLetter }.map(String.init))
        let hints: [(String, Set<String>)] = [
            ("briefcase", ["work", "office", "desk", "job"]),
            ("film", ["film", "films", "movie", "movies", "video", "tv", "cinema", "show"]),
            ("moon", ["night", "sleep", "bed", "late", "quiet"]),
            ("music.note", ["music", "party", "songs"]),
            ("phone", ["call", "calls", "meeting", "meetings", "meet"]),
            ("headphones", ["focus", "headphones", "deep"]),
            ("gamecontroller", ["game", "games", "gaming"]),
            ("book", ["read", "reading", "study"]),
            ("sun.max", ["morning", "day"]),
            ("house", ["home"]),
        ]
        return hints.first { !$0.1.isDisjoint(with: words) }?.0 ?? symbols[0]
    }
}
