/// Which outputs get one of the menu's round buttons; the rest are behind "+N".
public enum MenuOutputs {
    /// Up to four outputs: all of them. More: three (the one in use, where a call could move, then the
    /// highest in the Output list), in the list's order, so the fourth button can say how many are left.
    public static func buttons(_ entries: [DeviceEntry], priority: [String], callTarget: String? = nil) -> (shown: [DeviceEntry], more: Int) {
        guard entries.count > 4 else { return (entries, 0) }
        func rank(_ item: (offset: Int, element: DeviceEntry)) -> (Int, Int) {
            let entry = item.element
            return (entry.isActive ? -2 : entry.uid == callTarget ? -1 : priority.firstIndex(of: entry.uid) ?? .max, item.offset)
        }
        let shown = Set(entries.enumerated().sorted { rank($0) < rank($1) }.prefix(3).map(\.element.uid))
        return (entries.filter { shown.contains($0.uid) }, entries.count - shown.count)
    }

    /// A name short enough for a button: "MacBook Pro Speakers" → "MacBook", "WH-1000XM6" → "XM6",
    /// "BenQ PD2706QN" → "BenQ".
    public static func shortName(_ name: String) -> String {
        for mac in ["MacBook", "iMac", "Mac mini", "Mac Studio"] where name.hasPrefix(mac) { return mac }
        for sony in ["WH-1000", "WF-1000"] where name.hasPrefix(sony) && name.count > sony.count { return String(name.dropFirst(sony.count)) }
        var words = name.split(separator: " ")
        // A model number says nothing the brand doesn't.
        while words.count > 1, let last = words.last, last.count >= 5, last.contains(where: \.isNumber), last.contains(where: \.isLetter),
              !last.contains(where: \.isLowercase) { words.removeLast() }
        return words.joined(separator: " ")
    }

    /// Short names for a list to choose from. Two that would read the same (a pair of Dell monitors) keep their full names.
    public static func names(_ entries: [DeviceEntry]) -> [String: String] {
        let count = Dictionary(grouping: entries) { shortName($0.displayName) }.mapValues(\.count)
        return Dictionary(entries.map { entry in
            let short = shortName(entry.displayName)
            return (entry.uid, count[short] == 1 ? short : entry.displayName)
        }, uniquingKeysWith: { first, _ in first })
    }

    /// "Brave Browser" → "Brave", so there's room for the tab's name.
    public static func appName(_ name: String) -> String {
        name.count > 8 && name.hasSuffix(" Browser") ? String(name.dropLast(8)) : name
    }
}
