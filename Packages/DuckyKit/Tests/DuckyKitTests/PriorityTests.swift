import Foundation
import Testing
@testable import DuckyKit

private func settings(recording devices: [AudioDevice], autoSwitch: Bool = true, micFollowsOutput: Bool = true, headsetMicOnlyForCalls: Bool = false) -> AppSettings {
    var settings = AppSettings(autoSwitch: autoSwitch, micFollowsOutput: micFollowsOutput, headsetMicOnlyForCalls: headsetMicOnlyForCalls)
    for device in devices { settings.devices[device.uid] = DeviceRecord(device: device) }
    DevicePriority.normalize(&settings)
    return settings
}

@Suite("Priority lists")
struct PriorityListTests {
    @Test func defaultOutputOrderMatchesPRD() {
        // PRD media list: aux, then Bluetooth, then BenQ, then MacBook speakers.
        let s = settings(recording: Fixtures.all)
        #expect(s.outputPriority == [
            Fixtures.headphones.uid, Fixtures.sony.uid, Fixtures.benq.uid, Fixtures.speakers.uid,
            Fixtures.aggregate.uid, Fixtures.teams.uid,
        ])
    }

    @Test func defaultInputOrderPrefersHeadsetMicThenMacBook() {
        let s = settings(recording: Fixtures.all)
        #expect(s.inputPriority == [Fixtures.sonyMic.uid, Fixtures.mic.uid, Fixtures.iPhoneMic.uid, Fixtures.teams.uid])
    }

    @Test func newDeviceIsInsertedByRankWithoutDisturbingUserOrder() {
        var s = settings(recording: [Fixtures.benq, Fixtures.speakers])
        s.outputPriority = [Fixtures.speakers.uid, Fixtures.benq.uid] // user put speakers first
        s.devices[Fixtures.sony.uid] = DeviceRecord(device: Fixtures.sony)
        s.devices[Fixtures.headphones.uid] = DeviceRecord(device: Fixtures.headphones)
        DevicePriority.normalize(&s)
        // Each new device goes before the first existing device that ranks lower.
        #expect(s.outputPriority == [Fixtures.headphones.uid, Fixtures.sony.uid, Fixtures.speakers.uid, Fixtures.benq.uid])
    }

    @Test func forgottenDevicesLeaveTheLists() {
        var s = settings(recording: [Fixtures.benq, Fixtures.sony])
        s.devices[Fixtures.sony.uid] = nil
        DevicePriority.normalize(&s)
        #expect(s.outputPriority == [Fixtures.benq.uid])
    }

    @Test func preferredSkipsDisconnectedAndHiddenDevices() {
        var s = settings(recording: Fixtures.all)
        s.devices[Fixtures.headphones.uid]?.hidden = true
        let snapshot = Fixtures.snapshot(devices: [Fixtures.benq, Fixtures.speakers, Fixtures.mic, Fixtures.headphones])
        #expect(DevicePriority.preferredDevice(for: .output, snapshot: snapshot, settings: s)?.uid == Fixtures.benq.uid)
        #expect(DevicePriority.preferredDevice(for: .input, snapshot: snapshot, settings: s)?.uid == Fixtures.mic.uid)
    }

    @Test func preferredFallsBackToRankForUnrecordedDevices() {
        let snapshot = Fixtures.snapshot(devices: [Fixtures.speakers, Fixtures.benq])
        #expect(DevicePriority.preferredDevice(for: .output, snapshot: snapshot, settings: AppSettings())?.uid == Fixtures.benq.uid)
    }

    @Test func moveInVisibleListKeepsHiddenSlots() {
        // Full list: A, hidden H, B, C. Visible: A, B, C. Drag C to the top.
        let moved = DevicePriority.move(visible: ["A", "B", "C"], fromOffsets: IndexSet(integer: 2), toOffset: 0, in: ["A", "H", "B", "C"])
        #expect(moved == ["C", "H", "A", "B"])
    }

    @Test func moveDownUsesSwiftUIOffsetSemantics() {
        // SwiftUI's onMove passes the destination *before* removal: moving A below B is toOffset 2.
        #expect(DevicePriority.move(visible: ["A", "B", "C"], fromOffsets: IndexSet(integer: 0), toOffset: 2, in: ["A", "B", "C"]) == ["B", "A", "C"])
    }

    @Test func entriesHideHiddenDevicesAndKeepDisconnected() {
        let s = settings(recording: Fixtures.all)
        let snapshot = Fixtures.snapshot(devices: [Fixtures.benq, Fixtures.speakers, Fixtures.mic])
        let outputs = DevicePriority.entries(for: .output, snapshot: snapshot, settings: s)
        #expect(outputs.map(\.uid) == [Fixtures.headphones.uid, Fixtures.sony.uid, Fixtures.benq.uid, Fixtures.speakers.uid, Fixtures.aggregate.uid])
        #expect(outputs.filter(\.isConnected).map(\.uid) == [Fixtures.benq.uid, Fixtures.speakers.uid])
        #expect(outputs.first { $0.uid == Fixtures.benq.uid }?.isActive == true)
    }

    @MainActor @Test func storeBuildsListsForOldSettingsFiles() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "AudioRouterTests-\(UUID().uuidString)/settings.json")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let json = #"{ "devices": { "BuiltInSpeakerDevice": { "lastKnownName": "MacBook Pro Speakers", "transport": "bltn", "hasOutput": true } } }"#
        try Data(json.utf8).write(to: url)
        let s = SettingsStore(fileURL: url).settings
        #expect(s.outputPriority == ["BuiltInSpeakerDevice"])
        #expect(s.autoSwitch)
        // …and written back, so the CLI and the next launch see the same lists.
        let saved = try JSONDecoder().decode(AppSettings.self, from: Data(contentsOf: url))
        #expect(saved.outputPriority == ["BuiltInSpeakerDevice"])
    }
}

@Suite("Auto-switch engine")
struct AutoSwitchEngineTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    let desk = [Fixtures.benq, Fixtures.speakers, Fixtures.mic]

    @Test func connectingHeadsetSwitchesOutputAndInputToIt() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all)
        let old = Fixtures.snapshot(devices: desk)
        let new = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic])
        let switches = engine.evaluate(old: old, new: new, settings: s, now: t0)
        #expect(switches == [.output: Fixtures.sony.uid, .input: Fixtures.sonyMic.uid])
    }

    @Test func userOrderingTheMacBookMicFirstKeepsIt() {
        var engine = AutoSwitchEngine()
        var s = settings(recording: Fixtures.all, micFollowsOutput: false)
        s.inputPriority = [Fixtures.mic.uid, Fixtures.sonyMic.uid]
        let old = Fixtures.snapshot(devices: desk)
        // macOS moved the input to the headset mic as the headset connected (observed on macOS 27).
        let new = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic], input: Fixtures.sonyMic)
        let switches = engine.evaluate(old: old, new: new, settings: s, now: t0)
        #expect(switches[.input] == Fixtures.mic.uid)
    }

    @Test func macOSLateSwitchInsideWindowIsUndone() {
        var engine = AutoSwitchEngine()
        var s = settings(recording: Fixtures.all, micFollowsOutput: false)
        s.inputPriority = [Fixtures.mic.uid, Fixtures.sonyMic.uid]
        let before = Fixtures.snapshot(devices: desk)
        let connected = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic], output: Fixtures.sony)
        _ = engine.evaluate(old: before, new: connected, settings: s, now: t0)
        // 1 s later macOS switches the input by itself.
        let hijacked = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic], output: Fixtures.sony, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: connected, new: hijacked, settings: s, now: t0 + 1)[.input] == Fixtures.mic.uid)
    }

    @Test func manualChangeAfterWindowIsRespected() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all, micFollowsOutput: false)
        let before = Fixtures.snapshot(devices: desk)
        let connected = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic], output: Fixtures.sony, input: Fixtures.sonyMic)
        _ = engine.evaluate(old: before, new: connected, settings: s, now: t0)
        // 10 s later the user picks the monitor in Control Center.
        let manual = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic], output: Fixtures.benq, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: connected, new: manual, settings: s, now: t0 + 10).isEmpty)
    }

    @Test func manualMenuSelectionClosesTheWindow() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all, micFollowsOutput: false)
        let before = Fixtures.snapshot(devices: desk)
        let connected = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic], output: Fixtures.sony, input: Fixtures.sonyMic)
        _ = engine.evaluate(old: before, new: connected, settings: s, now: t0)
        engine.userDidSelect(.output)
        let manual = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic], output: Fixtures.benq, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: connected, new: manual, settings: s, now: t0 + 0.5).isEmpty)
    }

    @Test func disconnectingTheActiveOutputFallsBackByPriority() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all)
        let old = Fixtures.snapshot(devices: desk + [Fixtures.headphones], output: Fixtures.headphones)
        // Aux unplugged; macOS picked the MacBook speakers.
        let new = Fixtures.snapshot(devices: desk, output: Fixtures.speakers)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0) == [.output: Fixtures.benq.uid])
    }

    @Test func hiddenDeviceConnectingDoesNotWinButMacOSSwitchIsUndone() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all)
        let old = Fixtures.snapshot(devices: desk)
        let new = Fixtures.snapshot(devices: desk + [Fixtures.iPhoneMic], input: Fixtures.iPhoneMic)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0) == [.input: Fixtures.mic.uid])
    }

    @Test func nothingHappensWhenAutoSwitchIsOff() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all, autoSwitch: false)
        let old = Fixtures.snapshot(devices: desk)
        let new = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic])
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0).isEmpty)
    }

    @Test func launchSnapshotNeverSwitches() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all)
        let first = Fixtures.snapshot(devices: desk + [Fixtures.sony, Fixtures.sonyMic])
        #expect(engine.evaluate(old: AudioSnapshot(), new: first, settings: s, now: t0).isEmpty)
    }

    @Test func volumeOnlyChangesDoNothing() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all)
        var old = Fixtures.snapshot(devices: desk, output: Fixtures.speakers)
        old.defaultOutputVolume = OutputVolume(level: 0.5)
        var new = old
        new.defaultOutputVolume = OutputVolume(level: 0.6)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0).isEmpty)
    }
}

@Suite("Mic follows the sound")
struct MicFollowsOutputTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    let devices = [Fixtures.benq, Fixtures.speakers, Fixtures.mic, Fixtures.sony, Fixtures.sonyMic]

    @Test func soundMovingToTheMonitorTakesTheMacMic() {
        // The reported case: headset still connected, sound moved to the BenQ (no mic) long after connecting.
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all)
        let old = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        let new = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0 + 60) == [.input: Fixtures.mic.uid])
    }

    @Test func soundMovingToMacSpeakersTakesTheMacMic() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all)
        let old = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        let new = Fixtures.snapshot(devices: devices, output: Fixtures.speakers, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0 + 60) == [.input: Fixtures.mic.uid])
    }

    @Test func soundMovingToTheHeadsetTakesItsMic() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all)
        let old = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.mic)
        let new = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.mic)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0 + 60) == [.input: Fixtures.sonyMic.uid])
    }

    @Test func headsetMicWinsOverAHigherMacMic() {
        // Even with the Mac mic first in the list, sound on the headset means the headset's mic.
        var engine = AutoSwitchEngine()
        var s = settings(recording: Fixtures.all)
        s.inputPriority = [Fixtures.mic.uid, Fixtures.sonyMic.uid]
        let old = Fixtures.snapshot(devices: [Fixtures.benq, Fixtures.speakers, Fixtures.mic])
        let new = Fixtures.snapshot(devices: devices)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0) == [.output: Fixtures.sony.uid, .input: Fixtures.sonyMic.uid])
    }

    @Test func oneDeviceHeadsetUsesItself() {
        let s = settings(recording: Fixtures.all + [Fixtures.combinedHeadset])
        let snapshot = Fixtures.snapshot(devices: [Fixtures.speakers, Fixtures.mic, Fixtures.combinedHeadset])
        #expect(DevicePriority.micForOutput(Fixtures.combinedHeadset.uid, snapshot: snapshot, settings: s)?.uid == Fixtures.combinedHeadset.uid)
        // …and isn't picked for sound elsewhere.
        #expect(DevicePriority.micForOutput(Fixtures.speakers.uid, snapshot: snapshot, settings: s)?.uid == Fixtures.mic.uid)
    }

    @Test func aMicListedAboveTheMacMicIsUsedForSpeakers() {
        // A USB mic bought later slots in through the Input list.
        let usbMic = AudioDevice(uid: "USB-MIC", objectID: 120, name: "Desk Mic", transport: .usb, inputChannels: 1)
        var s = settings(recording: Fixtures.all + [usbMic])
        s.inputPriority = [Fixtures.sonyMic.uid, usbMic.uid, Fixtures.mic.uid]
        let snapshot = Fixtures.snapshot(devices: devices + [usbMic])
        #expect(DevicePriority.micForOutput(Fixtures.benq.uid, snapshot: snapshot, settings: s)?.uid == usbMic.uid)
        #expect(DevicePriority.micForOutput(Fixtures.sony.uid, snapshot: snapshot, settings: s)?.uid == Fixtures.sonyMic.uid)
    }

    @Test func manualMicPickStaysWhileTheSoundStaysPut() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all)
        let old = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.mic)
        let new = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0 + 60).isEmpty)
    }

    @Test func offMeansTheOldRules() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all, micFollowsOutput: false)
        let old = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        let new = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0 + 60).isEmpty)
    }

    @Test func autoSwitchOffMeansNothing() {
        var engine = AutoSwitchEngine()
        let s = settings(recording: Fixtures.all, autoSwitch: false)
        let old = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        let new = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: old, new: new, settings: s, now: t0 + 60).isEmpty)
    }

    @Test func settingIsOnByDefaultAndOldFilesLoad() throws {
        #expect(AppSettings().micFollowsOutput)
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"autoSwitch":true}"#.utf8))
        #expect(old.micFollowsOutput)
        var off = AppSettings()
        off.micFollowsOutput = false
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(off)).micFollowsOutput == false)
    }
}

@Suite("Output health")
struct OutputHealthTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    let devices = [Fixtures.benq, Fixtures.speakers, Fixtures.mic, Fixtures.sony, Fixtures.sonyMic]

    func playing(on uids: [String], name: String = "IINA") -> AudioClient {
        AudioClient(pid: 42, appBundleID: "com.colliderli.iina", appName: name, isPlaying: true, isRecording: false, isBackground: false, outputDeviceUIDs: uids, inputDeviceUIDs: [])
    }

    func snapshot(_ clients: [AudioClient]) -> AudioSnapshot {
        var s = Fixtures.snapshot(devices: devices, output: Fixtures.benq)
        s.clients = clients
        return s
    }

    @Test func onlyOutputsWithAppsPlayingAreProbed() {
        var health = OutputHealth()
        #expect(health.devicesToProbe(snapshot: snapshot([]), now: t0).isEmpty)
        let s = snapshot([playing(on: [Fixtures.benq.uid, AppVolumePlan.aggregateUIDPrefix + "x", "gone-device"])])
        #expect(health.devicesToProbe(snapshot: s, now: t0) == [Fixtures.benq.uid])
    }

    @Test func workingDeviceIsReprobedEvery30Seconds() {
        var health = OutputHealth()
        let s = snapshot([playing(on: [Fixtures.benq.uid])])
        _ = health.devicesToProbe(snapshot: s, now: t0)
        health.record(uid: Fixtures.benq.uid, canPlay: true)
        #expect(health.devicesToProbe(snapshot: s, now: t0 + 10).isEmpty)
        #expect(health.devicesToProbe(snapshot: s, now: t0 + 30) == [Fixtures.benq.uid])
    }

    @Test func silentDeviceIsFlaggedRecheckedAndCleared() {
        var health = OutputHealth()
        let s = snapshot([playing(on: [Fixtures.benq.uid])])
        _ = health.devicesToProbe(snapshot: s, now: t0)
        health.record(uid: Fixtures.benq.uid, canPlay: false)
        #expect(health.silent == [Fixtures.benq.uid])
        // Never probed while nothing plays there (each probe of a stuck device keeps the Mac awake).
        #expect(health.devicesToProbe(snapshot: snapshot([]), now: t0 + 10).isEmpty)
        // Re-checked every 10 s while something plays, so the warning clears once it works.
        #expect(health.devicesToProbe(snapshot: s, now: t0 + 5).isEmpty)
        #expect(health.devicesToProbe(snapshot: s, now: t0 + 20) == [Fixtures.benq.uid])
        health.record(uid: Fixtures.benq.uid, canPlay: nil)
        #expect(health.silent == [Fixtures.benq.uid])
        health.record(uid: Fixtures.benq.uid, canPlay: true)
        #expect(health.silent.isEmpty)
    }

    @Test func disconnectedDeviceIsForgotten() {
        var health = OutputHealth()
        _ = health.devicesToProbe(snapshot: snapshot([playing(on: [Fixtures.sony.uid])]), now: t0)
        health.record(uid: Fixtures.sony.uid, canPlay: false)
        var gone = Fixtures.snapshot(devices: [Fixtures.benq, Fixtures.speakers, Fixtures.mic], output: Fixtures.benq)
        gone.clients = []
        #expect(health.devicesToProbe(snapshot: gone, now: t0 + 60).isEmpty)
        #expect(health.silent.isEmpty)
    }

    @Test func fallbackSkipsSilentDevices() {
        let s = settings(recording: Fixtures.all)
        let snap = Fixtures.snapshot(devices: [Fixtures.benq, Fixtures.speakers, Fixtures.mic], output: Fixtures.benq)
        #expect(OutputHealth.fallback(excluding: [Fixtures.benq.uid], snapshot: snap, settings: s)?.uid == Fixtures.speakers.uid)
        #expect(OutputHealth.fallback(excluding: [], snapshot: snap, settings: s)?.uid == Fixtures.benq.uid)
    }
}

@Suite("Headset mic only for calls")
struct HeadsetMicForCallsTests {
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    let devices = [Fixtures.benq, Fixtures.speakers, Fixtures.mic, Fixtures.sony, Fixtures.sonyMic]
    let idle = MicContext(), onCall = MicContext(isOnCall: true)
    let s = settings(recording: Fixtures.all, headsetMicOnlyForCalls: true)

    func mic(_ output: AudioDevice, _ context: MicContext, devices: [AudioDevice]? = nil, _ settings: AppSettings? = nil) -> String? {
        DevicePriority.micForOutput(output.uid, snapshot: Fixtures.snapshot(devices: devices ?? self.devices), settings: settings ?? s, context: context)?.uid
    }

    @Test func soundOnTheHeadsetKeepsTheMacMicUntilACall() {
        #expect(AppSettings().headsetMicOnlyForCalls)
        #expect(mic(Fixtures.sony, idle) == Fixtures.mic.uid)
        #expect(mic(Fixtures.sony, onCall) == Fixtures.sonyMic.uid)
        #expect(mic(Fixtures.benq, onCall) == Fixtures.mic.uid)
        // One-device Bluetooth headsets too.
        #expect(mic(Fixtures.combinedHeadset, idle, devices: [Fixtures.mic, Fixtures.combinedHeadset]) == Fixtures.mic.uid)
    }

    @Test func aWiredHeadsetsMicIsAlwaysFine() {
        let usb = AudioDevice(uid: "USB-HEADSET", objectID: 130, name: "USB Headset", transport: .usb, inputChannels: 1, outputChannels: 2)
        #expect(mic(usb, idle, devices: [Fixtures.mic, usb]) == usb.uid)
    }

    @Test func theHeadsetMicIsUsedWhenNothingElseWorks() {
        #expect(mic(Fixtures.sony, idle, devices: [Fixtures.sony, Fixtures.sonyMic]) == Fixtures.sonyMic.uid)
        // Lid closed: the Mac's mic is listed but hears nothing.
        #expect(mic(Fixtures.sony, MicContext(lidClosed: true)) == Fixtures.sonyMic.uid)
        let usbMic = AudioDevice(uid: "USB-MIC", objectID: 120, name: "Desk Mic", transport: .usb, inputChannels: 1)
        #expect(mic(Fixtures.sony, MicContext(lidClosed: true), devices: devices + [usbMic]) == usbMic.uid)
    }

    @Test func connectingTheHeadsetUndoesMacOSTakingItsMic() {
        var engine = AutoSwitchEngine()
        let before = Fixtures.snapshot(devices: [Fixtures.benq, Fixtures.speakers, Fixtures.mic])
        let after = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: before, new: after, settings: s, mic: idle, now: t0) == [.input: Fixtures.mic.uid])
    }

    @Test func aCallTakesTheHeadsetMicAndGivesItBack() {
        var engine = AutoSwitchEngine()
        let playing = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.mic)
        #expect(engine.micAfterChange(from: idle, to: onCall, snapshot: playing, settings: s) == Fixtures.sonyMic.uid)
        let calling = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        #expect(engine.micAfterChange(from: onCall, to: idle, snapshot: calling, settings: s) == Fixtures.mic.uid)
        // Sound on the monitor: nothing to move.
        let monitor = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.mic)
        #expect(engine.micAfterChange(from: idle, to: onCall, snapshot: monitor, settings: s) == nil)
    }

    @Test func aMicPickedByHandIsLeftAlone() {
        var engine = AutoSwitchEngine()
        let usbMic = AudioDevice(uid: "USB-MIC", objectID: 120, name: "Desk Mic", transport: .usb, inputChannels: 1)
        var s = s
        s.inputPriority = [Fixtures.mic.uid, usbMic.uid, Fixtures.sonyMic.uid]
        let picked = Fixtures.snapshot(devices: devices + [usbMic], output: Fixtures.sony, input: usbMic)
        #expect(engine.micAfterChange(from: idle, to: onCall, snapshot: picked, settings: s) == nil)
        #expect(engine.micAfterChange(from: onCall, to: idle, snapshot: picked, settings: s) == nil)
    }

    @Test func aHeadsetMicPickedByHandStaysAfterTheCall() {
        var engine = AutoSwitchEngine()
        let picked = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        #expect(engine.micAfterChange(from: idle, to: onCall, snapshot: picked, settings: s) == nil)
        #expect(engine.micAfterChange(from: onCall, to: idle, snapshot: picked, settings: s) == nil)
    }

    @Test func aHeadsetThatConnectsDuringACallIsLeftAfterIt() {
        // macOS had already taken its mic, so Ducky agreed without switching anything.
        var engine = AutoSwitchEngine()
        let before = Fixtures.snapshot(devices: [Fixtures.benq, Fixtures.speakers, Fixtures.mic])
        let calling = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: before, new: calling, settings: s, mic: onCall, now: t0).isEmpty)
        #expect(engine.micAfterChange(from: onCall, to: idle, snapshot: calling, settings: s) == Fixtures.mic.uid)
    }

    @Test func lockedOrTurnedOffChangesNothing() {
        var engine = AutoSwitchEngine()
        let playing = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.mic)
        var locked = s, off = s, noFollow = s
        locked.lockDevices = true
        off.headsetMicOnlyForCalls = false
        noFollow.micFollowsOutput = false
        for settings in [locked, off, noFollow] {
            #expect(engine.micAfterChange(from: idle, to: onCall, snapshot: playing, settings: settings) == nil)
        }
        #expect(mic(Fixtures.sony, idle, off) == Fixtures.sonyMic.uid)
    }
}
