import Foundation

/// What a crash report says, reduced to what's useful to fix it and nothing that identifies the
/// user or their Mac (no paths, crash-reporter keys, incident IDs or device model).
public struct CrashSummary: Equatable, Sendable {
    public var appVersion: String
    public var buildVersion: String
    public var osVersion: String
    public var date: Date?
    /// e.g. "EXC_BAD_ACCESS (SIGSEGV)"
    public var exception: String
    /// e.g. "Namespace SIGNAL, Code 11, Segmentation fault: 11"
    public var termination: String
    /// Top frames of the crashed thread: "Ducky  AppModel.handleUpdate(old:new:) + 120".
    public var frames: [String]

    public init(appVersion: String, buildVersion: String = "", osVersion: String, date: Date? = nil,
                exception: String, termination: String = "", frames: [String] = []) {
        self.appVersion = appVersion
        self.buildVersion = buildVersion
        self.osVersion = osVersion
        self.date = date
        self.exception = exception
        self.termination = termination
        self.frames = frames
    }

    /// One-line title for the issue: where it crashed, or what.
    public var title: String {
        let place = frames.first(where: { $0.hasPrefix("Ducky") }) ?? frames.first
        // Frames are "<image>  <symbol> + <offset>" (two spaces between image and symbol).
        let symbol = place.map { frame -> String in
            let parts = frame.components(separatedBy: "  ")
            // Unsymbolicated ("+4242"): keep the binary name for context.
            return parts.last?.hasPrefix("+") == true ? parts.joined(separator: " ") : (parts.last ?? frame)
        }
        return "Crash: \(exception)" + (symbol.map { " in \($0)" } ?? "")
    }
}

/// Parses macOS `.ips` crash reports (a JSON header line, then a JSON body).
public enum CrashReportParser {
    public static let maxFrames = 12

    public static func parse(_ text: String) -> CrashSummary? {
        guard let newline = text.firstIndex(of: "\n") else { return nil }
        let headerText = String(text[..<newline])
        let bodyText = String(text[text.index(after: newline)...])
        guard let header = try? JSONSerialization.jsonObject(with: Data(headerText.utf8)) as? [String: Any],
              let body = try? JSONSerialization.jsonObject(with: Data(bodyText.utf8)) as? [String: Any] else { return nil }

        let exceptionInfo = body["exception"] as? [String: Any] ?? [:]
        let type = exceptionInfo["type"] as? String ?? "Unknown exception"
        let signal = exceptionInfo["signal"] as? String
        let subtype = exceptionInfo["subtype"] as? String
        var exception = signal.map { "\(type) (\($0))" } ?? type
        if let subtype { exception += " \(subtype)" }

        let terminationInfo = body["termination"] as? [String: Any] ?? [:]
        let termination = [
            (terminationInfo["namespace"] as? String).map { "Namespace \($0)" },
            (terminationInfo["code"] as? Int).map { "Code \($0)" },
            terminationInfo["indicator"] as? String,
        ].compactMap { $0 }.joined(separator: ", ")

        var frames: [String] = []
        let images = body["usedImages"] as? [[String: Any]] ?? []
        if let threads = body["threads"] as? [[String: Any]] {
            let faulting = body["faultingThread"] as? Int
            let thread = faulting.flatMap { $0 < threads.count ? threads[$0] : nil }
                ?? threads.first(where: { ($0["triggered"] as? Bool) == true })
            for frame in (thread?["frames"] as? [[String: Any]] ?? []).prefix(maxFrames) {
                let imageIndex = frame["imageIndex"] as? Int ?? -1
                let image = imageIndex >= 0 && imageIndex < images.count ? (images[imageIndex]["name"] as? String ?? "?") : "?"
                if let symbol = frame["symbol"] as? String {
                    let offset = frame["symbolLocation"] as? Int ?? 0
                    frames.append("\(image)  \(symbol) + \(offset)")
                } else {
                    frames.append("\(image)  +\(frame["imageOffset"] as? Int ?? 0)")
                }
            }
        }

        return CrashSummary(
            appVersion: header["app_version"] as? String ?? "?",
            buildVersion: header["build_version"] as? String ?? "",
            osVersion: header["os_version"] as? String ?? "?",
            date: (header["timestamp"] as? String).flatMap(parseTimestamp),
            exception: exception,
            termination: termination,
            frames: frames
        )
    }

    /// "2026-11-09 00:31:47.00 +0530"
    static func parseTimestamp(_ string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss.SS Z"
        return formatter.date(from: string)
    }

    /// Is this report about our app? (Checks the header's app name / bundle ID.)
    public static func isReport(_ text: String, forProcessNamed name: String) -> Bool {
        guard let newline = text.firstIndex(of: "\n"),
              let header = try? JSONSerialization.jsonObject(with: Data(text[..<newline].utf8)) as? [String: Any] else { return false }
        return (header["app_name"] as? String) == name || (header["name"] as? String) == name
    }
}

/// Builds the "new issue" link for the public repo's Crash report form, pre-filled with the
/// summary. The user reviews it on GitHub and decides whether to submit.
public enum CrashIssue {
    public static let newIssueURL = URL(string: "https://github.com/ForeignerfromJupiter/ducky/issues/new")!
    /// GitHub truncates very long URLs; keep well under ~8 KB.
    static let maxDetailsLength = 3500

    public static func url(for summary: CrashSummary) -> URL {
        var details = """
        Exception: \(summary.exception)
        """
        if !summary.termination.isEmpty { details += "\nTermination: \(summary.termination)" }
        if !summary.frames.isEmpty {
            details += "\n\nCrashed thread:\n" + summary.frames.enumerated().map { "\($0.offset)  \($0.element)" }.joined(separator: "\n")
        }
        if details.count > maxDetailsLength { details = String(details.prefix(maxDetailsLength)) + "\n…" }

        var components = URLComponents(url: newIssueURL, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            URLQueryItem(name: "template", value: "crash_report.yml"),
            URLQueryItem(name: "title", value: summary.title),
            URLQueryItem(name: "labels", value: "crash"),
            URLQueryItem(name: "version", value: summary.buildVersion.isEmpty ? summary.appVersion : "\(summary.appVersion) (\(summary.buildVersion))"),
            URLQueryItem(name: "macos", value: summary.osVersion),
            URLQueryItem(name: "details", value: details),
        ]
        // URLComponents leaves "+" as is, and GitHub reads "+" in a query as a space.
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return components.url!
    }
}

/// MetricKit crash diagnostics (delivered by macOS on a later launch) → CrashSummary.
public enum MetricKitCrash {
    static let exceptionNames: [Int: String] = [
        1: "EXC_BAD_ACCESS", 2: "EXC_BAD_INSTRUCTION", 3: "EXC_ARITHMETIC", 4: "EXC_EMULATION",
        5: "EXC_SOFTWARE", 6: "EXC_BREAKPOINT", 10: "EXC_CRASH", 11: "EXC_RESOURCE", 12: "EXC_GUARD",
    ]
    static let signalNames: [Int: String] = [4: "SIGILL", 5: "SIGTRAP", 6: "SIGABRT", 8: "SIGFPE", 9: "SIGKILL", 10: "SIGBUS", 11: "SIGSEGV"]

    public static func summary(exceptionType: Int?, signal: Int?, terminationReason: String?, appVersion: String,
                               buildVersion: String, osVersion: String, callStackJSON: Data?) -> CrashSummary {
        var exception = exceptionType.map { exceptionNames[$0] ?? "Exception \($0)" } ?? "Crash"
        if let signal { exception += " (\(signalNames[signal] ?? "signal \(signal)"))" }
        return CrashSummary(appVersion: appVersion, buildVersion: buildVersion, osVersion: osVersion, date: nil,
                            exception: exception, termination: terminationReason ?? "",
                            frames: callStackJSON.map(frames(fromCallStackTree:)) ?? [])
    }

    /// MXCallStackTree JSON: callStacks[] { threadAttributed, callStackRootFrames[] { binaryName,
    /// offsetIntoBinaryTextSegment, subFrames[] } }. Follows the crashed thread's first chain.
    public static func frames(fromCallStackTree data: Data) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let stacks = root["callStacks"] as? [[String: Any]] else { return [] }
        let stack = stacks.first(where: { ($0["threadAttributed"] as? Bool) == true }) ?? stacks.first
        var frames: [String] = []
        var frame = (stack?["callStackRootFrames"] as? [[String: Any]])?.first
        while let current = frame, frames.count < CrashReportParser.maxFrames {
            let binary = current["binaryName"] as? String ?? "?"
            let offset = current["offsetIntoBinaryTextSegment"] as? Int ?? 0
            frames.append("\(binary)  +\(offset)")
            frame = (current["subFrames"] as? [[String: Any]])?.first
        }
        return frames
    }
}
