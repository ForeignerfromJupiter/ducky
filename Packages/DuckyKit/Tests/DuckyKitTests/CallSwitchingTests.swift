import Foundation
import Testing
@testable import DuckyKit

@Suite("Calls on speakers")
struct CallSwitchingTests {
    let benq = Fixtures.benq.uid, speakers = Fixtures.speakers.uid
    static let jbl = AudioDevice(uid: "AA-11-JBL:output", objectID: 120, name: "JBL Flip 6", transport: .bluetooth, outputChannels: 2)

    func snapshot(output: AudioDevice, extra: [AudioDevice] = []) -> AudioSnapshot {
        Fixtures.snapshot(devices: Fixtures.all + extra, output: output, input: Fixtures.mic)
    }
    func settings(_ mode: CallSwitchMode = .suggest) -> AppSettings { AppSettings(callSwitchMode: mode) }

    @Test func outputsAreClassifiedByIcon() {
        let s = AppSettings()
        #expect(OutputKind.of(Fixtures.benq, settings: s) == .speakers)
        #expect(OutputKind.of(Fixtures.speakers, settings: s) == .builtInSpeakers)
        #expect(OutputKind.of(Fixtures.headphones, settings: s) == .headphones)
        #expect(OutputKind.of(Fixtures.sony, settings: s) == .headphones)
        #expect(OutputKind.of(Self.jbl, settings: s) == .speakers)
        #expect(OutputKind.of(Fixtures.teams, settings: s) == .other)
        // Speakers on the headphone jack: the user marks it with the Speakers icon.
        var marked = AppSettings()
        marked.devices[Fixtures.headphones.uid] = DeviceRecord(lastKnownName: "External Headphones", icon: .speakers)
        #expect(OutputKind.of(Fixtures.headphones, settings: marked) == .speakers)
    }

    @Test func callOnTheMonitorOrABluetoothSpeakerIsOfferedTheMacSpeakers() {
        var c = CallSwitchCoordinator()
        #expect(c.callStarted(snapshot: snapshot(output: Fixtures.benq), settings: settings()) == [.suggest(CallSwitchTarget(outputUID: speakers))])
        var d = CallSwitchCoordinator()
        #expect(d.callStarted(snapshot: snapshot(output: Self.jbl, extra: [Self.jbl]), settings: settings()) == [.suggest(CallSwitchTarget(outputUID: speakers))])
    }

    @Test func headphonesAndTheMacSpeakersAreLeftAlone() {
        for output in [Fixtures.sony, Fixtures.headphones, Fixtures.speakers] {
            var c = CallSwitchCoordinator()
            #expect(c.callStarted(snapshot: snapshot(output: output), settings: settings()).isEmpty)
        }
    }

    @Test func moveBackUndoesTheSwitchAndIsntOfferedAgain() {
        for mode in [CallSwitchMode.suggest, .automatic] {
            var c = CallSwitchCoordinator()
            _ = c.callStarted(snapshot: snapshot(output: Fixtures.benq), settings: settings(mode))
            _ = c.accept(snapshot: snapshot(output: Fixtures.benq), settings: settings(mode))
            #expect(c.moveBack(snapshot: snapshot(output: Fixtures.speakers)) == .restore(CallSwitchTarget(outputUID: benq)))
            #expect(c.switchedForCall == nil)
            #expect(c.outputChanged(snapshot: snapshot(output: Fixtures.benq), settings: settings(mode)).isEmpty)
            #expect(c.callEnded(snapshot: snapshot(output: Fixtures.benq)).isEmpty)
        }
    }

    @Test func thereIsNothingToMoveBackAfterPickingAnotherOutput() {
        var c = CallSwitchCoordinator()
        _ = c.callStarted(snapshot: snapshot(output: Fixtures.benq), settings: settings())
        #expect(c.moveBack(snapshot: snapshot(output: Fixtures.benq)) == nil)
        _ = c.accept(snapshot: snapshot(output: Fixtures.benq), settings: settings())
        #expect(c.moveBack(snapshot: snapshot(output: Fixtures.sony)) == nil)
    }

    @Test func acceptSwitchesAndCallEndGoesBack() {
        var c = CallSwitchCoordinator()
        _ = c.callStarted(snapshot: snapshot(output: Fixtures.benq), settings: settings())
        #expect(c.accept(snapshot: snapshot(output: Fixtures.benq), settings: settings()) == .switchTo(CallSwitchTarget(outputUID: speakers)))
        #expect(c.callEnded(snapshot: snapshot(output: Fixtures.speakers)) == [.restore(CallSwitchTarget(outputUID: benq))])
    }

    @Test func automaticModeSwitchesWithoutAsking() {
        var c = CallSwitchCoordinator()
        #expect(c.callStarted(snapshot: snapshot(output: Fixtures.benq), settings: settings(.automatic)) == [.switchTo(CallSwitchTarget(outputUID: speakers))])
    }

    @Test func headphonesConnectingMidCallWithdrawTheOffer() {
        var c = CallSwitchCoordinator()
        _ = c.callStarted(snapshot: snapshot(output: Fixtures.benq), settings: settings())
        // macOS moves the output to the headphones when it connects.
        #expect(c.outputChanged(snapshot: snapshot(output: Fixtures.sony), settings: settings()) == [.clearSuggestion])
        #expect(c.callEnded(snapshot: snapshot(output: Fixtures.sony)).isEmpty)
    }

    @Test func movingToASpeakerMidCallOffersAgain() {
        var c = CallSwitchCoordinator()
        #expect(c.callStarted(snapshot: snapshot(output: Fixtures.sony), settings: settings()).isEmpty)
        #expect(c.outputChanged(snapshot: snapshot(output: Fixtures.benq), settings: settings()) == [.suggest(CallSwitchTarget(outputUID: speakers))])
    }

    @Test func notNowIsntRepeatedOnTheSameOutput() {
        var c = CallSwitchCoordinator()
        let onBenQ = snapshot(output: Fixtures.benq)
        _ = c.callStarted(snapshot: onBenQ, settings: settings())
        #expect(c.dismiss(snapshot: onBenQ) == .clearSuggestion)
        #expect(c.outputChanged(snapshot: onBenQ, settings: settings()).isEmpty)
    }

    @Test func headphonesAfterDuckySwitchedAreNotUndone() {
        var c = CallSwitchCoordinator()
        _ = c.callStarted(snapshot: snapshot(output: Fixtures.benq), settings: settings(.automatic))
        // During the call the headphones connect and takes the output; Ducky leaves it there after the call.
        #expect(c.outputChanged(snapshot: snapshot(output: Fixtures.sony), settings: settings(.automatic)).isEmpty)
        #expect(c.callEnded(snapshot: snapshot(output: Fixtures.sony)).isEmpty)
    }

    @Test func offAndLockDoNothing() {
        var c = CallSwitchCoordinator()
        #expect(c.callStarted(snapshot: snapshot(output: Fixtures.benq), settings: settings(.off)).isEmpty)
        var locked = settings(.automatic)
        locked.lockDevices = true
        #expect(c.callStarted(snapshot: snapshot(output: Fixtures.benq), settings: locked).isEmpty)
    }

    @Test func settingsRoundTripAndOldFiles() throws {
        #expect(try JSONDecoder().decode(AppSettings.self, from: JSONEncoder().encode(AppSettings())) == AppSettings())
        // Files written by the earlier 0.2.0 build still load (their call-device keys are ignored).
        let old = try JSONDecoder().decode(AppSettings.self, from: Data(#"{"callSwitchMode":"automatic","callOutputUID":"x","callInputUID":""}"#.utf8))
        #expect(old.callSwitchMode == .automatic)
        #expect(AppSettings().callSwitchMode == .suggest)
    }
}

@Suite("Device lock")
struct DeviceLockTests {
    @Test func lockPutsBackDevicesWhenConnected() {
        let s = AppSettings(lockDevices: true, lockedOutputUID: Fixtures.benq.uid, lockedInputUID: Fixtures.mic.uid)
        let jumped = Fixtures.snapshot(output: Fixtures.benq, input: Fixtures.sonyMic)
        #expect(DeviceLock.corrections(snapshot: jumped, settings: s) == CallSwitchTarget(inputUID: Fixtures.mic.uid))
        let unplugged = Fixtures.snapshot(devices: [Fixtures.speakers, Fixtures.mic], output: Fixtures.speakers, input: Fixtures.mic)
        #expect(DeviceLock.corrections(snapshot: unplugged, settings: s).isEmpty)
        #expect(DeviceLock.corrections(snapshot: jumped, settings: AppSettings()).isEmpty)
    }
}
