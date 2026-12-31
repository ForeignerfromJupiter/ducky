import DuckyKit
import SwiftUI

/// The menu's few notices, above everything else and only when there's something to say.
struct Notices: View {
    let model: AppModel

    var body: some View {
        VStack(spacing: 6) {
            if let crash = model.crashReporter.pending {
                CrashBanner(pending: crash, reporter: model.crashReporter)
            }
            if let version = model.updates.justUpdatedTo {
                UpdatedBanner(version: version, updates: model.updates)
            } else if let update = model.updates.availableUpdate {
                UpdateBanner(update: update, updates: model.updates)
            }
            if let warning = model.silentOutputWarning {
                SilentOutputBanner(name: warning.name, fallback: warning.fallback, model: model)
            }
            if model.needsCapturePermission {
                PermissionBanner(model: model)
            }
            if let message = model.statusMessage {
                Banner(text: message, symbol: "exclamationmark.triangle.fill", isWarning: true)
            } else if let note = model.recentAutoSwitchMessage {
                Banner(text: note, symbol: "arrow.triangle.swap", isWarning: false)
            }
        }
        .padding(.bottom, isEmpty ? 0 : 12)
    }

    private var isEmpty: Bool {
        model.crashReporter.pending == nil && model.updates.justUpdatedTo == nil && model.updates.availableUpdate == nil
            && model.silentOutputWarning == nil && !model.needsCapturePermission && model.statusMessage == nil
            && model.recentAutoSwitchMessage == nil
    }
}

/// The notices' shared look: the menu's own colours on a quiet panel.
private struct NoticeStyle: ViewModifier {
    @Environment(\.menuPalette) private var palette

    func body(content: Content) -> some View {
        content
            .foregroundStyle(palette.ink)
            .buttonStyle(NoticeButtonStyle())
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.hover))
    }
}

private struct NoticeButtonStyle: ButtonStyle {
    @Environment(\.menuPalette) private var palette

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(palette.ink)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background { Capsule().fill(palette.glass).overlay { Capsule().stroke(palette.rim, lineWidth: 0.5) } }
            .contentShape(Capsule())
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
    }
}

/// A notice's second, quieter text.
private struct NoticeDetail: View {
    let text: String
    @Environment(\.menuPalette) private var palette

    var body: some View {
        Text(text)
            .font(.system(size: 11))
            .foregroundStyle(palette.soft)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// A notice's symbol: amber when something needs attention.
private struct NoticeSymbol: View {
    let name: String
    var isWarning = false
    @Environment(\.menuPalette) private var palette

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 13))
            .foregroundStyle(isWarning ? palette.mic : palette.ink)
            .accessibilityHidden(true)
    }
}

/// "Ducky quit unexpectedly" with Send report / Show file / dismiss.
struct CrashBanner: View {
    let pending: CrashReporter.Pending
    let reporter: CrashReporter

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                NoticeSymbol(name: "exclamationmark.bubble.fill", isWarning: true)
                Text("Ducky quit unexpectedly")
                    .font(.system(size: 13, weight: .semibold))
                Spacer(minLength: 4)
                Button { reporter.dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
            NoticeDetail(text: "Sending a report helps fix it. It opens on GitHub so you can see exactly what's shared before submitting.")
            HStack(spacing: 6) {
                Button("Send report") { reporter.sendReport() }
                if pending.fileURL != nil {
                    Button("Show file") { reporter.showReportFile() }
                }
            }
        }
        .modifier(NoticeStyle())
    }
}

struct UpdateBanner: View {
    let update: AvailableUpdate
    let updates: UpdateModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            NoticeSymbol(name: failure == nil ? "arrow.down.circle.fill" : "exclamationmark.triangle.fill", isWarning: failure != nil)
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(title).font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 4)
                    if isBusy { ProgressView().controlSize(.small) }
                }
                if let failure { NoticeDetail(text: failure) }
                if !isBusy {
                    Group {
                        if failure == nil, update.canInstall, updates.canUpdateInPlace {
                            Button("Install and Relaunch", action: updates.updateNow)
                                .help("Downloads Ducky \(update.version), checks it, installs it and reopens Ducky")
                        } else {
                            Button("Download", action: updates.openDownloadPage)
                        }
                    }
                    .padding(.top, 6)
                }
            }
        }
        .modifier(NoticeStyle())
    }

    private var isBusy: Bool {
        switch updates.phase {
        case .downloading, .installing: true
        case .idle, .ready, .failed: false
        }
    }

    private var title: String {
        switch updates.phase {
        case .downloading: "Downloading Ducky \(update.version)…"
        case .installing: "Installing Ducky \(update.version)…"
        case .ready: "Ducky \(update.version) is ready"
        case .idle, .failed: "Ducky \(update.version) is out"
        }
    }

    private var failure: String? {
        if case .failed(let message) = updates.phase { return message }
        return nil
    }
}

/// Shown once, on the first popover after Ducky updated itself.
struct UpdatedBanner: View {
    let version: String
    let updates: UpdateModel

    var body: some View {
        HStack(spacing: 8) {
            NoticeSymbol(name: "checkmark.circle.fill")
            Text("Ducky updated to \(version)")
                .font(.system(size: 13, weight: .medium))
            Spacer(minLength: 4)
            Button("What's New") { updates.openReleaseNotes(for: version) }
        }
        .modifier(NoticeStyle())
    }
}

/// An output macOS refuses to run: apps "play" on it but nothing comes out.
struct SilentOutputBanner: View {
    let name: String
    let fallback: DeviceEntry?
    let model: AppModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            NoticeSymbol(name: "speaker.slash.fill", isWarning: true)
            VStack(alignment: .leading, spacing: 2) {
                Text("No sound from \(name)")
                    .font(.system(size: 13, weight: .semibold))
                NoticeDetail(text: "macOS can't start its audio. Unplug and replug its cable, or turn it off and on.")
                if let fallback {
                    Button("Use \(fallback.displayName)") { model.select(fallback, as: .output) }
                        .padding(.top, 6)
                }
            }
        }
        .modifier(NoticeStyle())
    }
}

struct PermissionBanner: View {
    let model: AppModel

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            NoticeSymbol(name: "waveform.badge.exclamationmark", isWarning: true)
            VStack(alignment: .leading, spacing: 8) {
                Text(model.captureStatus == .denied
                     ? "App volumes need System Audio Recording, which is off for Ducky."
                     : "App volumes need permission to pass app sound through Ducky.")
                    .font(.system(size: 13))
                    .fixedSize(horizontal: false, vertical: true)
                Button(model.captureStatus == .denied ? "Open Settings" : "Allow") { model.requestCapturePermission() }
            }
        }
        .modifier(NoticeStyle())
    }
}

struct Banner: View {
    let text: String
    let symbol: String
    let isWarning: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            NoticeSymbol(name: symbol, isWarning: isWarning)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
        }
        .modifier(NoticeStyle())
    }
}
