@testable import DuckyKit

/// Devices modelled on the target desk setup (see docs/PRD.md › Target setup).
enum Fixtures {
    static let benq = AudioDevice(uid: "09D18880-BENQ", objectID: 101, name: "BenQ PD2706QN", transport: .displayPort, outputChannels: 2)
    static let speakers = AudioDevice(uid: "BuiltInSpeakerDevice", objectID: 102, name: "MacBook Pro Speakers", transport: .builtIn, outputChannels: 2)
    static let mic = AudioDevice(uid: "BuiltInMicrophoneDevice", objectID: 103, name: "MacBook Pro Microphone", transport: .builtIn, inputChannels: 1)
    static let headphones = AudioDevice(uid: "BuiltInHeadphoneOutputDevice", objectID: 104, name: "External Headphones", transport: .builtIn, outputChannels: 2)
    // macOS 27 exposes one Bluetooth headset as two devices: "<MAC>:output" and "<MAC>:input".
    static let sony = AudioDevice(uid: "AA-BB-CC-00-11-22:output", objectID: 105, name: "WH-1000XM5", modelUID: "sample-sony", transport: .bluetooth, outputChannels: 2)
    static let sonyMic = AudioDevice(uid: "AA-BB-CC-00-11-22:input", objectID: 109, name: "WH-1000XM5", modelUID: "sample-sony", transport: .bluetooth, inputChannels: 1)
    // A headset that reports input and output on one device (older macOS / some headsets).
    static let combinedHeadset = AudioDevice(uid: "AA-BB-CC-DD-EE-FF", objectID: 110, name: "Airdopes 141", transport: .bluetooth, inputChannels: 1, outputChannels: 2)
    static let iPhoneMic = AudioDevice(uid: "B4BDF35A-IPHONE", objectID: 106, name: "Alex’s iPhone Microphone", transport: .continuityCaptureWired, inputChannels: 1)
    static let teams = AudioDevice(uid: "MSLoopbackDriverDevice_UID", objectID: 107, name: "Microsoft Teams Audio", transport: .virtual, inputChannels: 1, outputChannels: 1)
    static let aggregate = AudioDevice(uid: "user-aggregate", objectID: 108, name: "Multi-Output Device", transport: .aggregate, outputChannels: 2)

    static let all = [benq, speakers, mic, headphones, sony, sonyMic, iPhoneMic, teams, aggregate]

    static func snapshot(
        devices: [AudioDevice] = all,
        output: AudioDevice? = benq,
        input: AudioDevice? = mic,
        alert: AudioDevice? = benq
    ) -> AudioSnapshot {
        AudioSnapshot(devices: devices, defaultOutputUID: output?.uid, defaultInputUID: input?.uid, defaultAlertOutputUID: alert?.uid)
    }
}
