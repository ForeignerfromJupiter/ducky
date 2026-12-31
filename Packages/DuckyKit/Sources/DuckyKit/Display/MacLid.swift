import Foundation
import IOKit

/// Whether a MacBook's lid is closed. macOS still lists the built-in mic then, but it's disconnected
/// in hardware and hears nothing. Always false on a Mac without a lid.
public enum MacLid {
    public static var isClosed: Bool {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"))
        guard service != 0 else { return false }
        defer { IOObjectRelease(service) }
        let state = IORegistryEntryCreateCFProperty(service, "AppleClamshellState" as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        return state as? Bool ?? false
    }
}
