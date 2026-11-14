import AppKit
import CoreAudio
import Darwin
import Synchronization

/// Which processes are playing or recording audio, and on which devices
/// (kAudioHardwarePropertyProcessObjectList; no permission needed).
extension AudioSystem {
    static func processObjectIDs() -> [AudioObjectID] {
        (try? AudioObject.system.getArray(PropertyAddress(kAudioHardwarePropertyProcessObjectList))) ?? []
    }

    /// Clients currently doing output or input. `uidByID` maps device object IDs to UIDs.
    static func activeClients(processIDs: [AudioObjectID], uidByID: [AudioObjectID: String]) -> [AudioClient] {
        processIDs.compactMap { id in
            let object = AudioObject(id: id)
            // One cheap "doing any I/O?" read first; most registered processes are idle.
            let running = ((try? object.get(PropertyAddress(kAudioProcessPropertyIsRunning), as: UInt32.self)) ?? 1) != 0
            guard running else { return nil }
            let output = ((try? object.get(PropertyAddress(kAudioProcessPropertyIsRunningOutput), as: UInt32.self)) ?? 0) != 0
            let input = ((try? object.get(PropertyAddress(kAudioProcessPropertyIsRunningInput), as: UInt32.self)) ?? 0) != 0
            guard output || input else { return nil }
            let pid: Int32 = (try? object.get(PropertyAddress(kAudioProcessPropertyPID))) ?? -1
            // Ducky itself plays tapped audio back; never list or tap it.
            guard pid != getpid() else { return nil }
            let bundleID = try? object.getString(PropertyAddress(kAudioProcessPropertyBundleID))
            func deviceUIDs(_ scope: AudioObjectPropertyScope) -> [String] {
                let ids: [AudioObjectID] = (try? object.getArray(PropertyAddress(kAudioProcessPropertyDevices, scope: scope))) ?? []
                return ids.compactMap { uidByID[$0] }
            }
            let owner = ProcessLookup.owningApp(pid: pid, bundleID: bundleID)
            return AudioClient(
                objectID: id,
                pid: pid,
                bundleID: (bundleID?.isEmpty ?? true) ? nil : bundleID,
                appBundleID: owner.bundleID,
                appName: owner.name,
                appPath: owner.path,
                isPlaying: output,
                isRecording: input,
                isBackground: !owner.isApp,
                outputDeviceUIDs: output ? deviceUIDs(kAudioObjectPropertyScopeOutput) : [],
                inputDeviceUIDs: input ? deviceUIDs(kAudioObjectPropertyScopeInput) : []
            )
        }
    }
}

/// Maps an audio process to the app the user knows. Browsers and Electron apps play audio from
/// helper processes (e.g. `com.brave.Browser.helper`) that aren't apps themselves.
enum ProcessLookup {
    struct Owner: Equatable, Sendable {
        var bundleID: String?
        var name: String
        var path: String?
        /// An app the user runs (or Safari's web content / system sounds), not a background daemon.
        var isApp = true
    }

    private struct CacheKey: Hashable {
        let pid: Int32
        let bundleID: String?
    }

    /// Owner lookups (app list, parent PIDs) are the slow part of reading clients; an app keeps
    /// its owner for its lifetime, so cache by pid + bundle ID.
    private static let cache = Mutex<[CacheKey: Owner]>([:])

    static func owningApp(pid: Int32, bundleID: String?) -> Owner {
        let key = CacheKey(pid: pid, bundleID: bundleID)
        if let hit = cache.withLock({ $0[key] }) { return hit }
        let owner = resolveOwner(pid: pid, bundleID: bundleID)
        cache.withLock { cache in
            if cache.count > 1024 { cache.removeAll(keepingCapacity: true) }
            cache[key] = owner
        }
        return owner
    }

    private static func resolveOwner(pid: Int32, bundleID: String?) -> Owner {
        // 1. The process is itself a regular app.
        if let app = regularApp(pid: pid) { return owner(app) }
        // 2. A parent process is (Chromium helpers are children of the browser).
        var current = pid
        for _ in 0..<5 {
            guard let parent = parentPID(of: current), parent > 1 else { break }
            if let app = regularApp(pid: parent) { return owner(app) }
            current = parent
        }
        if let bundleID, !bundleID.isEmpty {
            // 3. A running app whose bundle ID is a prefix (com.brave.Browser.helper → com.brave.Browser).
            var components = bundleID.split(separator: ".").map(String.init)
            while components.count > 1 {
                components.removeLast()
                let candidate = components.joined(separator: ".")
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: candidate).first(where: { $0.activationPolicy == .regular }) {
                    return owner(app)
                }
            }
            // 4. Well-known system processes.
            if bundleID.hasPrefix("com.apple.WebKit") {
                if let safari = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.Safari").first {
                    return owner(safari)
                }
                return Owner(bundleID: bundleID, name: "Web content", path: nil)
            }
            if bundleID.localizedCaseInsensitiveContains("systemsoundserver") {
                return Owner(bundleID: bundleID, name: "System sounds", path: nil)
            }
        }
        // 5. A background process (daemon, agent): name it for the CLI, hide it in the popover.
        let app = NSRunningApplication(processIdentifier: pid)
        let name = app?.localizedName ?? bundleID?.split(separator: ".").last.map(String.init) ?? "Process \(pid)"
        return Owner(bundleID: bundleID, name: name, path: app?.bundleURL?.path, isApp: false)
    }

    private static func regularApp(pid: Int32) -> NSRunningApplication? {
        guard let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { return nil }
        return app
    }

    private static func owner(_ app: NSRunningApplication) -> Owner {
        Owner(bundleID: app.bundleIdentifier, name: app.localizedName ?? app.bundleIdentifier ?? "App", path: app.bundleURL?.path)
    }

    /// Parent process ID via sysctl(KERN_PROC_PID).
    static func parentPID(of pid: Int32) -> Int32? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, pid]
        guard sysctl(&mib, u_int(mib.count), &info, &size, nil, 0) == 0, size > 0 else { return nil }
        return info.kp_eproc.e_ppid
    }
}
