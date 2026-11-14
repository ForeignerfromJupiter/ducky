import CoreAudio

/// How a device is connected (kAudioDevicePropertyTransportType).
public enum TransportType: Hashable, Sendable, Codable {
    case builtIn
    case aggregate
    case virtual
    case pci
    case usb
    case fireWire
    case bluetooth
    case bluetoothLE
    case hdmi
    case displayPort
    case airPlay
    case avb
    case thunderbolt
    case continuityCaptureWired
    case continuityCaptureWireless
    case unknown(UInt32)

    public init(rawValue: UInt32) {
        switch rawValue {
        case kAudioDeviceTransportTypeBuiltIn: self = .builtIn
        case kAudioDeviceTransportTypeAggregate: self = .aggregate
        case kAudioDeviceTransportTypeVirtual: self = .virtual
        case kAudioDeviceTransportTypePCI: self = .pci
        case kAudioDeviceTransportTypeUSB: self = .usb
        case kAudioDeviceTransportTypeFireWire: self = .fireWire
        case kAudioDeviceTransportTypeBluetooth: self = .bluetooth
        case kAudioDeviceTransportTypeBluetoothLE: self = .bluetoothLE
        case kAudioDeviceTransportTypeHDMI: self = .hdmi
        case kAudioDeviceTransportTypeDisplayPort: self = .displayPort
        case kAudioDeviceTransportTypeAirPlay: self = .airPlay
        case kAudioDeviceTransportTypeAVB: self = .avb
        case kAudioDeviceTransportTypeThunderbolt: self = .thunderbolt
        case kAudioDeviceTransportTypeContinuityCaptureWired: self = .continuityCaptureWired
        case kAudioDeviceTransportTypeContinuityCaptureWireless: self = .continuityCaptureWireless
        default: self = .unknown(rawValue)
        }
    }

    public var rawValue: UInt32 {
        switch self {
        case .builtIn: kAudioDeviceTransportTypeBuiltIn
        case .aggregate: kAudioDeviceTransportTypeAggregate
        case .virtual: kAudioDeviceTransportTypeVirtual
        case .pci: kAudioDeviceTransportTypePCI
        case .usb: kAudioDeviceTransportTypeUSB
        case .fireWire: kAudioDeviceTransportTypeFireWire
        case .bluetooth: kAudioDeviceTransportTypeBluetooth
        case .bluetoothLE: kAudioDeviceTransportTypeBluetoothLE
        case .hdmi: kAudioDeviceTransportTypeHDMI
        case .displayPort: kAudioDeviceTransportTypeDisplayPort
        case .airPlay: kAudioDeviceTransportTypeAirPlay
        case .avb: kAudioDeviceTransportTypeAVB
        case .thunderbolt: kAudioDeviceTransportTypeThunderbolt
        case .continuityCaptureWired: kAudioDeviceTransportTypeContinuityCaptureWired
        case .continuityCaptureWireless: kAudioDeviceTransportTypeContinuityCaptureWireless
        case .unknown(let value): value
        }
    }

    public var isBluetooth: Bool { self == .bluetooth || self == .bluetoothLE }
    public var isContinuityCapture: Bool { self == .continuityCaptureWired || self == .continuityCaptureWireless }

    /// Short human-readable label, used by the CLI and the Settings window.
    public var label: String {
        switch self {
        case .builtIn: "Built-in"
        case .aggregate: "Aggregate"
        case .virtual: "Virtual"
        case .pci: "PCI"
        case .usb: "USB"
        case .fireWire: "FireWire"
        case .bluetooth: "Bluetooth"
        case .bluetoothLE: "Bluetooth LE"
        case .hdmi: "HDMI"
        case .displayPort: "DisplayPort"
        case .airPlay: "AirPlay"
        case .avb: "AVB"
        case .thunderbolt: "Thunderbolt"
        case .continuityCaptureWired: "Continuity (wired)"
        case .continuityCaptureWireless: "Continuity"
        case .unknown(let value): "Unknown \(FourCC.string(from: value))"
        }
    }

    // Codable as the four-char code ("dprt", "blue"…) so the settings file is readable and
    // unknown future types round-trip. Non-printable codes, and older files, use the number.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let code = try? container.decode(String.self) {
            let bytes = Array(code.utf8)
            guard bytes.count == 4 else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Transport type '\(code)' is not a four-char code")
            }
            self.init(rawValue: bytes.reduce(0) { ($0 << 8) | UInt32($1) })
        } else {
            self.init(rawValue: try container.decode(UInt32.self))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        let bytes = [24, 16, 8, 0].map { UInt8((rawValue >> $0) & 0xFF) }
        if bytes.allSatisfy({ $0 >= 0x20 && $0 < 0x7F }) {
            try container.encode(String(decoding: bytes, as: UTF8.self))
        } else {
            try container.encode(rawValue)
        }
    }
}
