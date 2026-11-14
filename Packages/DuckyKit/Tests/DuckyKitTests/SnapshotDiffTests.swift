import Testing
@testable import DuckyKit

@Suite("SnapshotDiff")
struct SnapshotDiffTests {
    @Test func reportsConnectDisconnectAndDefaultChange() {
        let old = Fixtures.snapshot(devices: [Fixtures.benq, Fixtures.speakers, Fixtures.mic])
        let new = Fixtures.snapshot(devices: [Fixtures.speakers, Fixtures.mic, Fixtures.sony], output: Fixtures.sony)
        let diff = SnapshotDiff(old: old, new: new)
        #expect(diff.changes == [
            .added(Fixtures.sony),
            .removed(Fixtures.benq),
            .defaultChanged(role: .output, oldUID: Fixtures.benq.uid, newUID: Fixtures.sony.uid),
        ])
        #expect(diff.lines(old: old, new: new).last == "* default output: BenQ PD2706QN → WH-1000XM5")
    }

    @Test func objectIDChangeAloneIsNotAChange() {
        let reconnected = AudioDevice(uid: Fixtures.benq.uid, objectID: 555, name: Fixtures.benq.name, transport: .displayPort, outputChannels: 2)
        let diff = SnapshotDiff(old: Fixtures.snapshot(devices: [Fixtures.benq]), new: Fixtures.snapshot(devices: [reconnected]))
        #expect(diff.isEmpty)
    }

    @Test func streamChangeIsReported() {
        let headset = Fixtures.combinedHeadset
        let a2dp = AudioDevice(uid: headset.uid, name: headset.name, transport: .bluetooth, outputChannels: 2)
        let old = Fixtures.snapshot(devices: [a2dp])
        let new = Fixtures.snapshot(devices: [headset])
        #expect(SnapshotDiff(old: old, new: new).lines(old: old, new: new) == ["~ changed      Airdopes 141: in 0 → 1"])
    }
}

@Suite("DeviceQuery")
struct DeviceQueryTests {
    let devices = Fixtures.all

    @Test func matchesUIDExactly() {
        #expect(DeviceQuery.resolve("BuiltInSpeakerDevice", in: devices, for: .output) == .found(Fixtures.speakers))
    }

    @Test func matchesNameCaseInsensitively() {
        #expect(DeviceQuery.resolve("benq pd2706qn", in: devices, for: .output) == .found(Fixtures.benq))
    }

    @Test func matchesUniqueSubstringForRole() {
        // "MacBook" matches speakers and mic, but only speakers can be an output.
        // Same for the split XM: one name, resolved per role.
        #expect(DeviceQuery.resolve("XM", in: devices, for: .output) == .found(Fixtures.sony))
        #expect(DeviceQuery.resolve("XM", in: devices, for: .input) == .found(Fixtures.sonyMic))
        #expect(DeviceQuery.resolve("MacBook", in: devices, for: .output) == .found(Fixtures.speakers))
        #expect(DeviceQuery.resolve("MacBook", in: devices, for: .input) == .found(Fixtures.mic))
    }

    @Test func reportsAmbiguityAndMisses() {
        guard case .ambiguous(let matches) = DeviceQuery.resolve("o", in: devices, for: .output) else {
            Issue.record("expected ambiguous"); return
        }
        #expect(matches.count > 1)
        #expect(DeviceQuery.resolve("Microphone", in: devices, for: .output) == .notFound)
    }
}

@Suite("Apps playing and recording")
struct AppActivityTests {
    let braveAudio = AudioClient(pid: 10, bundleID: "com.brave.Browser.helper", appBundleID: "com.brave.Browser", appName: "Brave Browser",
                                 isPlaying: true, outputDeviceUIDs: [Fixtures.benq.uid])
    let braveSecondHelper = AudioClient(pid: 11, bundleID: "com.brave.Browser.helper", appBundleID: "com.brave.Browser", appName: "Brave Browser",
                                        isPlaying: true, isRecording: true, outputDeviceUIDs: [Fixtures.benq.uid], inputDeviceUIDs: [Fixtures.mic.uid])
    let music = AudioClient(pid: 12, appBundleID: "com.apple.Music", appName: "Music", isPlaying: true)

    @Test func helpersOfOneAppAreMergedUnderTheirDevice() {
        var snapshot = Fixtures.snapshot()
        snapshot.clients = [braveAudio, braveSecondHelper]
        #expect(AppActivityList.apps(on: Fixtures.benq.uid, direction: .output, snapshot: snapshot).map(\.name) == ["Brave Browser"])
        #expect(AppActivityList.apps(on: Fixtures.speakers.uid, direction: .output, snapshot: snapshot).isEmpty)
        #expect(AppActivityList.apps(on: Fixtures.mic.uid, direction: .input, snapshot: snapshot).map(\.name) == ["Brave Browser"])
    }

    @Test func clientWithoutDevicesIsAttributedToTheDefault() {
        var snapshot = Fixtures.snapshot(output: Fixtures.speakers)
        snapshot.clients = [music, braveAudio]
        #expect(AppActivityList.apps(on: Fixtures.speakers.uid, direction: .output, snapshot: snapshot).map(\.name) == ["Music"])
        #expect(AppActivityList.apps(on: Fixtures.benq.uid, direction: .output, snapshot: snapshot).map(\.name) == ["Brave Browser"])
    }

    @Test func diffReportsAppsStartingAndStopping() {
        let old = Fixtures.snapshot()
        var new = old
        new.clients = [braveSecondHelper]
        #expect(SnapshotDiff(old: old, new: new).lines(old: old, new: new) == [
            "▶ playing      Brave Browser on BenQ PD2706QN",
            "● recording    Brave Browser on MacBook Pro Microphone",
        ])
        #expect(SnapshotDiff(old: new, new: old).lines(old: new, new: old) == ["■ stopped      Brave Browser", "○ mic off      Brave Browser"])
    }
}
