import Foundation

/// Pure rules for the Output and Input priority lists: where new devices go, which connected
/// device is preferred, and reordering. No Core Audio calls — fully unit-tested.
public enum DevicePriority {
    /// Where a device lands when first seen (lower = more preferred).
    /// Output: aux headphones, Bluetooth, USB, displays, AirPlay, built-in speakers, other, virtual.
    /// Input: Bluetooth headset mics, USB mics, built-in mic, other, iPhone/virtual.
    public static func defaultRank(uid: String, transport: TransportType?, direction: DeviceDirection) -> Int {
        switch direction {
        case .output:
            if transport == .builtIn && uid.localizedCaseInsensitiveContains("Headphone") { return 0 }
            switch transport {
            case .bluetooth, .bluetoothLE: return 1
            case .usb: return 2
            case .displayPort, .hdmi, .thunderbolt, .pci, .fireWire, .avb: return 3
            case .airPlay: return 4
            case .builtIn: return 5
            case .virtual, .continuityCaptureWired, .continuityCaptureWireless: return 7
            case .aggregate, .unknown, nil: return 6
            }
        case .input:
            switch transport {
            case .bluetooth, .bluetoothLE: return 0
            case .usb: return 1
            case .builtIn: return 2
            case .virtual, .continuityCaptureWired, .continuityCaptureWireless: return 4
            default: return 3
            }
        }
    }

    /// Adds every remembered device that's missing from a priority list at its default-rank
    /// position, and drops UIDs that no longer have a record. Existing order is never changed.
    public static func normalize(_ settings: inout AppSettings) {
        for direction in DeviceDirection.allCases {
            func rank(_ uid: String) -> Int {
                defaultRank(uid: uid, transport: settings.devices[uid]?.transport, direction: direction)
            }
            var list = settings.priority(for: direction).filter { settings.devices[$0] != nil }
            var seen = Set(list)
            let missing = settings.devices
                .filter { uid, record in !seen.contains(uid) && record.has(direction) }
                .map(\.key)
                .sorted { a, b in
                    let ra = rank(a), rb = rank(b)
                    if ra != rb { return ra < rb }
                    let na = settings.devices[a]?.lastKnownName ?? a, nb = settings.devices[b]?.lastKnownName ?? b
                    let byName = na.localizedStandardCompare(nb)
                    return byName == .orderedSame ? a < b : byName == .orderedAscending
                }
            for uid in missing {
                let r = rank(uid)
                let index = list.firstIndex { rank($0) > r } ?? list.endIndex
                list.insert(uid, at: index)
                seen.insert(uid)
            }
            if list != settings.priority(for: direction) {
                settings.setPriority(list, for: direction)
            }
        }
    }

    /// The connected, visible device that should be the default for `direction`: the first in
    /// the priority list; devices not in the list (not yet recorded) follow by default rank.
    public static func preferredDevice(for direction: DeviceDirection, snapshot: AudioSnapshot, settings: AppSettings) -> AudioDevice? {
        let list = settings.priority(for: direction)
        let position = Dictionary(list.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return snapshot.devices
            .filter { $0.canBeDefault(for: direction.role) && !DeviceCatalog.isHidden($0, settings: settings) }
            .min { a, b in
                let pa = position[a.uid] ?? list.count + defaultRank(uid: a.uid, transport: a.transport, direction: direction)
                let pb = position[b.uid] ?? list.count + defaultRank(uid: b.uid, transport: b.transport, direction: direction)
                return pa != pb ? pa < pb : a.uid < b.uid
            }
    }

    /// The mic to use while `outputUID` is the output (`AppSettings.micFollowsOutput`):
    /// 1. the output device's own mic (a headset that is one device with both directions);
    /// 2. its other half (Bluetooth headsets on macOS 27 are `<MAC>:output` + `<MAC>:input`);
    ///    with `headsetMicOnlyForCalls`, a Bluetooth headset's mic only while a call is on (or when
    ///    there's no other usable mic), since using it drops the headset to call quality;
    /// 3. otherwise the preferred mic that isn't a Bluetooth headset's, since a headset's mic is
    ///    no use while the sound plays elsewhere (and switches the headset to call audio);
    /// 4. failing that, the preferred mic.
    public static func micForOutput(_ outputUID: String?, snapshot: AudioSnapshot, settings: AppSettings, context: MicContext = MicContext()) -> AudioDevice? {
        var notHeadsets = snapshot
        notHeadsets.devices = snapshot.devices.filter { !$0.isBluetooth && !(context.lidClosed && $0.uid == builtInMicUID) }
        let otherMic = preferredDevice(for: .input, snapshot: notHeadsets, settings: settings)
        if let headsetMic = headsetMic(of: outputUID, snapshot: snapshot, settings: settings) {
            let avoid = settings.headsetMicOnlyForCalls && !context.isOnCall && headsetMic.isBluetooth
            return avoid ? otherMic ?? headsetMic : headsetMic
        }
        return otherMic ?? preferredDevice(for: .input, snapshot: snapshot, settings: settings)
    }

    /// The Mac's own mic, which hears nothing while the lid is closed.
    static let builtInMicUID = "BuiltInMicrophoneDevice"

    /// The mic on the headset `outputUID` belongs to, if it has a usable one.
    private static func headsetMic(of outputUID: String?, snapshot: AudioSnapshot, settings: AppSettings) -> AudioDevice? {
        guard let outputUID else { return nil }
        let usable = snapshot.devices.filter { $0.canBeDefault(for: .input) && !DeviceCatalog.isHidden($0, settings: settings) }
        if let same = usable.first(where: { $0.uid == outputUID }) { return same }
        let suffix = ":output"
        guard outputUID.hasSuffix(suffix) else { return nil }
        let inputUID = outputUID.dropLast(suffix.count) + ":input"
        return usable.first { $0.uid == inputUID }
    }

    /// The priority list as Settings shows it: list order, hidden devices left out.
    public static func entries(for direction: DeviceDirection, snapshot: AudioSnapshot, settings: AppSettings) -> [DeviceEntry] {
        settings.priority(for: direction).compactMap { uid in
            if let device = snapshot.device(uid: uid) {
                guard device.has(direction) else { return nil }
                let entry = DeviceCatalog.entry(for: device, activeUID: snapshot.defaultUID(for: direction.role), settings: settings, direction: direction)
                return entry.isHidden ? nil : entry
            }
            guard let record = settings.devices[uid] else { return nil }
            let entry = DeviceCatalog.entry(uid: uid, record: record, settings: settings, direction: direction)
            return entry.isHidden ? nil : entry
        }
    }

    /// Applies a move made in the visible (filtered) list to the full stored list, keeping hidden
    /// devices in their slots.
    public static func move(visible: [String], fromOffsets source: IndexSet, toOffset destination: Int, in list: [String]) -> [String] {
        var reordered = visible
        let moving = source.map { reordered[$0] }
        let insertAt = destination - source.filter { $0 < destination }.count
        for index in source.sorted(by: >) { reordered.remove(at: index) }
        reordered.insert(contentsOf: moving, at: min(max(insertAt, 0), reordered.count))

        let visibleSet = Set(visible)
        var next = reordered.makeIterator()
        return list.map { visibleSet.contains($0) ? (next.next() ?? $0) : $0 }
    }
}

/// What besides the output decides the mic (`DevicePriority.micForOutput`).
public struct MicContext: Equatable, Sendable {
    /// An app is in a call (not dictation or an AI assistant).
    public var isOnCall: Bool
    /// The MacBook's lid is closed, which disconnects its own mic although macOS still lists it.
    public var lidClosed: Bool

    public init(isOnCall: Bool = false, lidClosed: Bool = false) {
        self.isOnCall = isOnCall
        self.lidClosed = lidClosed
    }
}

extension AudioDevice {
    var isBluetooth: Bool { transport == .bluetooth || transport == .bluetoothLE }
}

extension DeviceRecord {
    func has(_ direction: DeviceDirection) -> Bool {
        switch direction {
        case .output: hasOutput
        case .input: hasInput
        }
    }
}
