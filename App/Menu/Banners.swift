import DuckyKit
import SwiftUI

/// "On a call · WhatsApp — other apps lowered to 30%", with a switch to stop lowering.
struct CallBanner: View {
    let model: AppModel

    var body: some View {
        let lowering = model.store.settings.lowerOthersDuringCalls
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "phone.fill")
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .frame(width: 24, height: 24)
                    .background(Circle().fill(.green))
                VStack(alignment: .leading, spacing: 1) {
                    Text("On a call · \(model.call.summary)")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text(lowering ? "Other apps lowered to \(Int((model.store.settings.duckLevel * 100).rounded()))%" : "Other apps not lowered")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                MiniSwitch(title: "Lower other apps", isOn: Binding(
                    get: { lowering },
                    set: { model.setLowerOthersDuringCalls($0) }
                ))
                .help("Lower other apps while you're on a call")
            }
            callDevicesRow
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.green.opacity(0.12)))
    }

    /// "Switch to MacBook Pro Speakers and MacBook Pro Microphone?" or "Using … for this call".
    @ViewBuilder private var callDevicesRow: some View {
        if let suggestion = model.callSuggestion {
            VStack(alignment: .leading, spacing: 6) {
                Text("Switch to \(model.describe(suggestion)) for this call?")
                    .font(.system(size: 11))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Button("Switch") { model.acceptCallSwitch() }
                        .controlSize(.small)
                        .keyboardShortcut(.defaultAction)
                    Button("Not now") { model.dismissCallSwitch() }
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.green.opacity(0.10)))
            .padding(.top, 8)
        } else if let switched = model.switchedForCall {
            Label("Using \(model.describe(switched)) for this call; switching back after", systemImage: "arrow.triangle.swap")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.top, 8)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// "Staying on BenQ PD2706QN and MacBook Pro Microphone" with Unlock.
struct LockBanner: View {
    let model: AppModel

    var body: some View {
        let settings = model.store.settings
        let devices = [model.deviceName(settings.lockedOutputUID), model.deviceName(settings.lockedInputUID)]
            .compactMap { $0 }.joined(separator: " and ")
        HStack(spacing: 8) {
            Image(systemName: "lock.fill")
                .foregroundStyle(Color.accentColor)
            Text(devices.isEmpty ? "Devices locked" : "Staying on \(devices)")
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Unlock") { model.toggleLock() }
                .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.10)))
    }
}

/// "Ducky quit unexpectedly" with Send report / Show file / dismiss.
struct CrashBanner: View {
    let pending: CrashReporter.Pending
    let reporter: CrashReporter

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.bubble.fill")
                    .foregroundStyle(.orange)
                Text("Ducky quit unexpectedly")
                    .font(.system(size: 12, weight: .semibold))
                Spacer(minLength: 4)
                Button { reporter.dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("Dismiss")
            }
            Text("Sending a report helps fix it. It opens on GitHub so you can see exactly what's shared before submitting.")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 6) {
                Button("Send report") { reporter.sendReport() }
                    .controlSize(.small)
                if pending.fileURL != nil {
                    Button("Show file") { reporter.showReportFile() }
                        .controlSize(.small)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

struct UpdateBanner: View {
    let update: AvailableUpdate
    let updates: UpdateModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: failure == nil ? "arrow.down.circle.fill" : "exclamationmark.triangle.fill")
                .foregroundStyle(failure == nil ? Color.accentColor : .orange)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                if let failure {
                    Text(failure)
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 4)
            switch updates.phase {
            case .downloading, .installing:
                ProgressView().controlSize(.small)
            case .failed:
                Button("Download", action: updates.openDownloadPage)
                    .controlSize(.small)
            case .idle, .ready:
                if update.canInstall && updates.canUpdateInPlace {
                    Button("Update", action: updates.updateNow)
                        .controlSize(.small)
                        .help("Download, check and install Ducky \(update.version), then reopen Ducky")
                } else {
                    Button("Download", action: updates.openDownloadPage)
                        .controlSize(.small)
                }
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.accentColor.opacity(0.10)))
    }

    private var title: String {
        switch updates.phase {
        case .downloading: "Downloading Ducky \(update.version)…"
        case .installing: "Installing Ducky \(update.version)…"
        case .ready: "Ducky \(update.version) is ready to install"
        case .idle, .failed: "Ducky \(update.version) is available"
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
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.green)
            Text("Ducky updated to \(version)")
                .font(.system(size: 11, weight: .medium))
            Spacer(minLength: 4)
            Button("What's New") { updates.openReleaseNotes(for: version) }
                .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.green.opacity(0.10)))
    }
}

/// An output macOS refuses to run: apps "play" on it but nothing comes out.
struct SilentOutputBanner: View {
    let name: String
    let fallback: DeviceEntry?
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "speaker.slash.fill")
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 1) {
                Text("No sound from \(name)")
                    .font(.system(size: 11, weight: .medium))
                Text("macOS can't start its audio. Unplug and replug its cable, or turn it off and on.")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if let fallback {
                Button("Use \(fallback.displayName)") { model.select(fallback, as: .output) }
                    .controlSize(.small)
            }
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

struct PermissionBanner: View {
    let model: AppModel

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "waveform.badge.exclamationmark")
                .foregroundStyle(.orange)
            Text(model.captureStatus == .denied
                 ? "App volumes need System Audio Recording, which is off for Ducky."
                 : "App volumes need permission to pass app sound through Ducky.")
                .font(.system(size: 11))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button(model.captureStatus == .denied ? "Open Settings" : "Allow") { model.requestCapturePermission() }
                .controlSize(.small)
        }
        .padding(8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.12)))
    }
}

struct Banner: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        Label {
            Text(text).fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: symbol).foregroundStyle(tint)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(tint.opacity(0.12)))
    }
}
