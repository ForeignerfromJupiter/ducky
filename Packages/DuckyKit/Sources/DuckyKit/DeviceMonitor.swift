import Dispatch
import Foundation
import Observation

/// Publishes the live device list, the defaults, the default output's volume, and which apps
/// are playing or recording. Updates on connect, disconnect, default change, rename,
/// stream-layout change, volume change and app start/stop.
///
/// Each Core Audio notification says *what* changed (`SnapshotChanges`). Notifications are
/// merged over `coalesceInterval`, then only those parts are re-read, off the main thread, one
/// read at a time, and published on the main actor only if something changed. So the cost of a
/// change doesn't grow with the number of devices or audio apps.
@MainActor
@Observable
public final class DeviceMonitor {
    public private(set) var snapshot = AudioSnapshot()
    public private(set) var lastError: String?

    public var devices: [AudioDevice] { snapshot.devices }

    /// Called on the main actor after each change, with the previous and new snapshot.
    @ObservationIgnored public var onUpdate: ((_ old: AudioSnapshot, _ new: AudioSnapshot) -> Void)?

    @ObservationIgnored private let coalesceInterval: Duration
    @ObservationIgnored private var observer: HardwareObserver?
    @ObservationIgnored private var pending = SnapshotChanges()
    @ObservationIgnored private var refreshScheduled = false
    @ObservationIgnored private var isReading = false
    @ObservationIgnored private let listenerQueue = DispatchQueue(label: "com.ashik.audiorouter.coreaudio-listeners")

    public init(coalesceInterval: Duration = .milliseconds(40)) {
        self.coalesceInterval = coalesceInterval
    }

    public var isRunning: Bool { observer != nil }

    /// Installs listeners and publishes an initial snapshot synchronously.
    public func start() {
        guard observer == nil else { return }
        let observer = HardwareObserver(queue: listenerQueue) { [weak self] change in
            Task { @MainActor in self?.note(change) }
        }
        do {
            try observer.start()
            lastError = nil
        } catch {
            lastError = "Could not watch audio devices: \(error)"
        }
        self.observer = observer
        apply(AudioSystem.snapshot())
    }

    /// Shows a fixed snapshot without watching any hardware (README screenshots, previews).
    public func showPreview(_ snapshot: AudioSnapshot) {
        self.snapshot = snapshot
    }

    public func stop() {
        observer?.stop()
        observer = nil
    }

    /// Re-reads everything (coalesced like any other change).
    public func scheduleRefresh() {
        note(.full)
    }

    /// Re-reads everything now.
    public func refresh() async {
        pending.merge(.full)
        await readPending()
    }

    private func note(_ change: SnapshotChanges) {
        pending.merge(change)
        guard !refreshScheduled else { return }
        refreshScheduled = true
        Task {
            try? await Task.sleep(for: coalesceInterval)
            refreshScheduled = false
            await readPending()
        }
    }

    /// Reads whatever is pending. One read at a time: changes that arrive meanwhile are read
    /// right after, against the newer snapshot, so nothing is lost or applied out of order.
    private func readPending() async {
        guard !isReading, !pending.isEmpty else { return }
        isReading = true
        let changes = pending
        pending = SnapshotChanges()
        let base = snapshot
        let new = await Task.detached(priority: .userInitiated) {
            AudioSystem.refresh(base, changes: changes)
        }.value
        isReading = false
        apply(new)
        if !pending.isEmpty { await readPending() }
    }

    private func apply(_ new: AudioSnapshot) {
        observer?.watchDevices(Set(new.devices.map(\.objectID)))
        observer?.watchProcesses(Set(new.processObjectIDs))
        guard new != snapshot else { return }
        let old = snapshot
        snapshot = new
        onUpdate?(old, new)
    }
}
