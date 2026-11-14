import Foundation
import Testing
@testable import DuckyKit

@MainActor
@Suite("SettingsStore")
struct SettingsStoreTests {
    let directory: URL
    var fileURL: URL { directory.appending(path: "settings.json") }

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "AudioRouterTests-\(UUID().uuidString)")
    }

    @Test func missingFileGivesDefaults() {
        let store = SettingsStore(fileURL: fileURL)
        #expect(store.settings == AppSettings())
        #expect(store.settings.alertSoundsFollowOutput)
        #expect(store.lastError == nil)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path)) // nothing written until a change
    }

    @Test func changesRoundTripThroughDisk() {
        let store = SettingsStore(fileURL: fileURL)
        store.recordSeen([Fixtures.benq, Fixtures.teams])
        store.setHidden(true, uid: Fixtures.benq.uid)
        store.setCustomName("  Desk monitor ", uid: Fixtures.benq.uid)
        store.setHidden(false, uid: Fixtures.teams.uid)
        store.setAlertSoundsFollowOutput(false)

        let reloaded = SettingsStore(fileURL: fileURL)
        #expect(reloaded.settings == store.settings)
        let benq = reloaded.settings.devices[Fixtures.benq.uid]
        #expect(benq?.customName == "Desk monitor")
        #expect(benq?.hidden == true)
        #expect(benq?.lastKnownName == "BenQ PD2706QN")
        #expect(benq?.transport == .displayPort)
        #expect(reloaded.settings.devices[Fixtures.teams.uid]?.hidden == false)
        #expect(reloaded.settings.alertSoundsFollowOutput == false)
    }

    @Test func recordSeenKeepsUserChoicesAndDirections() {
        let store = SettingsStore(fileURL: fileURL)
        let headset = Fixtures.combinedHeadset
        store.recordSeen([headset])
        store.setCustomName("Buds", uid: headset.uid)
        store.setHidden(true, uid: headset.uid)
        // Reconnect: renamed by the system, and briefly without its input stream.
        let reconnecting = AudioDevice(uid: headset.uid, objectID: 999, name: "Airdopes 141 (2)", transport: .bluetooth, outputChannels: 2)
        store.recordSeen([reconnecting])
        let record = store.settings.devices[headset.uid]
        #expect(record?.customName == "Buds")
        #expect(record?.hidden == true)
        #expect(record?.lastKnownName == "Airdopes 141 (2)")
        #expect(record?.hasInput == true)
    }

    @Test func recordSeenWithNoChangeDoesNotRewriteFile() throws {
        let store = SettingsStore(fileURL: fileURL)
        store.recordSeen(Fixtures.all)
        try FileManager.default.removeItem(at: fileURL)
        store.recordSeen(Fixtures.all)
        #expect(!FileManager.default.fileExists(atPath: fileURL.path))
    }

    @Test func blankCustomNameAndResetClearOverrides() {
        let store = SettingsStore(fileURL: fileURL)
        store.setCustomName("Name", uid: "u")
        store.setCustomName("   ", uid: "u")
        #expect(store.settings.devices["u"]?.customName == nil)
        store.setHidden(true, uid: "u")
        store.setCustomName("Name", uid: "u")
        store.resetOverrides(uid: "u")
        #expect(store.settings.devices["u"]?.hidden == nil)
        #expect(store.settings.devices["u"]?.customName == nil)
        store.forget(uid: "u")
        #expect(store.settings.devices["u"] == nil)
    }

    @Test func corruptFileIsMovedAsideAndDefaultsUsed() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{ not json".utf8).write(to: fileURL)
        let store = SettingsStore(fileURL: fileURL)
        #expect(store.settings == AppSettings())
        #expect(store.lastError != nil)
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(files.contains { $0.hasPrefix("settings.corrupt-") })
        #expect(!files.contains("settings.json"))
    }

    @Test func decodingToleratesMissingAndUnknownKeys() throws {
        let json = """
        { "devices": { "abc": { "hidden": true, "someFutureKey": 1 } }, "anotherFutureKey": "x" }
        """
        let settings = try JSONDecoder().decode(AppSettings.self, from: Data(json.utf8))
        #expect(settings.version == AppSettings.currentVersion)
        #expect(settings.alertSoundsFollowOutput)
        #expect(settings.devices["abc"]?.hidden == true)
        #expect(settings.devices["abc"]?.customName == nil)
    }

    @Test func transportTypeRoundTripsIncludingUnknown() throws {
        let values: [TransportType] = [.bluetooth, .displayPort, .continuityCaptureWireless, .unknown(0x41424344), .unknown(7)]
        let data = try JSONEncoder().encode(values)
        #expect(String(decoding: data, as: UTF8.self) == #"["blue","dprt","ccwl","ABCD",7]"#)
        #expect(try JSONDecoder().decode([TransportType].self, from: data) == values)
    }

    @Test func transportTypeDecodesLegacyNumbers() throws {
        let decoded = try JSONDecoder().decode([TransportType].self, from: Data("[1685090932, 1651274862]".utf8))
        #expect(decoded == [.displayPort, .builtIn])
    }
}
