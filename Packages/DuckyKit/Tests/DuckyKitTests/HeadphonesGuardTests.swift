import Foundation
import Testing
@testable import DuckyKit

struct HeadphonesGuardTests {
    static let start = Date(timeIntervalSinceReferenceDate: 0)
    let settings = AppSettings()
    let withoutSony = Fixtures.all.filter { $0.uid != Fixtures.sony.uid && $0.uid != Fixtures.sonyMic.uid }

    func snapshot(_ output: AudioDevice, devices: [AudioDevice] = Fixtures.all, playingOn: AudioDevice? = nil) -> AudioSnapshot {
        var snapshot = Fixtures.snapshot(devices: devices, output: output)
        if let playingOn {
            snapshot.clients = [AudioClient(objectID: 7, pid: 70, appBundleID: "com.example.music", appName: "Music",
                                            isPlaying: true, outputDeviceUIDs: [playingOn.uid])]
        }
        return snapshot
    }

    func lowers(_ quiet: inout HeadphonesGuard, _ device: AudioDevice, in snapshot: AudioSnapshot, settings: AppSettings? = nil, after: TimeInterval = 0) -> Bool {
        quiet.shouldLower(device.uid, snapshot: snapshot, settings: settings ?? self.settings, now: Self.start + after)
    }

    @Test func playingHeadphonesDisconnect() {
        var quiet = HeadphonesGuard()
        let new = snapshot(Fixtures.speakers, devices: withoutSony, playingOn: Fixtures.speakers)
        quiet.observe(old: snapshot(Fixtures.sony, playingOn: Fixtures.sony), new: new, settings: settings, now: Self.start)
        #expect(lowers(&quiet, Fixtures.speakers, in: new))
        // Once per output, so turning it back up sticks.
        #expect(!lowers(&quiet, Fixtures.speakers, in: new, after: 1))
        // Auto-switch moving on to the monitor lowers that too, but only for a moment.
        #expect(lowers(&quiet, Fixtures.benq, in: new, after: 1))
        #expect(!lowers(&quiet, Fixtures.headphones, in: new, after: 1))
    }

    @Test func theWindowCloses() {
        var quiet = HeadphonesGuard()
        let new = snapshot(Fixtures.speakers, devices: withoutSony)
        quiet.observe(old: snapshot(Fixtures.sony, playingOn: Fixtures.sony), new: new, settings: settings, now: Self.start)
        #expect(!lowers(&quiet, Fixtures.speakers, in: new, after: 3.1))
    }

    @Test func nothingPlaying() {
        var quiet = HeadphonesGuard()
        let new = snapshot(Fixtures.speakers, devices: withoutSony)
        quiet.observe(old: snapshot(Fixtures.sony), new: new, settings: settings, now: Self.start)
        #expect(!lowers(&quiet, Fixtures.speakers, in: new))
    }

    /// macOS moves the sound, or the app pauses, a moment before the headphones leave the list.
    @Test func theOutputChangesBeforeTheDeviceGoes() {
        var quiet = HeadphonesGuard()
        let between = snapshot(Fixtures.speakers)
        let new = snapshot(Fixtures.speakers, devices: withoutSony)
        quiet.observe(old: snapshot(Fixtures.sony, playingOn: Fixtures.sony), new: between, settings: settings, now: Self.start)
        #expect(!lowers(&quiet, Fixtures.speakers, in: between))
        quiet.observe(old: between, new: new, settings: settings, now: Self.start + 1)
        #expect(lowers(&quiet, Fixtures.speakers, in: new, after: 1))
    }

    @Test func headphonesTurnedOffLongAfterTheSoundMoved() {
        var quiet = HeadphonesGuard()
        let between = snapshot(Fixtures.speakers, playingOn: Fixtures.speakers)
        let new = snapshot(Fixtures.speakers, devices: withoutSony, playingOn: Fixtures.speakers)
        quiet.observe(old: snapshot(Fixtures.sony, playingOn: Fixtures.sony), new: between, settings: settings, now: Self.start)
        quiet.observe(old: between, new: new, settings: settings, now: Self.start + 60)
        #expect(!lowers(&quiet, Fixtures.speakers, in: new, after: 60))
    }

    @Test func pickingTheSpeakersYourselfIsLeftAlone() {
        var quiet = HeadphonesGuard()
        let between = snapshot(Fixtures.speakers, playingOn: Fixtures.speakers)
        let new = snapshot(Fixtures.speakers, devices: withoutSony, playingOn: Fixtures.speakers)
        quiet.userDidSelect(now: Self.start)
        quiet.observe(old: snapshot(Fixtures.sony, playingOn: Fixtures.sony), new: between, settings: settings, now: Self.start)
        quiet.observe(old: between, new: new, settings: settings, now: Self.start + 1)
        #expect(!lowers(&quiet, Fixtures.speakers, in: new, after: 1))
        // Later disconnects count again.
        quiet.observe(old: snapshot(Fixtures.sony, playingOn: Fixtures.sony), new: new, settings: settings, now: Self.start + 10)
        #expect(lowers(&quiet, Fixtures.speakers, in: new, after: 10))
    }

    @Test func speakersDisconnectingOrTheSettingOffDoNothing() {
        var quiet = HeadphonesGuard()
        let noMonitor = snapshot(Fixtures.speakers, devices: Fixtures.all.filter { $0.uid != Fixtures.benq.uid })
        quiet.observe(old: snapshot(Fixtures.benq, playingOn: Fixtures.benq), new: noMonitor, settings: settings, now: Self.start)
        #expect(!lowers(&quiet, Fixtures.speakers, in: noMonitor))

        let off = AppSettings(lowerWhenHeadphonesDisconnect: false)
        let new = snapshot(Fixtures.speakers, devices: withoutSony)
        quiet.observe(old: snapshot(Fixtures.sony, playingOn: Fixtures.sony), new: new, settings: off, now: Self.start)
        #expect(!lowers(&quiet, Fixtures.speakers, in: new, settings: off))
    }

    @Test func reconnectingCancelsIt() {
        var quiet = HeadphonesGuard()
        let gone = snapshot(Fixtures.speakers, devices: withoutSony)
        quiet.observe(old: snapshot(Fixtures.sony, playingOn: Fixtures.sony), new: gone, settings: settings, now: Self.start)
        quiet.observe(old: gone, new: snapshot(Fixtures.sony), settings: settings, now: Self.start + 1)
        #expect(!lowers(&quiet, Fixtures.speakers, in: snapshot(Fixtures.sony), after: 1))
    }
}

struct VolumeTextTests {
    @Test(arguments: [("45", 0.45), ("45%", 0.45), (" 7 % ", 0.07), ("12,5", 0.125), ("150", 1), ("-5", 0), ("0", 0)] as [(String, Float)])
    func numbers(text: String, level: Float) throws {
        #expect(abs(try #require(VolumeText.level(from: text)) - level) < 0.0001)
    }

    @Test(arguments: ["", "%", "loud", "nan", "inf", "4 5"])
    func notNumbers(text: String) { #expect(VolumeText.level(from: text) == nil) }
}
