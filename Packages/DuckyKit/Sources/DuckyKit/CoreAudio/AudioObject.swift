import CoreAudio

// All raw-pointer Core Audio code lives in this folder (CoreAudio/). Everything
// outside it talks to Core Audio only through the safe API declared here.

/// A Core Audio property address (selector + scope + element) as a Sendable value.
struct PropertyAddress: Hashable, Sendable, CustomStringConvertible {
    var selector: AudioObjectPropertySelector
    var scope: AudioObjectPropertyScope
    var element: AudioObjectPropertyElement

    init(
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) {
        self.selector = selector
        self.scope = scope
        self.element = element
    }

    var raw: AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    var description: String {
        "\(FourCC.string(from: selector))/\(FourCC.string(from: scope))/\(element)"
    }
}

/// A thin, safe handle on any Core Audio object (the system object, a device, a stream…).
/// The wrapped `AudioObjectID` is transient: it can be reused after a device disappears,
/// so never persist it. Persist `kAudioDevicePropertyDeviceUID` instead.
struct AudioObject: Hashable, Sendable {
    let id: AudioObjectID

    static let system = AudioObject(id: AudioObjectID(kAudioObjectSystemObject))

    /// Whether the object implements the property at all.
    func has(_ address: PropertyAddress) -> Bool {
        var addr = address.raw
        return AudioObjectHasProperty(id, &addr)
    }

    func isSettable(_ address: PropertyAddress) throws(CoreAudioError) -> Bool {
        var addr = address.raw
        var settable: DarwinBoolean = false
        try check(AudioObjectIsPropertySettable(id, &addr, &settable), "IsPropertySettable \(address) on \(id)")
        return settable.boolValue
    }

    func dataSize(_ address: PropertyAddress) throws(CoreAudioError) -> Int {
        var addr = address.raw
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(id, &addr, 0, nil, &size), "GetPropertyDataSize \(address) on \(id)")
        return Int(size)
    }

    /// Reads a fixed-size, trivially copyable value (UInt32, Float64, AudioObjectID…).
    func get<T: BitwiseCopyable>(_ address: PropertyAddress, as type: T.Type = T.self) throws(CoreAudioError) -> T {
        var addr = address.raw
        var size = UInt32(MemoryLayout<T>.size)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: MemoryLayout<T>.size, alignment: MemoryLayout<T>.alignment)
        defer { raw.deallocate() }
        raw.initializeMemory(as: UInt8.self, repeating: 0, count: MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw), "GetPropertyData \(address) on \(id)")
        return raw.load(as: T.self)
    }

    /// Reads a variable-length array of trivially copyable values.
    func getArray<T: BitwiseCopyable>(_ address: PropertyAddress, of type: T.Type = T.self) throws(CoreAudioError) -> [T] {
        let byteCount = try dataSize(address)
        let capacity = byteCount / MemoryLayout<T>.stride
        guard capacity > 0 else { return [] }
        var addr = address.raw
        var size = UInt32(capacity * MemoryLayout<T>.stride)
        var status: OSStatus = noErr
        let values = [T](unsafeUninitializedCapacity: capacity) { buffer, initialized in
            status = AudioObjectGetPropertyData(id, &addr, 0, nil, &size, buffer.baseAddress!)
            // On failure, report nothing initialized; T is BitwiseCopyable so this is safe.
            initialized = status == noErr ? min(capacity, Int(size) / MemoryLayout<T>.stride) : 0
        }
        try check(status, "GetPropertyData \(address) on \(id)")
        return values
    }

    /// Reads a CFString property (the caller owns the returned reference, per Core Audio rules).
    func getString(_ address: PropertyAddress) throws(CoreAudioError) -> String {
        var addr = address.raw
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        let status = withUnsafeMutablePointer(to: &value) { pointer in
            AudioObjectGetPropertyData(id, &addr, 0, nil, &size, pointer)
        }
        try check(status, "GetPropertyData \(address) on \(id)")
        guard let value else { return "" }
        return value.takeRetainedValue() as String
    }

    /// Writes a fixed-size, trivially copyable value.
    func set<T: BitwiseCopyable>(_ address: PropertyAddress, to value: T) throws(CoreAudioError) {
        var addr = address.raw
        var value = value
        let size = UInt32(MemoryLayout<T>.size)
        let status = withUnsafePointer(to: &value) { pointer in
            AudioObjectSetPropertyData(id, &addr, 0, nil, size, pointer)
        }
        try check(status, "SetPropertyData \(address) on \(id)")
    }

    /// Total channel count across all streams in a scope, from kAudioDevicePropertyStreamConfiguration
    /// (a variable-length AudioBufferList).
    func channelCount(scope: AudioObjectPropertyScope) throws(CoreAudioError) -> Int {
        let address = PropertyAddress(kAudioDevicePropertyStreamConfiguration, scope: scope)
        guard has(address) else { return 0 }
        let byteCount = try dataSize(address)
        guard byteCount >= MemoryLayout<AudioBufferList>.size else { return 0 }
        var addr = address.raw
        var size = UInt32(byteCount)
        let raw = UnsafeMutableRawPointer.allocate(byteCount: byteCount, alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { raw.deallocate() }
        try check(AudioObjectGetPropertyData(id, &addr, 0, nil, &size, raw), "GetPropertyData \(address) on \(id)")
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }
}
