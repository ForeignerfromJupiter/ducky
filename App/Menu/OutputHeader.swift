import DuckyKit
import SwiftUI

/// Where the sound goes: the output's name and a round button per output. When a call would sound better
/// on the Mac, that output's button says so.
struct OutputHeader: View {
    let model: AppModel
    @Binding var open: OpenPicker?
    @FocusState private var isMoveFocused: Bool
    @FocusState private var isMoveBackFocused: Bool
    @Namespace private var selection
    @Environment(\.menuPalette) private var palette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var callTarget: DeviceEntry? {
        guard let uid = model.callSuggestion?.outputUID else { return nil }
        return model.outputs.first { $0.uid == uid }
    }

    var body: some View {
        let target = callTarget
        let buttons = MenuOutputs.buttons(model.outputs, priority: model.store.settings.outputPriority, callTarget: target?.uid)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                if target != nil { notNow.transition(.opacity) } else { title.transition(.opacity) }
                Spacer(minLength: 0)
                ForEach(buttons.shown) { entry in
                    if entry.uid == target?.uid { moveButton(entry) } else { outputButton(entry) }
                }
                if buttons.more > 0 { moreButton(count: buttons.more) }
            }
            .frame(height: 36)
            .animation(reduceMotion ? nil : .interpolatingSpring(stiffness: 320, damping: 27.9), value: model.activeOutput?.uid)
            .animation(reduceMotion ? .easeOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.86), value: target?.uid)
            if open == .allApps {
                DevicePicker(title: "Play all apps on", entries: model.outputs, selected: model.activeOutput?.uid,
                             choose: { model.select($0, as: .output); open = nil }, close: { open = nil })
                    .padding(.top, 10)
            }
            callLine(target: target)
        }
    }

    // MARK: Name

    private var title: some View {
        let name = model.activeOutput?.displayName ?? "No output"
        return VStack(alignment: .leading, spacing: 0) {
            Text("Sound plays on")
                .font(.system(size: 11))
                .foregroundStyle(palette.soft)
                .lineLimit(1)
            ViewThatFits(in: .horizontal) {
                Text(name)
                Text(MenuOutputs.shortName(name))
            }
            .font(.system(size: 16, weight: .semibold))
            .tracking(-0.1)
            .lineLimit(1)
            .foregroundStyle(palette.ink)
        }
        .help(name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Sound plays on \(name)")
        .accessibilityAddTraits(.isHeader)
    }

    // MARK: Buttons

    private func outputButton(_ entry: DeviceEntry) -> some View {
        Button {
            open = nil
            model.select(entry, as: .output)
        } label: {
            Image(systemName: entry.menuSymbol)
                .symbolRenderingMode(.monochrome)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(entry.isActive ? palette.inverse : palette.ink)
                .frame(width: 32, height: 32)
                .background {
                    ZStack {
                        Circle().fill(palette.button)
                        if entry.isActive { Circle().fill(palette.ink).matchedGeometryEffect(id: "disc", in: selection) }
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if entry.isActive, model.isLocked { lockMark }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .help(entry.isActive ? "Sound plays on \(entry.displayName)" : "Play on \(entry.displayName)")
        .accessibilityLabel(entry.displayName + (entry.isActive && model.isLocked ? ", locked" : ""))
        .accessibilityAddTraits(entry.isActive ? .isSelected : [])
    }

    private func moreButton(count: Int) -> some View {
        Button { open = open == .allApps ? nil : .allApps } label: {
            Text("+\(count)")
                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                .foregroundStyle(palette.ink)
                .frame(width: 32, height: 32)
                .background { Circle().fill(palette.button) }
                .overlay { if open == .allApps { Circle().strokeBorder(palette.ink, lineWidth: 2).padding(-2) } }
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .help("All outputs")
        .accessibilityLabel("\(count) more outputs")
    }

    private var lockMark: some View {
        Image(systemName: "lock.fill")
            .font(.system(size: 7, weight: .bold))
            .foregroundStyle(palette.inverse)
            .frame(width: 14, height: 14)
            .background { Circle().fill(palette.ink).overlay { Circle().strokeBorder(palette.solid, lineWidth: 1.5).padding(-1.5) } }
            .offset(x: 2, y: 2)
    }

    // MARK: Call

    private var notNow: some View {
        Button("Not now") { model.dismissCallSwitch() }
            .buttonStyle(QuietButtonStyle())
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(palette.soft)
            .fixedSize()
            .padding(.horizontal, -9)
            .help("Keep the call here")
    }

    private func moveButton(_ entry: DeviceEntry) -> some View {
        Button {
            let byKeyboard = isMoveFocused
            open = nil
            model.acceptCallSwitch()
            if byKeyboard { isMoveBackFocused = true }
        } label: {
            HStack(spacing: 7) {
                Text("Move call").font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Image(systemName: entry.menuSymbol).symbolRenderingMode(.monochrome).font(.system(size: 14, weight: .medium))
            }
            .foregroundStyle(palette.inverse)
            .padding(.horizontal, 11)
            .frame(height: 32)
            .background { Capsule().fill(palette.call) }
            .contentShape(Capsule())
        }
        .buttonStyle(PressStyle())
        .keyboardShortcut(.defaultAction)
        .focused($isMoveFocused)
        .fixedSize()
        .help("Play the call on \(entry.displayName)")
        .accessibilityLabel("Move the call to \(entry.displayName)")
        .transition(.scale(scale: 0.4, anchor: .trailing).combined(with: .opacity))
    }

    /// One line, only when there's something to say about where the call plays.
    @ViewBuilder private func callLine(target: DeviceEntry?) -> some View {
        if let target {
            let here = MenuOutputs.shortName(model.activeOutput?.displayName ?? "this output")
            callText("Call is on \(here). Move it to \(MenuOutputs.shortName(target.displayName))?").padding(.top, 7)
        } else if model.call.isActive, model.callWasMoved {
            HStack(spacing: 6) {
                callText("Call moved here")
                Spacer(minLength: 0)
                moveBack
            }
            .padding(.top, 7)
        }
    }

    private func callText(_ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "phone.fill").font(.system(size: 11))
            Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
        }
        .foregroundStyle(palette.call)
        .frame(height: 17)
        .help(model.call.summary)
        .accessibilityElement(children: .combine)
    }

    private var moveBack: some View {
        let previous = model.previousCallOutput
        return Button { model.moveCallBack() } label: {
            Text(previous.map { "Back to \(MenuOutputs.shortName($0))" } ?? "Move back")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(palette.ink)
                .lineLimit(1)
        }
        .buttonStyle(QuietButtonStyle(padding: 8, height: 24))
        .fixedSize()
        .padding(.trailing, -8)
        .padding(.vertical, -4)
        .focused($isMoveBackFocused)
        .help(previous.map { "Move the call back to \($0)" } ?? "Move the call back")
        .accessibilityLabel(previous.map { "Move the call back to \($0)" } ?? "Move the call back")
    }
}

/// Gives way a little while pressed.
struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.scaleEffect(configuration.isPressed ? 0.93 : 1)
    }
}
