import Foundation
import Testing
@testable import DuckyKit

@Suite("Scenes")
struct SceneTests {
    let devices = [Fixtures.benq, Fixtures.speakers, Fixtures.mic, Fixtures.sony, Fixtures.sonyMic]
    let music = "com.example.music", player = "com.example.player"

    private func settings() -> AppSettings {
        var s = AppSettings(appVolumes: [music: 0.3], appDeviceVolumes: ["com.example.player|x": 0.2], movieModeApps: [player],
                            knownApps: [music: "Music", player: "Player", "com.example.quiet": "Quiet"])
        for device in devices { s.devices[device.uid] = DeviceRecord(device: device) }
        DevicePriority.normalize(&s)
        return s
    }

    private func capture(_ s: AppSettings, output: AudioDevice = Fixtures.benq, input: AudioDevice = Fixtures.mic, volume: OutputVolume? = OutputVolume(level: 0.5)) -> AudioScene {
        AudioScene(capturing: "Film", snapshot: Fixtures.snapshot(devices: devices, output: output, input: input), outputVolume: volume, settings: s)
    }

    @Test func savingThenChangingEverythingThenApplyingBringsItBack() {
        let before = settings()
        let scene = capture(before)
        #expect(scene.outputUID == Fixtures.benq.uid)
        #expect(scene.outputLevel == 0.5)
        var now = before
        now.appVolumes = [player: 0.1]
        now.mutedApps = [music]
        now.movieModeApps = [music]
        now.appDeviceVolumes = ["com.example.music|y": 0.9]
        let snapshot = Fixtures.snapshot(devices: devices)
        #expect(!scene.matches(snapshot: snapshot, settings: now))
        scene.applyApps(to: &now)
        #expect(now == before)
        #expect(scene.matches(snapshot: snapshot, settings: now))
    }

    @Test func appsMetAfterSavingAreLeftAlone() {
        let scene = capture(settings())
        var now = settings()
        now.knownApps["com.example.new"] = "New"
        now.appVolumes["com.example.new"] = 0.2
        scene.applyApps(to: &now)
        #expect(now.appVolumes["com.example.new"] == 0.2)
        // An app at 100% when saved does go back to 100%.
        now.appVolumes["com.example.quiet"] = 0.1
        scene.applyApps(to: &now)
        #expect(now.appVolumes["com.example.quiet"] == nil)
    }

    @Test func aMutedOutputKeepsItsVolumeOutOfTheScene() {
        #expect(capture(settings(), volume: OutputVolume(level: 0.5, isMuted: true)).outputLevel == nil)
        #expect(capture(settings(), volume: nil).outputLevel == nil)
    }

    @Test func theMicIsSavedOnlyWhenPickedByHand() {
        #expect(capture(settings()).inputUID == nil)
        #expect(capture(settings(), output: Fixtures.sony, input: Fixtures.mic).inputUID == nil)
        #expect(capture(settings(), output: Fixtures.sony, input: Fixtures.sonyMic).inputUID == Fixtures.sonyMic.uid)
        var manual = settings()
        manual.micFollowsOutput = false
        #expect(capture(manual).inputUID == Fixtures.mic.uid)
    }

    @Test func anotherOutputLeavesTheSceneButItsVolumeDoesNot() {
        let s = settings()
        let scene = capture(s)
        #expect(!scene.matches(snapshot: Fixtures.snapshot(devices: devices, output: Fixtures.sony), settings: s))
        #expect(scene.matches(snapshot: Fixtures.snapshot(devices: devices), settings: s))
    }

    @Test func aScenesMicSurvivesTheOutputChange() {
        var engine = AutoSwitchEngine()
        let s = settings(), now = Date(timeIntervalSince1970: 0)
        engine.holdMic(Fixtures.sonyMic.uid, with: Fixtures.sony.uid)
        let benq = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.mic)
        // An unrelated change first: still waiting for the output.
        #expect(engine.evaluate(old: benq, new: benq, settings: s, now: now).isEmpty)
        let sony = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.mic)
        #expect(engine.evaluate(old: benq, new: sony, settings: s, now: now) == [.input: Fixtures.sonyMic.uid])
        // Leaving and coming back: the usual rules again.
        let sonyMicOn = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        let back = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.sonyMic)
        #expect(engine.evaluate(old: sonyMicOn, new: back, settings: s, now: now) == [.input: Fixtures.mic.uid])
        #expect(engine.evaluate(old: benq, new: sony, settings: s, now: now).isEmpty)
    }

    @Test func aHeldMicIsDroppedWhenTheSoundGoesElsewhere() {
        var engine = AutoSwitchEngine()
        let s = settings(), now = Date(timeIntervalSince1970: 0)
        engine.holdMic(Fixtures.sonyMic.uid, with: Fixtures.sony.uid)
        let benq = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.mic)
        let speakers = Fixtures.snapshot(devices: devices, output: Fixtures.speakers, input: Fixtures.mic)
        let sony = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.mic)
        #expect(engine.evaluate(old: benq, new: speakers, settings: s, now: now).isEmpty)
        #expect(engine.evaluate(old: speakers, new: sony, settings: s, now: now).isEmpty)
    }

    @Test func aSceneWithoutAMicGoesBackToTheRules() {
        var engine = AutoSwitchEngine()
        var s = settings()
        let now = Date(timeIntervalSince1970: 0)
        let picked = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.sonyMic)
        engine.holdMic(Fixtures.sonyMic.uid, with: Fixtures.sony.uid)
        #expect(engine.returnMicToRules(for: Fixtures.sony.uid, snapshot: picked, settings: s, mic: MicContext()) == Fixtures.mic.uid)
        // The hold is gone too.
        let benq = Fixtures.snapshot(devices: devices, output: Fixtures.benq, input: Fixtures.mic)
        let sony = Fixtures.snapshot(devices: devices, output: Fixtures.sony, input: Fixtures.mic)
        #expect(engine.evaluate(old: benq, new: sony, settings: s, now: now).isEmpty)
        #expect(engine.returnMicToRules(for: Fixtures.sony.uid, snapshot: sony, settings: s, mic: MicContext()) == nil)
        s.lockDevices = true
        #expect(engine.returnMicToRules(for: Fixtures.sony.uid, snapshot: picked, settings: s, mic: MicContext()) == nil)
    }

    @Test func iconsAreGuessedFromTheName() {
        #expect(AudioScene.suggestedSymbol(for: "Movie night") == "film")
        #expect(AudioScene.suggestedSymbol(for: "WORK") == "briefcase")
        #expect(AudioScene.suggestedSymbol(for: "Network") == AudioScene.symbols[0])
        #expect(AudioScene(name: "Night").symbol == "moon")
    }

    @MainActor @Test func theStoreSavesUpdatesMovesAndDeletes() {
        let url = FileManager.default.temporaryDirectory.appending(path: "ducky-scenes-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SettingsStore(fileURL: url)
        let film = store.saveScene(AudioScene(name: "Film", outputLevel: 0.5))
        store.updateScene(film) { $0.symbol = "star" }
        // Same name: the setup is replaced, not duplicated; the icon stays.
        #expect(store.saveScene(AudioScene(name: "film", outputLevel: 0.7)) == film)
        #expect(store.settings.scenes.count == 1)
        #expect(store.settings.scenes[0].outputLevel == 0.7)
        #expect(store.settings.scenes[0].symbol == "star")
        store.saveScene(AudioScene(name: "Work"))
        let night = store.saveScene(AudioScene(name: "Night"))
        store.moveScenes(fromOffsets: [2], toOffset: 0)
        #expect(store.settings.scenes.map(\.name) == ["Night", "Film", "Work"])
        store.moveScenes(fromOffsets: [0], toOffset: 3)
        #expect(store.settings.scenes.map(\.name) == ["Film", "Work", "Night"])
        store.deleteScene(night)
        #expect(store.settings.lastSceneID == nil)
        #expect(SettingsStore(fileURL: url).settings.scenes == store.settings.scenes)
    }
}
