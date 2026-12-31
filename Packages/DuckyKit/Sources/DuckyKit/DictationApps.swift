import Foundation

/// Dictation apps and AI assistants with voice input. They use the mic to type or to talk to an
/// assistant, not to someone, so by default their mic use doesn't count as a call (other apps
/// aren't lowered). The user's own
/// "Starts a call" choice in Settings › Volume always wins (`AppSettings.triggersCall`).
public enum DictationApps {
    /// Known apps by bundle ID (compared case-insensitively).
    public static let bundleIDs: Set<String> = [
        "anomaly.hex",                   // Hex
        "com.superduper.superwhisper",   // Superwhisper
        "com.prakashjoshipax.voiceink",  // VoiceInk
        "com.goodsnooze.macwhisper",     // MacWhisper
        "com.electron.wispr-flow",       // Wispr Flow
        "com.anthropic.claudefordesktop", // Claude
        "com.openai.chat",               // ChatGPT
    ]

    /// Words in an app's name that mark a dictation tool we don't know by bundle ID.
    static let nameWords = ["whisper", "dictation", "dictate"]

    public static func contains(appKey: String, name: String?) -> Bool {
        if bundleIDs.contains(appKey.lowercased()) { return true }
        guard let name = name?.lowercased() else { return false }
        return nameWords.contains { name.contains($0) }
    }
}
