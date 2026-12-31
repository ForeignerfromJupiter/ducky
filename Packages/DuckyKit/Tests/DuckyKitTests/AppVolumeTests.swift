import Foundation
import Testing
@testable import DuckyKit

@Suite("Per-app volume plan")
struct AppVolumePlanTests {
    let benq = Fixtures.benq.uid, speakers = Fixtures.speakers.uid

    func snapshot(_ clients: [AudioClient]) -> AudioSnapshot {
        var s = Fixtures.snapshot(output: Fixtures.benq)
        s.clients = clients
        return s
    }

    let music = AudioClient(objectID: 50, pid: 500, appBundleID: "com.apple.Music", appName: "Music", isPlaying: true, outputDeviceUIDs: [Fixtures.benq.uid])
    let braveA = AudioClient(objectID: 60, pid: 600, appBundleID: "com.brave.Browser", appName: "Brave Browser", isPlaying: true, outputDeviceUIDs: [Fixtures.benq.uid, Fixtures.speakers.uid])
    let braveB = AudioClient(objectID: 61, pid: 601, appBundleID: "com.brave.Browser", appName: "Brave Browser", isPlaying: true, outputDeviceUIDs: [Fixtures.benq.uid])

    @Test func appsAtFullVolumeAreNeverTapped() {
        #expect(AppVolumePlan.specs(snapshot: snapshot([music, braveA]), settings: AppSettings()).isEmpty)
    }

    @Test func turnedDownAppGetsOneTapPerDeviceWithAllItsProcesses() {
        let settings = AppSettings(appVolumes: ["com.brave.Browser": 0.5])
        let specs = AppVolumePlan.specs(snapshot: snapshot([music, braveA, braveB]), settings: settings)
        #expect(specs == [
            TapSpec(appKey: "com.brave.Browser", deviceUID: benq, processObjectIDs: [60, 61], gain: 0.25),
            TapSpec(appKey: "com.brave.Browser", deviceUID: speakers, processObjectIDs: [60], gain: 0.25),
        ])
    }

    @Test func mutedAppGetsZeroGainEvenAtFullVolume() {
        let settings = AppSettings(mutedApps: ["com.apple.Music"])
        let specs = AppVolumePlan.specs(snapshot: snapshot([music]), settings: settings)
        #expect(specs.map(\.gain) == [0])
    }

    @Test func clientWithoutDevicesUsesTheDefaultOutput() {
        let silentDevices = AudioClient(objectID: 70, pid: 700, appBundleID: "com.example", appName: "Example", isPlaying: true)
        let specs = AppVolumePlan.specs(snapshot: snapshot([silentDevices]), settings: AppSettings(appVolumes: ["com.example": 0.3]))
        #expect(specs.map(\.deviceUID) == [benq])
    }

    @Test func backgroundAndRecordingOnlyAndOwnAggregatesAreSkipped() {
        let background = AudioClient(objectID: 80, pid: 800, appBundleID: "bg", appName: "bg", isPlaying: true, isBackground: true, outputDeviceUIDs: [benq])
        let recorder = AudioClient(objectID: 81, pid: 801, appBundleID: "rec", appName: "rec", isRecording: true, inputDeviceUIDs: [Fixtures.mic.uid])
        let ownAggregate = AudioClient(objectID: 82, pid: 802, appBundleID: "agg", appName: "agg", isPlaying: true,
                                       outputDeviceUIDs: [AppVolumePlan.aggregateUIDPrefix + "x"])
        let settings = AppSettings(appVolumes: ["bg": 0.1, "rec": 0.1, "agg": 0.1])
        #expect(AppVolumePlan.specs(snapshot: snapshot([background, recorder, ownAggregate]), settings: settings).isEmpty)
    }

    @Test func newTapsStartWithoutALoudMoment() {
        // Just pressed play: at its own volume from the first sample, also when muted.
        #expect(AppVolumePlan.startGain(target: 0.1, replacing: nil, wasPlaying: false) == 0.1)
        #expect(AppVolumePlan.startGain(target: 0, replacing: nil, wasPlaying: false) == 0)
        // Turned down while playing, or a call started: fade from full.
        #expect(AppVolumePlan.startGain(target: 0.1, replacing: nil, wasPlaying: true) == 1)
        // The browser added a process: carry on from the old tap, even halfway through a fade.
        #expect(AppVolumePlan.startGain(target: 0.1, replacing: 0.4, wasPlaying: true) == 0.4)
        #expect(AppVolumePlan.startGain(target: 0, replacing: 0, wasPlaying: true) == 0)
    }

    @Test func playingKeysCoverUntouchedAppsPerDevice() {
        let paused = AudioClient(objectID: 90, pid: 900, appBundleID: "com.example", appName: "Example", isRecording: true)
        #expect(AppVolumePlan.playingKeys(snapshot: snapshot([music, braveA, braveB, paused])) == [
            TapSpec.key(appKey: "com.apple.Music", deviceUID: benq),
            TapSpec.key(appKey: "com.brave.Browser", deviceUID: benq),
            TapSpec.key(appKey: "com.brave.Browser", deviceUID: speakers),
        ])
    }

    @Test func gainCurveIsSquaredAndClamped() {
        #expect(AppVolumePlan.gain(volume: 1, muted: false) == 1)
        #expect(AppVolumePlan.gain(volume: 0.5, muted: false) == 0.25)
        #expect(AppVolumePlan.gain(volume: 2, muted: false) == 1)
        #expect(AppVolumePlan.gain(volume: -1, muted: false) == 0)
        #expect(AppVolumePlan.gain(volume: 0.8, muted: true) == 0)
    }

    @MainActor @Test func storeDropsFullVolumeAndRemembersMute() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "AudioRouterTests-\(UUID().uuidString)/settings.json")
        let store = SettingsStore(fileURL: url)
        store.setAppVolume(0.4, appKey: "com.apple.Music")
        #expect(store.settings.appVolumes["com.apple.Music"] == 0.4)
        store.setAppMuted(true, appKey: "com.apple.Music")
        store.setAppVolume(1, appKey: "com.apple.Music")
        #expect(store.settings.appVolumes["com.apple.Music"] == nil)
        #expect(store.settings.mutedApps == ["com.apple.Music"])
        let reloaded = SettingsStore(fileURL: url).settings
        #expect(reloaded.mutedApps == ["com.apple.Music"])
    }
}

@Suite("Calls and ducking")
struct DuckingTests {
    let t0 = Date(timeIntervalSince1970: 2_000_000)
    let music = AudioClient(objectID: 50, pid: 500, appBundleID: "com.apple.Music", appName: "Music", isPlaying: true, outputDeviceUIDs: [Fixtures.benq.uid])
    let whatsapp = AudioClient(objectID: 90, pid: 900, appBundleID: "net.whatsapp.WhatsApp", appName: "WhatsApp", isPlaying: true, isRecording: true,
                               outputDeviceUIDs: [Fixtures.benq.uid], inputDeviceUIDs: [Fixtures.mic.uid])
    let dictation = AudioClient(objectID: 91, pid: 901, appBundleID: "com.example.dictation", appName: "Dictation", isRecording: true,
                                inputDeviceUIDs: [Fixtures.mic.uid])

    func snapshot(_ clients: [AudioClient]) -> AudioSnapshot {
        var s = Fixtures.snapshot(output: Fixtures.benq)
        s.clients = clients
        return s
    }

    @Test func anyAppUsingTheMicStartsACall() {
        var detector = CallDetector()
        let (state, _) = detector.evaluate(snapshot: snapshot([music, whatsapp]), settings: AppSettings(), now: t0)
        #expect(state.callApps == ["net.whatsapp.WhatsApp": "WhatsApp"])
        #expect(state.summary == "WhatsApp")
    }

    @Test func excludedAppsAndBackgroundProcessesDontStartACall() {
        var detector = CallDetector()
        let siri = AudioClient(objectID: 92, pid: 902, appName: "CoreSpeech", isRecording: true, isBackground: true)
        let settings = AppSettings(callTriggerExclusions: ["com.example.dictation"])
        #expect(!detector.evaluate(snapshot: snapshot([music, dictation, siri]), settings: settings, now: t0).state.isActive)
    }

    @Test func dictationAppsDontStartACallByDefault() {
        var detector = CallDetector()
        let hex = AudioClient(objectID: 93, pid: 903, appBundleID: "anomaly.hex", appName: "Hex", isPlaying: true, isRecording: true,
                              outputDeviceUIDs: [Fixtures.benq.uid], inputDeviceUIDs: [Fixtures.mic.uid])
        let unknownWhisper = AudioClient(objectID: 94, pid: 904, appBundleID: "com.example.notes", appName: "Super Whisper Notes", isRecording: true,
                                         inputDeviceUIDs: [Fixtures.mic.uid])
        let state = detector.evaluate(snapshot: snapshot([music, hex, unknownWhisper, whatsapp]), settings: AppSettings(), now: t0).state
        #expect(state.callApps == ["net.whatsapp.WhatsApp": "WhatsApp"])
    }

    @Test func talkingToAnAssistantIsntACall() {
        var detector = CallDetector()
        let claude = AudioClient(objectID: 95, pid: 905, appBundleID: "com.anthropic.claudefordesktop", appName: "Claude", isPlaying: true,
                                 isRecording: true, outputDeviceUIDs: [Fixtures.benq.uid], inputDeviceUIDs: [Fixtures.mic.uid])
        #expect(!detector.evaluate(snapshot: snapshot([music, claude]), settings: AppSettings(), now: t0).state.isActive)
        #expect(!AppSettings().triggersCall(appKey: "com.openai.chat", name: "ChatGPT"))
        // Someone who wants it back can tick "Starts a call".
        let optedIn = AppSettings(callTriggerInclusions: ["com.anthropic.claudefordesktop"])
        #expect(detector.evaluate(snapshot: snapshot([music, claude]), settings: optedIn, now: t0).state.isActive)
    }

    @Test func userChoiceWinsOverTheDictationDefault() {
        let settings = AppSettings(callTriggerExclusions: ["net.whatsapp.WhatsApp"], callTriggerInclusions: ["anomaly.hex"])
        #expect(settings.triggersCall(appKey: "anomaly.hex", name: "Hex"))
        #expect(!settings.triggersCall(appKey: "net.whatsapp.WhatsApp", name: "WhatsApp"))
        #expect(!AppSettings().triggersCall(appKey: "ANOMALY.HEX", name: nil))
        #expect(AppSettings().triggersCall(appKey: "us.zoom.xos", name: "zoom.us"))
    }

    @MainActor @Test func tickingStartsACallIsRememberedBothWays() {
        let url = FileManager.default.temporaryDirectory.appending(path: "AudioRouterTests-\(UUID().uuidString)/settings.json")
        let store = SettingsStore(fileURL: url)
        store.setTriggersCall(true, appKey: "anomaly.hex")
        #expect(store.settings.triggersCall(appKey: "anomaly.hex", name: "Hex"))
        store.setTriggersCall(false, appKey: "anomaly.hex")
        #expect(!store.settings.triggersCall(appKey: "anomaly.hex", name: "Hex"))
        #expect(store.settings.callTriggerInclusions.isEmpty)
        store.setTriggersCall(true, appKey: "anomaly.hex")
        store.resetApp("anomaly.hex")
        #expect(!store.settings.triggersCall(appKey: "anomaly.hex", name: "Hex"))
    }

    @Test func callStaysOnThroughGraceThenEnds() {
        var detector = CallDetector()
        let settings = AppSettings(callEndGraceSeconds: 5)
        _ = detector.evaluate(snapshot: snapshot([music, whatsapp]), settings: settings, now: t0)
        let quiet = snapshot([music])
        let during = detector.evaluate(snapshot: quiet, settings: settings, now: t0 + 2)
        #expect(during.state.summary == "WhatsApp")
        #expect(during.recheckAt == t0 + 5)
        #expect(!detector.evaluate(snapshot: quiet, settings: settings, now: t0 + 5.1).state.isActive)
    }

    @Test func otherAppsAreLoweredButNotTheCallApp() {
        let settings = AppSettings(appVolumes: ["com.apple.Music": 0.8], duckLevel: 0.3)
        let call = CallState(callApps: ["net.whatsapp.WhatsApp": "WhatsApp"])
        let specs = AppVolumePlan.specs(snapshot: snapshot([music, whatsapp]), settings: settings, call: call)
        #expect(specs.map(\.appKey) == ["com.apple.Music"])
        let expected = AppVolumePlan.gain(volume: 0.8 * 0.3, muted: false)
        #expect(abs(specs[0].gain - expected) < 0.0001)
    }

    @Test func aLevelPickedDuringACallCountsForThatCallOnly() {
        let settings = AppSettings(appVolumes: ["com.apple.Music": 0.8], duckLevel: 0.3)
        let call = CallState(callApps: ["net.whatsapp.WhatsApp": "WhatsApp"])
        let playing = snapshot([music, whatsapp])
        let levels = Dictionary(uniqueKeysWithValues: AppVolumePlan.playingKeys(snapshot: playing).map { ($0, Float(0.6)) })
        let during = AppVolumePlan.specs(snapshot: playing, settings: settings, call: call, callLevels: levels)
        #expect(during.map(\.gain) == [AppVolumePlan.gain(volume: 0.6, muted: false)])
        let after = AppVolumePlan.specs(snapshot: playing, settings: settings, callLevels: levels)
        #expect(after.map(\.gain) == [AppVolumePlan.gain(volume: 0.8, muted: false)])
    }

    @Test func neverLowerAndDuckingOffAreRespected() {
        let call = CallState(callApps: ["net.whatsapp.WhatsApp": "WhatsApp"])
        let exempt = AppSettings(neverLowerApps: ["com.apple.Music"])
        #expect(AppVolumePlan.specs(snapshot: snapshot([music, whatsapp]), settings: exempt, call: call).isEmpty)
        let off = AppSettings(lowerOthersDuringCalls: false)
        #expect(AppVolumePlan.specs(snapshot: snapshot([music, whatsapp]), settings: off, call: call).isEmpty)
    }

    @Test func summaryListsSeveralApps() {
        let call = CallState(callApps: ["a": "Zoom", "b": "Slack", "c": "Brave Browser"])
        #expect(call.summary == "Brave Browser, Slack and Zoom")
    }
}

@Suite("One app on two devices (Meet + YouTube in Brave)")
struct SplitAppTests {
    let benq = Fixtures.benq.uid, speakers = Fixtures.speakers.uid
    // System output is the monitor; Meet's output set to the MacBook speakers; YouTube
    // follows the system output. One Brave audio process plays on both and uses the mic.
    var brave: AudioClient {
        AudioClient(objectID: 60, pid: 600, appBundleID: "com.brave.Browser", appName: "Brave Browser", isPlaying: true, isRecording: true,
                    outputDeviceUIDs: [Fixtures.benq.uid, Fixtures.speakers.uid], inputDeviceUIDs: [Fixtures.mic.uid])
    }
    var snapshot: AudioSnapshot {
        var s = Fixtures.snapshot(output: Fixtures.benq)
        s.clients = [brave]
        return s
    }
    let call = CallState(callApps: ["com.brave.Browser": "Brave Browser"])

    @Test func mediaPartIsLoweredAndCallPartIsNot() {
        let specs = AppVolumePlan.specs(snapshot: snapshot, settings: AppSettings(duckLevel: 0.3), call: call)
        #expect(specs.map(\.deviceUID) == [benq])
        #expect(abs(specs[0].gain - 0.09) < 0.0001)
        #expect(AppVolumePlan.isLowered(appKey: "com.brave.Browser", deviceUID: benq, settings: AppSettings(), call: call, snapshot: snapshot))
        #expect(!AppVolumePlan.isLowered(appKey: "com.brave.Browser", deviceUID: speakers, settings: AppSettings(), call: call, snapshot: snapshot))
    }

    @Test func callAppOnOneDeviceIsNeverLowered() {
        var single = snapshot
        single.clients = [AudioClient(objectID: 60, pid: 600, appBundleID: "com.brave.Browser", appName: "Brave Browser", isPlaying: true,
                                      isRecording: true, outputDeviceUIDs: [benq])]
        #expect(AppVolumePlan.specs(snapshot: single, settings: AppSettings(), call: call).isEmpty)
    }

    @Test func perDeviceVolumeTouchesOnlyThatDevice() {
        let settings = AppSettings(appDeviceVolumes: [TapSpec.key(appKey: "com.brave.Browser", deviceUID: benq): 0.5])
        let specs = AppVolumePlan.specs(snapshot: snapshot, settings: settings, call: .none)
        #expect(specs.map(\.deviceUID) == [benq])
        #expect(specs[0].gain == 0.25)
    }

    @MainActor @Test func storeKeepsPerDeviceOverridesUntilAnAppWideChange() {
        let url = FileManager.default.temporaryDirectory.appending(path: "AudioRouterTests-\(UUID().uuidString)/settings.json")
        let store = SettingsStore(fileURL: url)
        store.setAppVolume(0.5, appKey: "com.brave.Browser", deviceUID: benq)
        store.setAppVolume(1, appKey: "com.brave.Browser", deviceUID: speakers) // same as app-wide → no entry
        #expect(store.settings.appDeviceVolumes == [TapSpec.key(appKey: "com.brave.Browser", deviceUID: benq): 0.5])
        store.setAppVolume(0.7, appKey: "com.brave.Browser")
        #expect(store.settings.appDeviceVolumes.isEmpty)
        #expect(store.settings.appVolumes["com.brave.Browser"] == 0.7)
    }
}
