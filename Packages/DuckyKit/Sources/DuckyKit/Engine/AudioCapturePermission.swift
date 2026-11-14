import AppKit
import Darwin

/// The "System Audio Recording" permission that process taps need. macOS has no public API to
/// check it, so this uses the TCC framework's preflight/request functions through dlsym (the
/// approach Apple-platform audio tools such as AudioCap use). If the symbols are missing, the
/// status is `.unknown` and the engine simply tries.
public enum AudioCapturePermission {
    public enum Status: Sendable, Equatable {
        case authorized
        case denied
        case unknown
    }

    private static var service: CFString { "kTCCServiceAudioCapture" as CFString }

    private typealias PreflightFn = @convention(c) (CFString, CFDictionary?) -> Int
    private typealias RequestFn = @convention(c) (CFString, CFDictionary?, @escaping @convention(block) (Bool) -> Void) -> Void

    // A dlopen handle is immutable after loading and safe to use from any thread.
    nonisolated(unsafe) private static let handle: UnsafeMutableRawPointer? = dlopen("/System/Library/PrivateFrameworks/TCC.framework/Versions/A/TCC", RTLD_NOW)

    public static var status: Status {
        guard let handle, let symbol = dlsym(handle, "TCCAccessPreflight") else { return .unknown }
        let preflight = unsafeBitCast(symbol, to: PreflightFn.self)
        switch preflight(service, nil) {
        case 0: return .authorized
        case 1: return .denied
        default: return .unknown
        }
    }

    /// Shows the system prompt (first time only) and reports the answer.
    public static func request() async -> Bool {
        guard let handle, let symbol = dlsym(handle, "TCCAccessRequest") else { return status == .authorized }
        let request = unsafeBitCast(symbol, to: RequestFn.self)
        return await withCheckedContinuation { continuation in
            request(service, nil) { granted in continuation.resume(returning: granted) }
        }
    }

    public static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AudioCapture") {
            NSWorkspace.shared.open(url)
        }
    }
}
