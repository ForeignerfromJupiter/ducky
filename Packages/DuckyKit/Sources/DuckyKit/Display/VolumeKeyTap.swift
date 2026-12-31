import AppKit
import CoreGraphics
import os

/// Sees the keyboard's volume keys before macOS does, so they can drive a monitor's own volume
/// (macOS only shows a crossed-out speaker for outputs it can't control). Listens for media-key
/// events only, never typing. Needs Accessibility; runs only while started.
@MainActor
public final class VolumeKeyTap {
    /// Return true to keep the key from macOS.
    public var onKey: ((VolumeKeyPress) -> Bool)?
    private var port: CFMachPort?
    private var source: CFRunLoopSource?
    private static let log = Logger(subsystem: "com.ashik.audiorouter", category: "volume-keys")

    public init() {}

    public var isRunning: Bool { port != nil }

    /// Starts or stops listening. Starting does nothing without Accessibility.
    public func setRunning(_ run: Bool) {
        guard run != isRunning else { return }
        if run { start() } else { stop() }
    }

    private func start() {
        guard AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1) << CGEventMask(NSEvent.EventType.systemDefined.rawValue)
        // The tap is on the main run loop, so its callback runs on the main thread. `self` stays valid:
        // `stop` removes the tap, and AppModel keeps this object for the app's lifetime.
        guard let port = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap, eventsOfInterest: mask,
            callback: { _, type, event, context in
                guard let context else { return Unmanaged.passUnretained(event) }
                let tap = Unmanaged<VolumeKeyTap>.fromOpaque(context).takeUnretainedValue()
                if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
                    MainActor.assumeIsolated { tap.resume() }
                    return Unmanaged.passUnretained(event)
                }
                guard let system = NSEvent(cgEvent: event), system.type == .systemDefined,
                      let press = VolumeKeyPress(subtype: Int(system.subtype.rawValue), data1: system.data1,
                                                 shift: event.flags.contains(.maskShift), option: event.flags.contains(.maskAlternate)) else {
                    return Unmanaged.passUnretained(event)
                }
                let handled = MainActor.assumeIsolated { tap.onKey?(press) ?? false }
                return handled ? nil : Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            Self.log.error("couldn't listen for volume keys")
            return
        }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        self.port = port
        self.source = source
        Self.log.info("volume keys: on")
    }

    /// macOS switches a tap off if a callback was slow once; switch it back on. It also does so when
    /// Accessibility was taken away: then stop, instead of asking for keys we may no longer see.
    private func resume() {
        guard let port else { return }
        guard AXIsProcessTrusted() else { return stop() }
        CGEvent.tapEnable(tap: port, enable: true)
    }

    private func stop() {
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        if let port { CFMachPortInvalidate(port) }
        port = nil
        source = nil
        Self.log.info("volume keys: off")
    }
}
