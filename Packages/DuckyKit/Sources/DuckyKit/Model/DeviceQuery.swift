import Foundation

/// Resolves a user-typed device reference (UID, name, or part of a name) — used by the CLI.
public enum DeviceQuery {
    public enum Result: Equatable, Sendable {
        case found(AudioDevice)
        case notFound
        case ambiguous([AudioDevice])
    }

    /// Match order: exact UID, then case-insensitive exact name, then a unique
    /// case-insensitive substring of the name. Only devices usable for `role` are considered.
    public static func resolve(_ query: String, in devices: [AudioDevice], for role: DefaultDeviceRole) -> Result {
        let candidates = devices.filter { $0.canBeDefault(for: role) }
        if let exact = candidates.first(where: { $0.uid == query }) {
            return .found(exact)
        }
        let byName = candidates.filter { $0.name.compare(query, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame }
        if byName.count == 1 { return .found(byName[0]) }
        if byName.count > 1 { return .ambiguous(byName) }
        let partial = candidates.filter { $0.name.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        switch partial.count {
        case 0: return .notFound
        case 1: return .found(partial[0])
        default: return .ambiguous(partial)
        }
    }
}
