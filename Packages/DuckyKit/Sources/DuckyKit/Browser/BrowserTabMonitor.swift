import Foundation
import Observation

/// Keeps `tabs` current for supported browsers that are playing or recording. Polls their tab
/// strips every `interval` only while the popover is visible AND a browser is active (which tab
/// plays can change without Core Audio noticing, since one helper process serves every tab).
/// With the popover closed it does no work at all, however many browsers or tabs are open.
@MainActor
@Observable
public final class BrowserTabMonitor {
    /// Audible/recording tabs per browser bundle ID.
    public private(set) var tabs: [String: [BrowserTab]] = [:]
    public private(set) var isTrusted = AccessibilityTabReader.isTrusted

    @ObservationIgnored public var isEnabled = true {
        didSet { if !isEnabled { stop() } }
    }
    /// Set from the popover's appear/disappear.
    @ObservationIgnored public var isVisible = false {
        didSet { reconcile(forceRead: isVisible && !oldValue) }
    }
    @ObservationIgnored private let interval: Duration
    @ObservationIgnored private var activeBrowsers: Set<String> = []
    @ObservationIgnored private var pollTask: Task<Void, Never>?

    public init(interval: Duration = .seconds(2)) {
        self.interval = interval
    }

    /// Call on every snapshot change.
    public func update(for snapshot: AudioSnapshot) {
        let active = Set(snapshot.clients.compactMap(\.appBundleID).filter(SupportedBrowsers.bundleIDs.contains))
        let changed = active != activeBrowsers
        activeBrowsers = active
        reconcile(forceRead: changed)
    }

    private func reconcile(forceRead: Bool) {
        guard isEnabled, isVisible, !activeBrowsers.isEmpty else {
            pollTask?.cancel()
            pollTask = nil
            if activeBrowsers.isEmpty, !tabs.isEmpty { tabs = [:] }
            return
        }
        if pollTask == nil || forceRead { startPolling() }
    }

    /// Shows fixed tabs without reading any browser (README screenshots, previews).
    public func showPreview(tabs: [String: [BrowserTab]]) {
        isTrusted = true
        self.tabs = tabs
    }

    /// Re-check the Accessibility permission now (e.g. when the popover opens).
    public func refreshTrust() {
        isTrusted = AccessibilityTabReader.isTrusted
        reconcile(forceRead: true)
    }

    private func stop() {
        pollTask?.cancel()
        pollTask = nil
        if !tabs.isEmpty { tabs = [:] }
    }

    private func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.readOnce()
                try? await Task.sleep(for: self.interval)
            }
        }
    }

    private func readOnce() async {
        let trusted = AccessibilityTabReader.isTrusted
        if trusted != isTrusted { isTrusted = trusted }
        guard trusted else {
            if !tabs.isEmpty { tabs = [:] }
            return
        }
        let browsers = activeBrowsers
        let result = await Task.detached(priority: .utility) {
            var result: [String: [BrowserTab]] = [:]
            for bundleID in browsers {
                result[bundleID] = AccessibilityTabReader.tabs(bundleID: bundleID)
            }
            return result
        }.value
        guard !Task.isCancelled else { return }
        if result != tabs { tabs = result }
    }
}
