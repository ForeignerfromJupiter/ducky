import AppKit
import DuckyKit
import MetricKit
import Observation
import os

/// Notices that Ducky crashed last time and offers to report it. Sources: macOS's own crash
/// report (`~/Library/Logs/DiagnosticReports/Ducky-*.ips`, available at the next launch) and
/// MetricKit crash diagnostics (delivered by macOS later). Nothing is ever sent automatically: the
/// user opens a pre-filled GitHub issue and decides whether to submit it.
@MainActor
@Observable
final class CrashReporter: NSObject, MXMetricManagerSubscriber {
    struct Pending: Equatable {
        let summary: CrashSummary
        /// The full macOS report, when there is one, so the user can attach it.
        let fileURL: URL?
    }

    private(set) var pending: Pending?

    #if DEBUG
    /// Sample data for the menu.
    func showPreview() {
        pending = Pending(summary: CrashSummary(appVersion: "0.2.5", osVersion: "27.2", exception: "SAMPLE", termination: "", frames: []),
                          fileURL: URL(fileURLWithPath: "/tmp/sample.ips"))
    }
    #endif

    private static let log = Logger(subsystem: "com.ashik.audiorouter", category: "crashes")
    private static let checkedThroughKey = "crashReportsCheckedThrough"
    private static let lastPromptKey = "lastCrashPromptDate"
    private let processName = ProcessInfo.processInfo.processName

    static var reportsDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appending(path: "Library/Logs/DiagnosticReports", directoryHint: .isDirectory)
    }

    func start() {
        scanReports()
        MXMetricManager.shared.add(self)
        // After a crash-reopen, macOS may still be writing the report: look again a few times.
        if CommandLine.arguments.contains(CrashRelauncher.relaunchArgument) {
            Task { [weak self] in
                for delay in [5, 15, 45] {
                    try? await Task.sleep(for: .seconds(delay))
                    guard let self, self.pending == nil else { return }
                    self.scanReports()
                }
            }
        }
    }

    /// Looks for our own crash reports newer than the last check. The first run only records
    /// "now", so crashes from before Ducky could report them are never brought up.
    func scanReports() {
        let defaults = UserDefaults.standard
        let now = Date()
        defer { defaults.set(now, forKey: Self.checkedThroughKey) }
        guard let since = defaults.object(forKey: Self.checkedThroughKey) as? Date else { return }

        let fm = FileManager.default
        let files = (try? fm.contentsOfDirectory(at: Self.reportsDirectory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let candidates = files
            .filter { $0.lastPathComponent.hasPrefix("\(processName)-") && $0.pathExtension == "ips" }
            .compactMap { url -> (URL, Date)? in
                guard let date = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate, date > since else { return nil }
                return (url, date)
            }
            .sorted { $0.1 > $1.1 }
        for (url, date) in candidates {
            guard let text = try? String(contentsOf: url, encoding: .utf8),
                  CrashReportParser.isReport(text, forProcessNamed: processName),
                  let summary = CrashReportParser.parse(text) else { continue }
            Self.log.info("found crash report \(url.lastPathComponent, privacy: .public)")
            pending = Pending(summary: summary, fileURL: url)
            defaults.set(date, forKey: Self.lastPromptKey)
            return
        }
    }

    // MetricKit: crashes macOS reports later (also covers cases with no .ips on disk).
    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        let summaries: [CrashSummary] = payloads.flatMap { payload in
            (payload.crashDiagnostics ?? []).map { diagnostic in
                MetricKitCrash.summary(
                    exceptionType: diagnostic.exceptionType?.intValue,
                    signal: diagnostic.signal?.intValue,
                    terminationReason: diagnostic.terminationReason,
                    appVersion: diagnostic.applicationVersion,
                    buildVersion: diagnostic.metaData.applicationBuildVersion,
                    osVersion: diagnostic.metaData.osVersion,
                    callStackJSON: diagnostic.callStackTree.jsonRepresentation()
                )
            }
        }
        guard let latest = summaries.last else { return }
        Task { @MainActor in
            // Skip if we already offered a report from the .ips file in the last two days
            // (MetricKit usually describes that same crash).
            if let last = UserDefaults.standard.object(forKey: Self.lastPromptKey) as? Date,
               Date().timeIntervalSince(last) < 48 * 3600 { return }
            guard self.pending == nil else { return }
            Self.log.info("MetricKit crash diagnostic received")
            self.pending = Pending(summary: latest, fileURL: nil)
            UserDefaults.standard.set(Date(), forKey: Self.lastPromptKey)
        }
    }

    /// Opens the pre-filled GitHub issue; the user reviews it and decides whether to submit.
    func sendReport() {
        guard let pending else { return }
        NSWorkspace.shared.open(CrashIssue.url(for: pending.summary))
        self.pending = nil
    }

    func showReportFile() {
        guard let url = pending?.fileURL else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    func dismiss() {
        pending = nil
    }
}
