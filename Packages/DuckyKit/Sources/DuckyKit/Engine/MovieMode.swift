import Foundation

/// Movie mode: makes voices clearer and brings loud and quiet scenes closer together. Runs inside
/// a tap's IO block, one instance per tap: no allocation, no locks after init.
///
/// Voices are usually mixed to the centre, so the speech band is lifted in what left and right
/// share, and the rumble under it is turned down. Then a slow volume rider follows the scene's
/// loudness (`rideGain`), and a limiter catches peaks. No look-ahead, so it adds no delay.
final class MovieMode {
    /// Loudness (dB) → volume change (dB): near-silence and noise stay put, quiet scenes come up, loud
    /// ones go down. Always rising in and out, so a louder scene stays louder than a quieter one.
    static let curve: [(level: Float, gain: Float)] = [(-70, 0), (-50, 8), (-35, 8), (-20, 2), (-10, -4), (0, -10)]
    static let ceiling: Float = 0.89 // −1 dB
    /// The rider picks a new gain once per this many frames, and glides between them.
    private static let block = 32
    private static let maxChannels = 8

    /// How much of the processed sound is heard, 0…1. Turning the mode on or off fades it.
    private(set) var mix: Float
    private let mixStep: Float
    private var presence: Biquad
    private var rumble: Biquad
    private let presenceState: UnsafeMutablePointer<Biquad.State>
    private let rumbleState: UnsafeMutablePointer<Biquad.State>

    private let loudnessFollow: Float
    private let ridingDown: Float
    private let ridingUp: Float
    private let limiterRelease: Float
    private var power: Float = 0
    private var blockPower: Float = 0
    private var blockFrames = 0
    private var rideDB: Float = 0
    private var ride: Float = 1
    private var rideStep: Float = 0
    private var limiter: Float = 1

    init(sampleRate: Double, mix: Float) {
        let rate = sampleRate > 0 ? sampleRate : 48_000
        self.mix = mix
        mixStep = Float(1 / (rate * TapGain.fadeSeconds))
        presence = .peak(frequency: 2_200, gain: 4, q: 0.7, sampleRate: rate)
        rumble = .lowShelf(frequency: 130, gain: -3, sampleRate: rate)
        presenceState = .allocate(capacity: Self.maxChannels)
        presenceState.initialize(repeating: .init(), count: Self.maxChannels)
        rumbleState = .allocate(capacity: Self.maxChannels)
        rumbleState.initialize(repeating: .init(), count: Self.maxChannels)
        // How far one block moves towards a new value, for a given time constant.
        func follow(_ seconds: Double) -> Float { Float(1 - exp(-Double(Self.block) / (rate * seconds))) }
        loudnessFollow = follow(0.05)
        ridingDown = follow(0.03)
        ridingUp = follow(0.6)
        limiterRelease = Float(1 - exp(-1 / (rate * 0.1)))
    }

    deinit {
        presenceState.deallocate()
        rumbleState.deallocate()
    }

    static func rideGain(level: Float) -> Float {
        guard let first = curve.first, let last = curve.last else { return 0 }
        if level <= first.level { return first.gain }
        for index in 1..<curve.count where level <= curve[index].level {
            let from = curve[index - 1], to = curve[index]
            return from.gain + (to.gain - from.gain) * (level - from.level) / (to.level - from.level)
        }
        return last.gain
    }

    /// Whether there's anything to do: on, or still fading out.
    func isNeeded(on: Bool) -> Bool { on || mix > 0 }

    /// Processes one frame in place (`channels` interleaved samples).
    @inline(__always)
    func process(_ frame: UnsafeMutablePointer<Float>, channels: Int, on: Bool) {
        if on { if mix < 1 { mix = min(mix + mixStep, 1) } } else { mix = max(mix - mixStep, 0) }
        guard channels <= Self.maxChannels else { return }
        ride += rideStep

        if channels == 2 {
            let left = rumble.run(frame[0], &rumbleState[0])
            let right = rumble.run(frame[1], &rumbleState[1])
            let centre = (left + right) / 2
            // Only what the speech filter adds to the centre goes on top, so the stereo width stays.
            let lift = presence.run(centre, &presenceState[0]) - centre
            finish(frame, 0, left + lift)
            finish(frame, 1, right + lift)
        } else {
            for channel in 0..<channels {
                finish(frame, channel, presence.run(rumble.run(frame[channel], &rumbleState[channel]), &presenceState[channel]))
            }
        }
        blockFrames += 1
        if blockFrames == Self.block { updateRide(channels: channels) }
    }

    @inline(__always)
    private func finish(_ frame: UnsafeMutablePointer<Float>, _ channel: Int, _ value: Float) {
        blockPower += value * value
        let ridden = value * ride
        // Turn down at once for a peak, then let go slowly.
        let peak = abs(ridden)
        if peak * limiter > Self.ceiling { limiter = Self.ceiling / peak } else { limiter += (1 - limiter) * limiterRelease }
        let wet = min(max(ridden * limiter, -Self.ceiling), Self.ceiling)
        frame[channel] += (wet - frame[channel]) * mix
    }

    private func updateRide(channels: Int) {
        power += (blockPower / Float(Self.block * channels) - power) * loudnessFollow
        blockPower = 0
        blockFrames = 0
        guard power.isFinite else { return reset() } // a broken sample mustn't silence the app for good
        let wanted = Self.rideGain(level: 10 * log10(max(power, 1e-10)))
        rideDB += (wanted - rideDB) * (wanted < rideDB ? ridingDown : ridingUp)
        rideStep = (pow(10, rideDB / 20) - ride) / Float(Self.block)
    }

    private func reset() {
        presenceState.update(repeating: .init(), count: Self.maxChannels)
        rumbleState.update(repeating: .init(), count: Self.maxChannels)
        (power, rideDB, ride, rideStep, limiter) = (0, 0, 1, 0, 1)
    }
}

/// A second-order filter (Audio EQ Cookbook, transposed direct form II).
struct Biquad {
    struct State { var z1: Float = 0, z2: Float = 0 }
    let b0, b1, b2, a1, a2: Float

    private init(_ b0: Double, _ b1: Double, _ b2: Double, _ a0: Double, _ a1: Double, _ a2: Double) {
        self.b0 = Float(b0 / a0)
        self.b1 = Float(b1 / a0)
        self.b2 = Float(b2 / a0)
        self.a1 = Float(a1 / a0)
        self.a2 = Float(a2 / a0)
    }

    static func peak(frequency: Double, gain: Double, q: Double, sampleRate: Double) -> Biquad {
        let a = pow(10, gain / 40), w = 2 * Double.pi * frequency / sampleRate, alpha = sin(w) / (2 * q)
        return Biquad(1 + alpha * a, -2 * cos(w), 1 - alpha * a, 1 + alpha / a, -2 * cos(w), 1 - alpha / a)
    }

    static func lowShelf(frequency: Double, gain: Double, sampleRate: Double) -> Biquad {
        let a = pow(10, gain / 40), w = 2 * Double.pi * frequency / sampleRate, c = cos(w)
        let s = 2 * sqrt(a) * sin(w) / 2 * sqrt(2)
        return Biquad(a * ((a + 1) - (a - 1) * c + s), 2 * a * ((a - 1) - (a + 1) * c), a * ((a + 1) - (a - 1) * c - s),
                      (a + 1) + (a - 1) * c + s, -2 * ((a - 1) + (a + 1) * c), (a + 1) + (a - 1) * c - s)
    }

    @inline(__always)
    func run(_ input: Float, _ state: inout State) -> Float {
        let output = b0 * input + state.z1
        state.z1 = b1 * input - a1 * output + state.z2
        state.z2 = b2 * input - a2 * output
        return output
    }
}
