import CoreAudio

/// A failed Core Audio call, with the operation that failed and its OSStatus.
public struct CoreAudioError: Error, CustomStringConvertible, Sendable, Equatable {
    public let status: OSStatus
    public let operation: String

    public init(status: OSStatus, operation: String) {
        self.status = status
        self.operation = operation
    }

    public var description: String {
        "\(operation) failed: \(FourCC.string(from: UInt32(bitPattern: status))) (\(status))"
    }
}

/// Four-character-code helpers (Core Audio encodes selectors, statuses and
/// transport types as 32-bit big-endian ASCII).
enum FourCC {
    static func string(from value: UInt32) -> String {
        let bytes = [24, 16, 8, 0].map { UInt8((value >> $0) & 0xFF) }
        guard bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) else { return String(value) }
        return "'" + String(decoding: bytes, as: UTF8.self) + "'"
    }
}

@inline(__always)
func check(_ status: OSStatus, _ operation: @autoclosure () -> String) throws(CoreAudioError) {
    guard status == noErr else { throw CoreAudioError(status: status, operation: operation()) }
}
