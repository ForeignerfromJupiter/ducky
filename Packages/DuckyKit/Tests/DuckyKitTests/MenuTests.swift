import Foundation
import Testing
@testable import DuckyKit

@Suite("Menu")
struct MenuTests {
    static func pixels(_ colors: [(UInt8, UInt8, UInt8, count: Int)]) -> [UInt8] {
        colors.flatMap { c in (0..<c.count).flatMap { _ in [c.0, c.1, c.2, 255] } }
    }

    @Test func aTintIsTheIconsMainColour() throws {
        // Brave: an orange lion on a white tile.
        let brave = try #require(AppTint(rgba: Self.pixels([(255, 255, 255, 300), (251, 84, 43, 200), (40, 40, 200, 20)])))
        #expect(abs(brave.hue - 0.033) < 0.02)
        // Red sits on both ends of the wheel.
        let red = try #require(AppTint(rgba: Self.pixels([(250, 30, 40, 100), (250, 40, 30, 100)])))
        #expect(red.hue < 0.02 || red.hue > 0.98)
    }

    @Test func aColourlessIconHasNoTintAndGetsAFixedOne() {
        #expect(AppTint(rgba: Self.pixels([(255, 255, 255, 100), (0, 0, 0, 100), (128, 130, 128, 50)])) == nil)
        #expect(AppTint(rgba: []) == nil)
        #expect(AppTint.fallback(for: "com.openai.chat") == AppTint.fallback(for: "com.openai.chat"))
    }

    @Test func everyTintReadsOnBothBackgrounds() {
        for step in 0..<72 {
            for saturation in [0.3, 0.7, 1] {
                let tint = AppTint(hue: Double(step) / 72, saturation: saturation)
                // Against the menu's dark (#23252a) and light (#eef1f4) backgrounds.
                #expect((tint.color(onDark: true).luminance + 0.05) / (0.0185 + 0.05) >= 4.5)
                #expect((0.87 + 0.05) / (tint.color(onDark: false).luminance + 0.05) >= 4.2)
            }
        }
    }

    func outputs(_ devices: [AudioDevice], active: AudioDevice) -> [DeviceEntry] {
        DeviceCatalog.menuEntries(for: .output, snapshot: Fixtures.snapshot(devices: devices, output: active), settings: AppSettings())
    }

    @Test func fourOutputsAllGetAButton() {
        let entries = outputs([Fixtures.speakers, Fixtures.benq, Fixtures.sony, Fixtures.headphones], active: Fixtures.benq)
        let (shown, more) = MenuOutputs.buttons(entries, priority: [])
        #expect(shown == entries && more == 0)
    }

    private var five: [AudioDevice] { [Fixtures.speakers, Fixtures.benq, Fixtures.sony, Fixtures.headphones, Fixtures.combinedHeadset] }

    @Test func withMoreTheActiveOneAndTheMostWantedStay() {
        let entries = outputs(five, active: Fixtures.headphones)
        let (shown, more) = MenuOutputs.buttons(entries, priority: [Fixtures.sony.uid, Fixtures.benq.uid, Fixtures.speakers.uid])
        #expect(shown.map(\.uid) == entries.map(\.uid).filter { [Fixtures.headphones.uid, Fixtures.sony.uid, Fixtures.benq.uid].contains($0) })
        #expect(more == 2)
    }

    @Test func theOutputACallCouldMoveToIsNeverBehindMore() {
        let entries = outputs(five, active: Fixtures.benq)
        let (shown, _) = MenuOutputs.buttons(entries, priority: [Fixtures.sony.uid, Fixtures.headphones.uid], callTarget: Fixtures.speakers.uid)
        #expect(Set(shown.map(\.uid)) == [Fixtures.benq.uid, Fixtures.speakers.uid, Fixtures.sony.uid])
    }

    @Test func buttonNamesAreShort() {
        let names = ["MacBook Pro Speakers": "MacBook", "Desk": "Desk", "WH-1000XM6": "XM6", "BenQ PD2706QN": "BenQ", "PD2706QN": "PD2706QN",
                     "Mivi Fort Sonic 100": "Mivi Fort Sonic 100", "AirPods Pro": "AirPods Pro", "OnePlus Buds": "OnePlus Buds", "": ""]
        for (name, short) in names { #expect(MenuOutputs.shortName(name) == short) }
    }

    @Test func namesThatWouldReadTheSameStayFull() {
        let dells = [("a", "DELL U2720Q"), ("b", "DELL P2419H")].map {
            AudioDevice(uid: $0.0, objectID: 1, name: $0.1, transport: .displayPort, outputChannels: 2)
        }
        let names = MenuOutputs.names(outputs(dells + [Fixtures.speakers], active: Fixtures.speakers))
        #expect(names == ["a": "DELL U2720Q", "b": "DELL P2419H", Fixtures.speakers.uid: "MacBook"])
    }

    @Test func appNamesLeaveRoomForTheTab() {
        #expect(MenuOutputs.appName("Brave Browser") == "Brave")
        #expect(MenuOutputs.appName("Browser") == "Browser")
        #expect(MenuOutputs.appName("Google Chrome") == "Google Chrome")
    }
}
