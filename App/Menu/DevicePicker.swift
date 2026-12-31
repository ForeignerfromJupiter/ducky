import DuckyKit
import SwiftUI

/// Which choice is open in the menu; only one at a time.
enum OpenPicker: Equatable {
    case allApps
    case app(String)
    case microphone
}

/// The panel under a row: one tile per device, with its name.
struct DevicePicker: View {
    let title: String
    let entries: [DeviceEntry]
    let selected: String?
    /// The app's colour; nil for a choice that isn't one app's.
    var color: Color?
    let choose: (DeviceEntry) -> Void
    let close: () -> Void
    @Environment(\.menuPalette) private var palette

    var body: some View {
        let names = MenuOutputs.names(entries), isGrid = entries.count > 3
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
                .padding(.horizontal, 2)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 6), count: isGrid ? 2 : max(entries.count, 1)), spacing: 6) {
                ForEach(entries) { tile($0, name: names[$0.uid] ?? $0.displayName, isGrid: isGrid) }
            }
        }
        .padding(10)
        .background { RoundedRectangle(cornerRadius: 14, style: .continuous).fill(palette.well) }
        .background {
            Button("Close", action: close).keyboardShortcut(.cancelAction).buttonStyle(.plain).opacity(0).frame(width: 0, height: 0)
                .focusable(false).allowsHitTesting(false).accessibilityHidden(true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }

    private func tile(_ entry: DeviceEntry, name: String, isGrid: Bool) -> some View {
        let isOn = entry.uid == selected
        let layout = isGrid ? AnyLayout(HStackLayout(spacing: 7)) : AnyLayout(VStackLayout(spacing: 4))
        return Button { choose(entry) } label: {
            layout {
                Image(systemName: entry.menuSymbol)
                    .symbolRenderingMode(.monochrome)
                    .font(.system(size: isGrid ? 14 : 16, weight: .medium))
                    .frame(width: isGrid ? 20 : nil, height: 19)
                Text(name).font(.system(size: isGrid ? 13 : 12, weight: .semibold)).lineLimit(1)
            }
            .foregroundStyle(!isOn ? palette.ink : color == nil ? palette.inverse : palette.onColor)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: isGrid ? .leading : .center)
            .frame(height: isGrid ? 38 : 56)
            .background { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(isOn ? color ?? palette.ink : palette.button) }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(PressStyle())
        .help(entry.displayName)
        .accessibilityLabel(entry.displayName)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// A round button that opens a choice, showing what's chosen now.
struct PickerButton: View {
    let symbol: String
    let isOpen: Bool
    /// Set when an app plays somewhere else than the rest.
    var color: Color?
    let action: () -> Void
    @Environment(\.menuPalette) private var palette

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(color == nil ? palette.ink : palette.onColor)
                .frame(width: 30, height: 30)
                .background { Circle().fill(color ?? palette.button) }
                .overlay { if isOpen { Circle().strokeBorder(palette.ink, lineWidth: 2).padding(-2) } }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }
}

extension DeviceEntry {
    /// The Mac's own microphone looks like the Mac: the row already has a microphone in front.
    var menuSymbol: String { icon == .microphone && transport == .builtIn ? DeviceIcon.laptop.symbolName : icon.symbolName }
}
