import Foundation

/// A browser tab that is playing audio or using the microphone.
public struct BrowserTab: Hashable, Sendable, Identifiable {
    public var id: String { title }
    public let title: String
    public let isPlaying: Bool
    public let isRecording: Bool

    public init(title: String, isPlaying: Bool = false, isRecording: Bool = false) {
        self.title = title
        self.isPlaying = isPlaying
        self.isRecording = isRecording
    }
}

/// Chromium-based browsers whose tab strip announces audio/mic state to Accessibility.
public enum SupportedBrowsers {
    public static let bundleIDs: Set<String> = [
        "com.brave.Browser",
        "com.brave.Browser.beta",
        "com.brave.Browser.nightly",
        "com.google.Chrome",
        "com.google.Chrome.beta",
        "com.google.Chrome.canary",
        "com.microsoft.edgemac",
        "company.thebrowser.Browser",
        "com.vivaldi.Vivaldi",
        "com.operasoftware.Opera",
        "org.chromium.Chromium",
    ]
}

/// Parses Chromium tab accessibility labels, which append the tab's states to its title,
/// separated by " - ": "YouTube Music - Audio playing", "Meet - abc - Camera and microphone
/// recording - Memory usage - 581 MB" (Brave adds memory usage after the state).
public enum BrowserTabParser {
    static let playingStates: Set<String> = ["audio playing"]
    static let recordingStates: Set<String> = [
        "camera or microphone recording",
        "camera and microphone recording",
        "microphone recording",
        "microphone in use",
    ]
    /// Other states Chromium appends; they end the title but aren't reported.
    static let otherStates: Set<String> = [
        "audio muted", "camera recording", "tab content shared", "sharing this tab",
        "bluetooth device connected", "usb device connected", "serial port connected", "memory usage",
        "pinned", "crashed", "network error",
    ]

    /// Returns the tab if the label carries an audio or microphone state; nil otherwise.
    public static func parse(_ label: String) -> BrowserTab? {
        let segments = label.trimmingCharacters(in: .whitespacesAndNewlines).components(separatedBy: " - ")
        // The title is everything before the first segment that is a known state. Titles may
        // contain " - " themselves, so only exact state names count.
        guard let firstState = segments.indices.dropFirst().first(where: { isState(segments[$0]) }) else { return nil }
        let states = segments[firstState...].map { $0.trimmingCharacters(in: .whitespaces).lowercased() }
        let playing = states.contains { playingStates.contains($0) }
        let recording = states.contains { recordingStates.contains($0) }
        let title = segments[..<firstState].joined(separator: " - ").trimmingCharacters(in: .whitespaces)
        guard playing || recording, !title.isEmpty else { return nil }
        return BrowserTab(title: title, isPlaying: playing, isRecording: recording)
    }

    static func isState(_ segment: String) -> Bool {
        let s = segment.trimmingCharacters(in: .whitespaces).lowercased()
        return playingStates.contains(s) || recordingStates.contains(s) || otherStates.contains(s)
    }

    /// Whether a label mentions audio/mic state at all (used to keep diagnostics free of other tab titles).
    static func mentionsMedia(_ label: String) -> Bool {
        let l = label.lowercased()
        return ["audio", "microphone", "recording", "camera"].contains { l.contains($0) }
    }

    /// De-duplicates tabs found through several attributes/elements, merging their states.
    public static func merge(_ tabs: [BrowserTab]) -> [BrowserTab] {
        var order: [String] = []
        var byTitle: [String: BrowserTab] = [:]
        for tab in tabs {
            if let existing = byTitle[tab.title] {
                byTitle[tab.title] = BrowserTab(title: tab.title, isPlaying: existing.isPlaying || tab.isPlaying, isRecording: existing.isRecording || tab.isRecording)
            } else {
                order.append(tab.title)
                byTitle[tab.title] = tab
            }
        }
        return order.compactMap { byTitle[$0] }
    }
}
