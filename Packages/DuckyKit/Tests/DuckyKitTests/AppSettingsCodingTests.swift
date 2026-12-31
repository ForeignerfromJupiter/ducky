import Foundation
import Testing
@testable import DuckyKit

/// AppSettings and DeviceRecord decode by hand (to tolerate missing keys), so a new property
/// can compile without a coding key and then silently never be saved. These tests catch that.
@Suite("Settings coding")
struct AppSettingsCodingTests {
    /// Every value differs from its default, and every optional is set.
    static let everythingSet = AppSettings(
        devices: ["dev": DeviceRecord(lastKnownName: "Dev", modelUID: "m", transport: .usb, hasInput: true, hasOutput: true,
                                      hidden: true, customName: "Desk", icon: .speakers)],
        alertSoundsFollowOutput: false,
        autoSwitch: false,
        micFollowsOutput: false,
        headsetMicOnlyForCalls: false,
        volumeKeysControlDisplay: false,
        lowerWhenHeadphonesDisconnect: false,
        headphonesDisconnectLevel: 0.4,
        outputPriority: ["a"],
        inputPriority: ["b"],
        showBrowserTabs: false,
        appVolumes: ["com.example.music": 0.5],
        appDeviceVolumes: ["com.example.music|dev": 0.4],
        mutedApps: ["com.example.muted"],
        movieModeApps: ["com.example.movies"],
        scenes: [AudioScene(name: "Film", symbol: "star", outputUID: "dev", outputLevel: 0.4, inputUID: "mic",
                            apps: ["com.example.music": .init(volume: 0.5, isMuted: true, movieMode: true, deviceVolumes: ["dev": 0.2])])],
        lastSceneID: UUID(),
        lowerOthersDuringCalls: false,
        duckLevel: 0.6,
        callEndGraceSeconds: 9,
        callTriggerExclusions: ["com.example.dictation"],
        callTriggerInclusions: ["com.example.voicenotes"],
        neverLowerApps: ["com.example.radio"],
        knownApps: ["com.example.music": "Music"],
        checkForUpdates: false,
        installUpdatesAutomatically: false,
        callSwitchMode: .automatic,
        lockDevices: true,
        lockedOutputUID: "out",
        lockedInputUID: "in"
    )

    @Test func everyAppSettingsPropertyIsSaved() throws {
        let properties = Set(Mirror(reflecting: Self.everythingSet).children.compactMap(\.label))
        #expect(try jsonKeys(Self.everythingSet) == properties)
    }

    @Test func everyDeviceRecordPropertyIsSaved() throws {
        let record = try #require(Self.everythingSet.devices["dev"])
        let properties = Set(Mirror(reflecting: record).children.compactMap(\.label))
        #expect(try jsonKeys(record) == properties)
    }

    @Test func nonDefaultValuesRoundTrip() throws {
        let data = try JSONEncoder().encode(Self.everythingSet)
        #expect(try JSONDecoder().decode(AppSettings.self, from: data) == Self.everythingSet)
    }

    private func jsonKeys(_ value: some Encodable) throws -> Set<String> {
        let object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(value))
        return Set((object as? [String: Any] ?? [:]).keys)
    }
}
