import Foundation
import Testing
@testable import DuckyKit

/// Many devices and audio apps: everything that runs on each change must stay fast.
@Suite("Scale")
struct ScaleTests {
    static let transports: [TransportType] = [.usb, .bluetooth, .displayPort, .hdmi, .airPlay, .builtIn, .virtual, .aggregate]

    static func bigSetup(devices deviceCount: Int = 200, clients clientCount: Int = 300) -> (AudioSnapshot, AppSettings) {
        var devices: [AudioDevice] = []
        for i in 0..<deviceCount {
            let transport = transports[i % transports.count]
            devices.append(AudioDevice(
                uid: "device-\(i)", objectID: UInt32(1000 + i), name: "Device \(i % 50)", // repeated names on purpose
                transport: transport, inputChannels: i % 3 == 0 ? 1 : 0, outputChannels: i % 3 == 0 ? 0 : 2
            ))
        }
        let clients = (0..<clientCount).map { i in
            AudioClient(objectID: UInt32(5000 + i), pid: Int32(10_000 + i), appBundleID: "com.example.app\(i % 120)", appName: "App \(i % 120)",
                        isPlaying: i % 2 == 0, isRecording: i % 7 == 0,
                        outputDeviceUIDs: ["device-\(i % deviceCount)"], inputDeviceUIDs: ["device-\((i * 3) % deviceCount)"])
        }
        let snapshot = AudioSnapshot(devices: devices, defaultOutputUID: "device-1", defaultInputUID: "device-0",
                                     defaultAlertOutputUID: "device-1", clients: clients,
                                     processObjectIDs: clients.map(\.objectID))
        var settings = AppSettings()
        for device in devices { settings.devices[device.uid] = DeviceRecord(device: device) }
        DevicePriority.normalize(&settings)
        return (snapshot, settings)
    }

    @Test func everythingThatRunsPerChangeStaysFast() {
        let (snapshot, settings) = Self.bigSetup()
        var newSnapshot = snapshot
        newSnapshot.devices.removeFirst(3)
        newSnapshot.clients.removeLast(10)
        var engine = AutoSwitchEngine()

        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<5 {
                _ = DeviceCatalog.menuEntries(for: .output, snapshot: newSnapshot, settings: settings)
                _ = DeviceCatalog.menuEntries(for: .input, snapshot: newSnapshot, settings: settings)
                _ = DeviceCatalog.settingsEntries(snapshot: newSnapshot, settings: settings)
                _ = DevicePriority.entries(for: .output, snapshot: newSnapshot, settings: settings)
                _ = DevicePriority.preferredDevice(for: .input, snapshot: newSnapshot, settings: settings)
                _ = engine.evaluate(old: snapshot, new: newSnapshot, settings: settings, now: Date())
                _ = SnapshotDiff(old: snapshot, new: newSnapshot)
                for device in newSnapshot.devices.prefix(40) {
                    _ = AppActivityList.apps(on: device.uid, direction: .output, snapshot: newSnapshot)
                }
            }
        }
        // Five full passes over 200 devices / 300 apps; generous budget for debug builds and CI.
        #expect(elapsed < .seconds(1), "took \(elapsed)")
    }

    @Test func listsStayCorrectAtScale() {
        let (snapshot, settings) = Self.bigSetup()
        let outputs = DeviceCatalog.menuEntries(for: .output, snapshot: snapshot, settings: settings)
        // Virtual devices are hidden; every other output is listed once.
        let expected = snapshot.devices.filter { $0.hasOutput && $0.transport != .virtual }.count
        #expect(outputs.count == expected)
        #expect(Set(outputs.map(\.uid)).count == outputs.count)
        #expect(outputs.filter(\.isActive).count == 1)
        #expect(settings.outputPriority.count == snapshot.devices.filter(\.hasOutput).count)
        #expect(settings.inputPriority.count == snapshot.devices.filter(\.hasInput).count)
    }

    @Test func normalizeIsIdempotentAndKeepsOrder() {
        var (_, settings) = Self.bigSetup()
        let before = settings
        DevicePriority.normalize(&settings)
        #expect(settings == before)
    }
}

@Suite("Change merging")
struct SnapshotChangesTests {
    @Test func mergeUnionsEverything() {
        var a = SnapshotChanges(parts: .volume, devices: [1])
        a.merge(SnapshotChanges(parts: .processList, processes: [7]))
        a.merge(SnapshotChanges(devices: [2]))
        #expect(a == SnapshotChanges(parts: [.volume, .processList], devices: [1, 2], processes: [7]))
        #expect(!a.isEmpty)
        #expect(SnapshotChanges().isEmpty)
        var b = SnapshotChanges()
        b.merge(.full)
        #expect(b.full)
    }
}

@Suite("DDC")
struct DDCTests {
    @Test func checksumMatchesMCCS() {
        // Get VCP 0x10 (brightness): 6E ^ 51 ^ 82 ^ 01 ^ 10 = AC.
        #expect(DisplayAudio.checksum([0x82, 0x01, 0x10]) == 0xAC)
        // Set VCP 0x62 (volume) to 6.
        #expect(DisplayAudio.checksum([0x84, 0x03, 0x62, 0x00, 0x06]) == (0x6E ^ 0x51 ^ 0x84 ^ 0x03 ^ 0x62 ^ 0x00 ^ 0x06))
    }

    @Test func onlyDisplayTransportsAreTried() {
        #expect(DisplayAudio.canTry(.displayPort))
        #expect(DisplayAudio.canTry(.hdmi))
        #expect(!DisplayAudio.canTry(.bluetooth))
        #expect(!DisplayAudio.canTry(nil))
    }
}
