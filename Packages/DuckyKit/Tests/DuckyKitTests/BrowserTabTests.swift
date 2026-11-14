import Testing
@testable import DuckyKit

@Suite("Browser tab labels")
struct BrowserTabParserTests {
    @Test func audioPlaying() {
        #expect(BrowserTabParser.parse("YouTube Music - Audio playing") == BrowserTab(title: "YouTube Music", isPlaying: true))
    }

    @Test("Microphone states", arguments: [
        "Meet - abc-defg-hij - Camera or microphone recording",
        "Meet - abc-defg-hij - Microphone recording",
        "Meet - abc-defg-hij - Camera and microphone recording",
    ])
    func recording(label: String) {
        #expect(BrowserTabParser.parse(label) == BrowserTab(title: "Meet - abc-defg-hij", isRecording: true))
    }

    @Test func callTabPlayingAndRecording() {
        #expect(BrowserTabParser.parse("Meet - abc - Microphone recording - Audio playing")
                == BrowserTab(title: "Meet - abc", isPlaying: true, isRecording: true))
    }

    @Test func braveAppendsMemoryUsageAfterTheState() {
        // A real Brave tab label (Brave appends the memory use).
        #expect(BrowserTabParser.parse("Meet - jxq-zsjz-fgv - Camera and microphone recording - Memory usage - 581 MB")
                == BrowserTab(title: "Meet - jxq-zsjz-fgv", isRecording: true))
        #expect(BrowserTabParser.parse("YouTube Music - Audio playing - Memory usage - 1.2 GB")
                == BrowserTab(title: "YouTube Music", isPlaying: true))
        #expect(BrowserTabParser.parse("Inbox (4,806) - Gmail - Memory usage - 592 MB") == nil)
    }

    @Test func caseInsensitiveAndTrimmed() {
        #expect(BrowserTabParser.parse("  Lofi Radio - audio PLAYING ") == BrowserTab(title: "Lofi Radio", isPlaying: true))
    }

    @Test("Not audible", arguments: ["Inbox (3) - Gmail", "Song - Audio muted", "Meet - Camera recording", "Audio playing", ""])
    func ignored(label: String) {
        #expect(BrowserTabParser.parse(label) == nil)
    }

    @Test func titleContainingDashesIsKept() {
        #expect(BrowserTabParser.parse("Artist - Song - YouTube - Audio playing")?.title == "Artist - Song - YouTube")
    }

    @Test func mergeCombinesDuplicateTitles() {
        let merged = BrowserTabParser.merge([
            BrowserTab(title: "Meet", isRecording: true),
            BrowserTab(title: "YouTube Music", isPlaying: true),
            BrowserTab(title: "Meet", isPlaying: true),
        ])
        #expect(merged == [BrowserTab(title: "Meet", isPlaying: true, isRecording: true), BrowserTab(title: "YouTube Music", isPlaying: true)])
    }

    @Test func braveIsSupported() {
        #expect(AppActivity(key: "com.brave.Browser", name: "Brave Browser", appPath: nil).isSupportedBrowser)
        #expect(!AppActivity(key: "com.apple.Music", name: "Music", appPath: nil).isSupportedBrowser)
    }
}

@Suite("Placing browser tabs under devices")
struct BrowserTabPlacementTests {
    let youtube = BrowserTab(title: "Nobody Cares. Get Stronger", isPlaying: true)
    let meet = BrowserTab(title: "Meet - cmo-hqno-pmk", isRecording: true)
    let benq = Fixtures.benq.uid, speakers = Fixtures.speakers.uid

    func brave(outputs: Set<String>) -> AppActivity {
        AppActivity(key: "com.brave.Browser", name: "Brave Browser", appPath: nil, outputDeviceUIDs: outputs, inputDeviceUIDs: [Fixtures.mic.uid])
    }

    @Test func meetOnMacBookYouTubeOnSystemOutput() {
        // System output is the monitor, Meet's own output set to MacBook speakers.
        let app = brave(outputs: [benq, speakers])
        #expect(BrowserTabPlacement.tabs([youtube, meet], for: app, on: benq, direction: .output, defaultUID: benq) == [youtube])
        #expect(BrowserTabPlacement.tabs([youtube, meet], for: app, on: speakers, direction: .output, defaultUID: benq) == [meet])
    }

    @Test func oneDeviceShowsEveryAudibleTabIncludingCalls() {
        let app = brave(outputs: [benq])
        #expect(BrowserTabPlacement.tabs([youtube, meet], for: app, on: benq, direction: .output, defaultUID: benq) == [youtube, meet])
    }

    @Test func inputShowsOnlyRecordingTabs() {
        let app = brave(outputs: [benq])
        #expect(BrowserTabPlacement.tabs([youtube, meet], for: app, on: Fixtures.mic.uid, direction: .input, defaultUID: Fixtures.mic.uid) == [meet])
    }

    @Test func backgroundProcessesAreLeftOut() {
        var snapshot = Fixtures.snapshot(output: Fixtures.benq)
        snapshot.clients = [
            AudioClient(pid: 1, bundleID: "com.apple.CoreSpeech", appName: "CoreSpeech", isPlaying: true, isBackground: true, outputDeviceUIDs: [speakers]),
            AudioClient(pid: 2, appBundleID: "com.brave.Browser", appName: "Brave Browser", isPlaying: true, outputDeviceUIDs: [speakers, benq]),
        ]
        #expect(AppActivityList.apps(on: speakers, direction: .output, snapshot: snapshot).map(\.name) == ["Brave Browser"])
        #expect(AppActivityList.apps(on: speakers, direction: .output, snapshot: snapshot).first?.outputDeviceUIDs == [speakers, benq])
    }
}
