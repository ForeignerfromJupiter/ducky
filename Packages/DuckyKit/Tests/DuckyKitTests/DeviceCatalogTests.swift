import Testing
@testable import DuckyKit

@Suite("Hidden-by-default rule")
struct HiddenDefaultTests {
    @Test("Virtual and Continuity devices are hidden by default", arguments: [Fixtures.teams, Fixtures.iPhoneMic])
    func hiddenByDefault(device: AudioDevice) {
        #expect(DeviceCatalog.isHiddenByDefault(device))
    }

    @Test("Real hardware and user aggregates are visible by default",
          arguments: [Fixtures.benq, Fixtures.speakers, Fixtures.mic, Fixtures.headphones, Fixtures.sony, Fixtures.sonyMic, Fixtures.aggregate])
    func visibleByDefault(device: AudioDevice) {
        #expect(!DeviceCatalog.isHiddenByDefault(device))
    }

    @Test func iPhoneMicWithGenericTransportIsHiddenByName() {
        let mic = AudioDevice(uid: "x", name: "Sam’s iPhone Microphone", transport: .unknown(0x1234), inputChannels: 1)
        #expect(DeviceCatalog.isHiddenByDefault(mic))
    }

    @Test func iPhoneNamedOutputIsNotHiddenByName() {
        let speaker = AudioDevice(uid: "x", name: "iPhone Speaker", transport: .airPlay, outputChannels: 2)
        #expect(!DeviceCatalog.isHiddenByDefault(speaker))
    }

    @Test func userChoiceOverridesDefaultRule() {
        var settings = AppSettings()
        settings.devices[Fixtures.teams.uid] = DeviceRecord(lastKnownName: "Teams", hidden: false)
        settings.devices[Fixtures.speakers.uid] = DeviceRecord(lastKnownName: "Speakers", hidden: true)
        #expect(!DeviceCatalog.isHidden(Fixtures.teams, settings: settings))
        #expect(DeviceCatalog.isHidden(Fixtures.speakers, settings: settings))
        #expect(DeviceCatalog.isHidden(Fixtures.iPhoneMic, settings: settings)) // no record → default rule
    }
}

@Suite("Menu lists")
struct MenuEntryTests {
    @Test func outputListHasOutputsOnlyWithoutHiddenDevicesInOrder() {
        let entries = DeviceCatalog.menuEntries(for: .output, snapshot: Fixtures.snapshot(), settings: AppSettings())
        #expect(entries.map(\.systemName) == [
            "External Headphones", "MacBook Pro Speakers", // built-in
            "BenQ PD2706QN",                               // wired
            "WH-1000XM5",                                  // Bluetooth (output half only)
            "Multi-Output Device",                         // other
        ])
        #expect(entries.filter(\.isActive).map(\.uid) == [Fixtures.benq.uid])
    }

    @Test func inputListHasInputsOnlyWithoutIPhoneOrTeams() {
        let entries = DeviceCatalog.menuEntries(for: .input, snapshot: Fixtures.snapshot(), settings: AppSettings())
        #expect(entries.map(\.uid) == [Fixtures.mic.uid, Fixtures.sonyMic.uid])
        #expect(entries.first?.isActive == true)
    }

    @Test func activeHiddenDeviceStillAppearsAndIsFlagged() {
        let snapshot = Fixtures.snapshot(input: Fixtures.iPhoneMic)
        let entries = DeviceCatalog.menuEntries(for: .input, snapshot: snapshot, settings: AppSettings())
        let iPhone = entries.first { $0.uid == Fixtures.iPhoneMic.uid }
        #expect(iPhone?.isActive == true)
        #expect(iPhone?.isHidden == true)
        #expect(entries.last?.uid == Fixtures.iPhoneMic.uid) // Continuity sorts last
    }

    @Test func devicesThatCannotBeDefaultAreExcluded() {
        let locked = AudioDevice(uid: "locked", name: "Locked", transport: .usb, outputChannels: 2, canBeDefaultOutput: false)
        let entries = DeviceCatalog.menuEntries(for: .output, snapshot: Fixtures.snapshot(devices: [Fixtures.benq, locked]), settings: AppSettings())
        #expect(entries.map(\.uid) == [Fixtures.benq.uid])
    }

    @Test func unhiddenVirtualDeviceAppears() {
        var settings = AppSettings()
        settings.devices[Fixtures.teams.uid] = DeviceRecord(lastKnownName: "Teams", hidden: false)
        let entries = DeviceCatalog.menuEntries(for: .output, snapshot: Fixtures.snapshot(), settings: settings)
        #expect(entries.last?.uid == Fixtures.teams.uid)
        #expect(entries.last?.isHidden == false)
    }

    @Test func customNameIsUsedAndAffectsSortWithinGroup() {
        var settings = AppSettings()
        settings.devices[Fixtures.speakers.uid] = DeviceRecord(lastKnownName: "MacBook Pro Speakers", customName: "  Aaa Laptop  ")
        let entries = DeviceCatalog.menuEntries(for: .output, snapshot: Fixtures.snapshot(), settings: settings)
        #expect(entries.first?.displayName == "Aaa Laptop")
        #expect(entries.first?.systemName == "MacBook Pro Speakers")
    }

    @Test func blankCustomNameFallsBackToSystemName() {
        var settings = AppSettings()
        settings.devices["u"] = DeviceRecord(lastKnownName: "x", customName: "   ")
        #expect(DeviceCatalog.displayName(uid: "u", systemName: "System", settings: settings) == "System")
    }

    @Test func sortUsesNaturalOrderThenUID() {
        func entry(_ uid: String, _ name: String) -> DeviceEntry {
            DeviceCatalog.entry(for: AudioDevice(uid: uid, name: name, transport: .usb, outputChannels: 2), activeUID: nil, settings: AppSettings(), direction: .output)
        }
        let sorted = DeviceCatalog.sorted([entry("b", "Speaker 10"), entry("c", "Speaker 2"), entry("a", "Speaker 2")])
        #expect(sorted.map(\.uid) == ["a", "c", "b"])
    }
}

@Suite("Split Bluetooth headsets")
struct SplitHeadsetTests {
    @Test func eachHalfAppearsOnlyInItsOwnList() {
        let snapshot = Fixtures.snapshot()
        let outputs = DeviceCatalog.menuEntries(for: .output, snapshot: snapshot, settings: AppSettings()).map(\.uid)
        let inputs = DeviceCatalog.menuEntries(for: .input, snapshot: snapshot, settings: AppSettings()).map(\.uid)
        #expect(outputs.contains(Fixtures.sony.uid) && !outputs.contains(Fixtures.sonyMic.uid))
        #expect(inputs.contains(Fixtures.sonyMic.uid) && !inputs.contains(Fixtures.sony.uid))
    }

    @Test func hidingTheMicKeepsTheOutput() {
        var settings = AppSettings()
        settings.devices[Fixtures.sonyMic.uid] = DeviceRecord(device: Fixtures.sonyMic)
        settings.devices[Fixtures.sonyMic.uid]?.hidden = true
        let snapshot = Fixtures.snapshot()
        #expect(!DeviceCatalog.menuEntries(for: .input, snapshot: snapshot, settings: settings).contains { $0.uid == Fixtures.sonyMic.uid })
        #expect(DeviceCatalog.menuEntries(for: .output, snapshot: snapshot, settings: settings).contains { $0.uid == Fixtures.sony.uid })
    }
}

@Suite("Settings › Devices list")
struct SettingsEntryTests {
    @Test func connectedFirstThenRememberedDevices() {
        var settings = AppSettings()
        settings.devices["old-airdopes"] = DeviceRecord(lastKnownName: "Airdopes 141", transport: .bluetooth, hasInput: true, hasOutput: true, customName: "Airdopes")
        settings.devices[Fixtures.benq.uid] = DeviceRecord(device: Fixtures.benq)
        let snapshot = Fixtures.snapshot(devices: [Fixtures.benq, Fixtures.teams])
        let entries = DeviceCatalog.settingsEntries(snapshot: snapshot, settings: settings)
        #expect(entries.map(\.uid) == [Fixtures.benq.uid, Fixtures.teams.uid, "old-airdopes"])
        #expect(entries[1].isHidden && entries[1].isHiddenByDefault && !entries[1].hiddenIsOverridden)
        #expect(entries[2].isConnected == false)
        #expect(entries[2].displayName == "Airdopes")
    }
}

@Suite("Automatic icons")
struct AutomaticIconTests {
    @Test(arguments: [("WH-1000XM6", DeviceIcon.headphones), ("AirPods Pro", .earbuds), ("AirPods Max", .headphones), ("OnePlus Buds 3", .earbuds),
                      ("Airdopes 141", .earbuds), ("Mivi Fort Sonic 100", .speaker), ("JBL Flip 6", .speaker), ("", .headphones)])
    func bluetoothByName(name: String, icon: DeviceIcon) {
        #expect(DeviceIcon.automatic(uid: "AA", transport: .bluetooth, direction: .output, name: name) == icon)
    }
}
