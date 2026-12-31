import Testing
@testable import DuckyKit

@Suite("Volume keys")
struct VolumeKeyTests {
    private func press(_ code: Int, state: Int = 0x0A, repeating: Bool = false, shift: Bool = false, option: Bool = false, subtype: Int = 8) -> VolumeKeyPress? {
        VolumeKeyPress(subtype: subtype, data1: code << 16 | state << 8 | (repeating ? 1 : 0), shift: shift, option: option)
    }

    @Test func onlyVolumeKeysAreDecoded() {
        #expect(press(0) == VolumeKeyPress(key: .up))
        #expect(press(1, repeating: true) == VolumeKeyPress(key: .down, isRepeat: true))
        #expect(press(7, state: 0x0B) == VolumeKeyPress(key: .mute, isDown: false))
        #expect(press(16) == nil) // play/pause
        #expect(press(2) == nil) // brightness
        #expect(press(0, subtype: 7) == nil)
    }

    @Test func modifiersMatchMacOS() {
        #expect(press(0, shift: true, option: true)?.isFine == true)
        #expect(press(0, option: true) == nil) // opens Sound settings
        #expect(press(0, shift: true)?.isFine == false)
    }

    /// The monitor stores whole percents, so each press starts from a rounded level.
    @Test(arguments: [false, true]) func everyPressMovesAndReachesTheEnds(fine: Bool) {
        let steps = fine ? 64 : 16
        for key in [VolumeKey.up, .down] {
            var percent: Float = key == .up ? 0 : 100
            for _ in 0..<steps {
                let next = (VolumeKeyPress.level(from: percent / 100, key: key, fine: fine) * 100).rounded()
                #expect(key == .up ? next > percent : next < percent)
                percent = next
            }
            #expect(percent == (key == .up ? 100 : 0))
            #expect(VolumeKeyPress.level(from: percent / 100, key: key, fine: fine) == percent / 100)
        }
    }

    @Test func anOddLevelGoesToTheNearestStep() {
        #expect(VolumeKeyPress.level(from: 0.55, key: .up, fine: false) == 0.5625)
        #expect(VolumeKeyPress.level(from: 0.55, key: .down, fine: false) == 0.5)
    }
}
