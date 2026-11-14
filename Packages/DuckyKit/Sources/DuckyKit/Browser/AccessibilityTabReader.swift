import AppKit
import ApplicationServices
import os

/// Reads a browser's tab strip through the Accessibility API (needs the Accessibility permission).
/// Read-only: it never presses, focuses or changes anything in the browser.
public enum AccessibilityTabReader {
    static let log = Logger(subsystem: "com.ashik.audiorouter", category: "browser-tabs")

    public static var isTrusted: Bool { AXIsProcessTrusted() }

    /// Shows the system prompt that sends the user to Privacy & Security › Accessibility.
    public static func requestTrust() {
        let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    public static func openAccessibilitySettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }

    private static let labelAttributes = [kAXTitleAttribute, kAXDescriptionAttribute, kAXHelpAttribute, kAXValueAttribute] as [String]

    /// Tabs of the running app with `bundleID` that are playing or recording. Blocking; call off
    /// the main thread. Returns [] when not trusted or the app isn't running.
    public static func tabs(bundleID: String) -> [BrowserTab] {
        guard isTrusted,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first else { return [] }
        let root = AXUIElementCreateApplication(app.processIdentifier)
        // Don't let a busy browser stall us.
        AXUIElementSetMessagingTimeout(root, 0.5)

        var found: [BrowserTab] = []
        var visited = 0
        var tabLikeLabels: [String] = []

        func attribute(_ element: AXUIElement, _ name: String) -> AnyObject? {
            var value: AnyObject?
            return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
        }

        func walk(_ element: AXUIElement, depth: Int) {
            guard depth < 30, visited < 5000 else { return }
            visited += 1
            let role = attribute(element, kAXRoleAttribute) as? String ?? ""
            // Web page content is huge and never holds tab labels; skip it.
            if role == "AXWebArea" { return }
            for name in labelAttributes {
                guard let label = attribute(element, name) as? String, !label.isEmpty else { continue }
                if let tab = BrowserTabParser.parse(label) { found.append(tab) }
                if BrowserTabParser.mentionsMedia(label), tabLikeLabels.count < 20 { tabLikeLabels.append("\(role) \(name): \(label)") }
            }
            for child in (attribute(element, kAXChildrenAttribute) as? [AXUIElement]) ?? [] {
                walk(child, depth: depth + 1)
            }
        }

        // AXWindows can omit windows on other Spaces or in full screen; the app's children list
        // them too. Visit each window once.
        var windows = (attribute(root, kAXWindowsAttribute) as? [AXUIElement]) ?? []
        for child in (attribute(root, kAXChildrenAttribute) as? [AXUIElement]) ?? []
        where (attribute(child, kAXRoleAttribute) as? String) == kAXWindowRole && !windows.contains(where: { CFEqual($0, child) }) {
            windows.append(child)
        }
        for window in windows {
            walk(window, depth: 0)
        }
        let tabs = BrowserTabParser.merge(found)
        log.debug("\(bundleID, privacy: .public): \(windows.count) windows, visited \(visited) elements, \(tabs.count) audible/recording tabs")
        if tabs.isEmpty {
            // Diagnostics for unrecognised label formats (local log only, debug level).
            for line in tabLikeLabels { log.debug("tab label: \(line, privacy: .public)") }
        }
        return tabs
    }
}
