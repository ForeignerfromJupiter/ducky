import Foundation
import IOKit
import os

// Monitor volume over DDC/CI (VESA MCCS VCP 0x62 volume, 0x8D mute), for displays whose audio
// macOS can't control (e.g. a monitor over DisplayPort). Uses Apple Silicon's private
// IOAVService I2C calls — the same approach as MonitorControl. All private-API and raw-pointer
// code for displays lives in this folder; failures are quiet (nil / false), never crashes.

private typealias IOAVService = CFTypeRef
@_silgen_name("IOAVServiceCreateWithService")
private func IOAVServiceCreateWithService(_ allocator: CFAllocator?, _ service: io_service_t) -> Unmanaged<IOAVService>?
@_silgen_name("IOAVServiceReadI2C")
private func IOAVServiceReadI2C(_ service: IOAVService, _ chip: UInt32, _ offset: UInt32, _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn
@_silgen_name("IOAVServiceWriteI2C")
private func IOAVServiceWriteI2C(_ service: IOAVService, _ chip: UInt32, _ offset: UInt32, _ buffer: UnsafeMutableRawPointer, _ size: UInt32) -> IOReturn

/// Reads and sets a monitor's own volume over DDC. Thread-safe: every bus transaction runs on
/// one serial queue (DDC is slow, ~50 ms per command), and slider moves are coalesced so only the
/// latest value is written.
public final class DisplayAudio: @unchecked Sendable {
    public static let shared = DisplayAudio()

    public enum VCP: UInt8, Sendable {
        case brightness = 0x10
        case volume = 0x62
        case mute = 0x8D
    }

    private static let log = Logger(subsystem: "com.ashik.audiorouter", category: "ddc")
    private let queue = DispatchQueue(label: "com.ashik.audiorouter.ddc", qos: .userInitiated)
    // Accessed only on `queue`.
    private var services: [(edidUUID: String?, service: IOAVService)] = []
    // Latest requested values not yet written, keyed by audio device UID. Guarded by `lock`.
    private let lock = NSLock()
    private var pendingVolume: [String: Float] = [:]

    private init() {}

    /// Whether DDC might control this audio device's monitor (display transports only).
    public static func canTry(_ transport: TransportType?) -> Bool {
        switch transport {
        case .displayPort, .hdmi, .thunderbolt: true
        default: false
        }
    }

    /// The monitor's volume for the display audio device `uid`, or nil if DDC doesn't answer.
    public func volume(forAudioUID uid: String) async -> OutputVolume? {
        await withCheckedContinuation { continuation in
            queue.async {
                let result = self.withService(forAudioUID: uid) { service -> OutputVolume? in
                    guard let volume = self.read(.volume, on: service) else { return nil }
                    let mute = self.read(.mute, on: service)
                    return OutputVolume(
                        level: volume.max > 0 ? Float(volume.current) / Float(volume.max) : nil,
                        isMuted: mute?.current == 1,
                        canMute: mute != nil
                    )
                }
                continuation.resume(returning: result)
            }
        }
    }

    /// Sets the monitor volume (0…1). Coalesced: rapid calls write only the latest value.
    public func setVolume(_ level: Float, forAudioUID uid: String) {
        lock.withLock { pendingVolume[uid] = min(max(level, 0), 1) }
        queue.async {
            guard let level = self.lock.withLock({ self.pendingVolume.removeValue(forKey: uid) }) else { return }
            _ = self.withService(forAudioUID: uid) { self.write(.volume, value: UInt16((level * 100).rounded()), on: $0) ? true : nil }
        }
    }

    public func setMuted(_ muted: Bool, forAudioUID uid: String) {
        queue.async {
            // MCCS 0x8D: 1 = mute on, 2 = mute off.
            _ = self.withService(forAudioUID: uid) { self.write(.mute, value: muted ? 1 : 2, on: $0) ? true : nil }
        }
    }

    /// Raw read of any VCP code, for the CLI. Blocking; call off the main thread.
    public func readVCP(_ code: VCP, forAudioUID uid: String) -> (current: Int, max: Int)? {
        queue.sync {
            self.withService(forAudioUID: uid) { self.read(code, on: $0) }
        }
    }

    // MARK: - On `queue`

    /// Runs `body` on the display's service. If that fails, looks the displays up again and
    /// retries once: a monitor that slept, woke or was replugged gets a new service, and the
    /// old one stays matched by EDID UUID but never answers.
    private func withService<T>(forAudioUID uid: String, _ body: (IOAVService) -> T?) -> T? {
        if let service = service(forAudioUID: uid), let result = body(service) { return result }
        services = []
        guard let service = service(forAudioUID: uid) else { return nil }
        Self.log.debug("retrying DDC with a fresh display lookup")
        return body(service)
    }

    /// Matches an audio device to a display by EDID UUID (DisplayPort audio devices use it as
    /// their UID). Falls back to the only external display when there's exactly one.
    private func service(forAudioUID uid: String) -> IOAVService? {
        if services.isEmpty || !services.contains(where: { $0.edidUUID == uid }) {
            services = Self.externalServices()
        }
        if let match = services.first(where: { $0.edidUUID?.caseInsensitiveCompare(uid) == .orderedSame }) {
            return match.service
        }
        return services.count == 1 ? services[0].service : nil
    }

    private static func externalServices() -> [(edidUUID: String?, service: IOAVService)] {
        var iterator = io_iterator_t()
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("DCPAVServiceProxy"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var result: [(String?, IOAVService)] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) } // `entry` is a constant per iteration, so this releases the right one
            let location = IORegistryEntryCreateCFProperty(entry, "Location" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() as? String
            if location == "External", let service = IOAVServiceCreateWithService(kCFAllocatorDefault, entry)?.takeRetainedValue() {
                result.append((edidUUID(near: entry), service))
            }
        }
        log.debug("found \(result.count) external display(s): \(result.map { $0.0 ?? "?" }, privacy: .public)")
        return result
    }

    /// The display's EDID UUID: found in "DisplayHints" under the display controller
    /// (RTBuddy(DCPEXTn)) a few levels above the AV service.
    private static func edidUUID(near entry: io_registry_entry_t) -> String? {
        var current = entry
        IOObjectRetain(current)
        defer { IOObjectRelease(current) }
        for _ in 0..<8 {
            var parent = io_registry_entry_t()
            guard IORegistryEntryGetParentEntry(current, kIOServicePlane, &parent) == KERN_SUCCESS else { return nil }
            IOObjectRelease(current)
            current = parent
            if let hints = IORegistryEntrySearchCFProperty(current, kIOServicePlane, "DisplayHints" as CFString, kCFAllocatorDefault,
                                                           IOOptionBits(kIORegistryIterateRecursively)) as? [String: Any],
               let uuid = hints["EDID UUID"] as? String {
                return uuid
            }
        }
        return nil
    }

    private static let chip: UInt32 = 0x37
    private static let offset: UInt32 = 0x51

    private func read(_ code: VCP, on service: IOAVService) -> (current: Int, max: Int)? {
        var request: [UInt8] = [0x82, 0x01, code.rawValue]
        request.append(Self.checksum(request))
        for _ in 0..<3 {
            var out = request
            let written = IOAVServiceWriteI2C(service, Self.chip, Self.offset, &out, UInt32(out.count))
            usleep(50_000)
            var reply = [UInt8](repeating: 0, count: 11)
            let read = IOAVServiceReadI2C(service, Self.chip, Self.offset, &reply, UInt32(reply.count))
            // Reply: 6E 88 02 <result> <code> <type> <maxH> <maxL> <curH> <curL> <checksum>
            if written == kIOReturnSuccess, read == kIOReturnSuccess, reply[2] == 0x02, reply[4] == code.rawValue {
                guard reply[3] == 0 else { return nil } // unsupported code
                return (Int(reply[8]) << 8 | Int(reply[9]), Int(reply[6]) << 8 | Int(reply[7]))
            }
            usleep(40_000)
        }
        Self.log.debug("no DDC reply for VCP \(code.rawValue)")
        return nil
    }

    private func write(_ code: VCP, value: UInt16, on service: IOAVService) -> Bool {
        var packet: [UInt8] = [0x84, 0x03, code.rawValue, UInt8(value >> 8), UInt8(value & 0xFF)]
        packet.append(Self.checksum(packet))
        // Some monitors drop the first write after idle; sending twice is the common remedy.
        var ok = false
        for _ in 0..<2 {
            var out = packet
            ok = IOAVServiceWriteI2C(service, Self.chip, Self.offset, &out, UInt32(out.count)) == kIOReturnSuccess || ok
            usleep(20_000)
        }
        usleep(30_000)
        return ok
    }

    /// DDC/CI checksum: XOR of the destination address (0x6E), the source address (0x51) and the payload.
    static func checksum(_ payload: [UInt8]) -> UInt8 {
        payload.reduce(0x6E ^ 0x51, ^)
    }
}
