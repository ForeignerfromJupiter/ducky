import CoreAudio
import Foundation
import Testing
@testable import DuckyKit

@Suite("One app on another output")
struct AppRoutesTests {
    let benq = Fixtures.benq.uid, speakers = Fixtures.speakers.uid, sony = Fixtures.sony.uid
    let brave = "com.brave.Browser", music = "com.apple.Music"

    func client(_ id: UInt32, _ key: String, on uids: [String], playing: Bool = true) -> AudioClient {
        AudioClient(objectID: id, pid: Int32(id), appBundleID: key, appName: key, isPlaying: playing, outputDeviceUIDs: uids)
    }

    func snapshot(_ clients: [AudioClient], devices: [AudioDevice] = Fixtures.all, output: AudioDevice = Fixtures.benq) -> AudioSnapshot {
        var snapshot = Fixtures.snapshot(devices: devices, output: output)
        snapshot.clients = clients
        return snapshot
    }

    var both: AudioSnapshot { snapshot([client(1, brave, on: [benq]), client(2, music, on: [benq])]) }

    @Test func onlyTheChosenAppMoves() {
        let settings = AppSettings(appOutputs: [brave: sony])
        #expect(AppVolumePlan.specs(snapshot: both, settings: settings) == [
            TapSpec(appKey: brave, deviceUID: sony, processObjectIDs: [1], gain: 1, isMoved: true),
        ])
        let heard = AppRoutes.heard(both, settings: settings)
        #expect(AppActivityList.apps(on: sony, direction: .output, snapshot: heard).map(\.key) == [brave])
        #expect(AppActivityList.apps(on: benq, direction: .output, snapshot: heard).map(\.key) == [music])
    }

    @Test func itsOwnVolumeAndMuteGoWithIt() {
        var settings = AppSettings(appVolumes: [brave: 0.5], appOutputs: [brave: sony])
        #expect(AppVolumePlan.specs(snapshot: both, settings: settings).map(\.gain) == [0.25])
        settings.mutedApps = [brave]
        #expect(AppVolumePlan.specs(snapshot: both, settings: settings).map(\.gain) == [0])
    }

    /// Meet on the MacBook speakers and YouTube on the monitor: "Brave on the headphones" means all of Brave.
    @Test func anAppOnSeveralOutputsMovesAsOne() {
        let split = snapshot([client(1, brave, on: [benq]), client(3, brave, on: [speakers, sony])])
        #expect(AppVolumePlan.specs(snapshot: split, settings: AppSettings(appOutputs: [brave: sony])) == [
            TapSpec(appKey: brave, deviceUID: sony, processObjectIDs: [1, 3], gain: 1, isMoved: true),
        ])
    }

    @Test func nothingToDoWhenItPlaysThereAnyway() {
        let there = snapshot([client(1, brave, on: [sony])], output: Fixtures.sony)
        #expect(AppVolumePlan.specs(snapshot: there, settings: AppSettings(appOutputs: [brave: sony])).isEmpty)
    }

    @Test func aDisconnectedOutputIsLeftOutAndRemembered() {
        let gone = snapshot([client(1, brave, on: [benq])], devices: Fixtures.all.filter { $0.uid != sony })
        let settings = AppSettings(appOutputs: [brave: sony])
        #expect(AppRoutes.active(settings: settings, snapshot: gone).isEmpty)
        #expect(AppVolumePlan.specs(snapshot: gone, settings: settings).isEmpty)
        #expect(AppRoutes.heard(gone, settings: settings) == gone)
        #expect(AppRoutes.active(settings: settings, snapshot: both) == [brave: sony])
    }

    @Test func pickingAnOutput() {
        #expect(AppRoutes.choice(sony, appKey: brave, snapshot: both) == sony)
        #expect(AppRoutes.choice(benq, appKey: brave, snapshot: both) == nil)
        // An app that chose the MacBook speakers itself has to be moved to the Mac's output too.
        let ownPick = snapshot([client(1, brave, on: [speakers])])
        #expect(AppRoutes.choice(benq, appKey: brave, snapshot: ownPick) == benq)
        #expect(AppRoutes.choice(speakers, appKey: brave, snapshot: ownPick) == nil)
        #expect(AppRoutes.choice(benq, appKey: music, snapshot: ownPick) == nil)
    }

    @Test func aMovingAppFadesInFromSilence() {
        #expect(AppVolumePlan.startGain(target: 0.5, replacing: nil, wasPlaying: true, isMoving: true) == 0)
        #expect(AppVolumePlan.startGain(target: 0.5, replacing: 0.3, wasPlaying: true, isMoving: true) == 0.3)
    }

    @Test @MainActor func storingAndForgetting() throws {
        let url = FileManager.default.temporaryDirectory.appending(path: "ducky-routes-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let store = SettingsStore(fileURL: url)
        store.setAppOutput(sony, appKey: brave)
        store.setAppOutput(speakers, appKey: music)
        #expect(SettingsStore(fileURL: url).settings.appOutputs == [brave: sony, music: speakers])
        // Everything moves to the headphones: Brave is nothing special any more, Music still is.
        store.clearAppOutputs(to: sony)
        #expect(store.settings.appOutputs == [music: speakers])
        store.setAppOutput(nil, appKey: music)
        #expect(store.settings.appOutputs.isEmpty)
    }

    @Test func scenesRememberIt() throws {
        var settings = AppSettings(appOutputs: [brave: sony], knownApps: [brave: "Brave", music: "Music"])
        let scene = AudioScene(capturing: "Film", snapshot: both, outputVolume: nil, settings: settings)
        #expect(scene.apps[brave]?.outputUID == sony)
        #expect(scene.apps[music]?.outputUID == nil)
        #expect(scene.matches(snapshot: both, settings: settings))
        settings.appOutputs = [music: speakers]
        #expect(!scene.matches(snapshot: both, settings: settings))
        scene.applyApps(to: &settings)
        #expect(settings.appOutputs == [brave: sony])
        // Scenes saved before this existed still load.
        let old = Data(#"{"volume":0.5,"isMuted":false,"movieMode":false,"deviceVolumes":{}}"#.utf8)
        #expect(try JSONDecoder().decode(AudioScene.AppState.self, from: old).outputUID == nil)
    }

    @Test func headphonesOfOneAppDisconnect() {
        let settings = AppSettings(appOutputs: [brave: sony])
        let now = Date(timeIntervalSince1970: 1_000)
        let left = Fixtures.all.filter { $0.uid != sony }
        func lowers(_ clients: [AudioClient]) -> Bool {
            var quiet = HeadphonesGuard()
            let old = AppRoutes.heard(snapshot(clients), settings: settings), new = AppRoutes.heard(snapshot(clients, devices: left), settings: settings)
            quiet.observe(old: old, new: new, settings: settings, now: now)
            return quiet.shouldLower(benq, snapshot: new, settings: settings, now: now)
        }
        #expect(lowers([client(1, brave, on: [benq])]))
        // Music was playing on the monitor all along, at a level someone is listening to.
        #expect(!lowers([client(1, brave, on: [benq]), client(2, music, on: [benq])]))
    }

    /// Stereo onto outputs with another layout.
    @Test func spreadingStereo() {
        func spread(_ layout: [UInt32]) -> [[Float]] {
            let frames = 2, stereo: [Float] = [0.2, 0.6, -0.4, 0]
            let list = AudioBufferList.allocate(maximumBuffers: layout.count)
            defer { list.forEach { $0.mData?.deallocate() }; free(list.unsafeMutablePointer) }
            for (index, channels) in layout.enumerated() {
                let count = frames * Int(channels), data = UnsafeMutablePointer<Float>.allocate(capacity: count)
                data.initialize(repeating: 9, count: count)
                list[index] = AudioBuffer(mNumberChannels: channels, mDataByteSize: UInt32(count * 4), mData: data)
            }
            ProcessTap.spread(stereo, frames: frames, over: list)
            return list.map { buffer in
                (0..<Int(buffer.mDataByteSize) / 4).map { buffer.mData!.assumingMemoryBound(to: Float.self)[$0] }
            }
        }
        #expect(spread([1]) == [[0.4, -0.2]])
        #expect(spread([4]) == [[0.2, 0.6, 0, 0, -0.4, 0, 0, 0]])
        #expect(spread([1, 1, 1]) == [[0.2, -0.4], [0.6, 0], [0, 0]])
    }
}
