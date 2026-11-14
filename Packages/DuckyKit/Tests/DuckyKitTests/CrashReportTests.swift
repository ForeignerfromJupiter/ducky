import Foundation
import Testing
@testable import DuckyKit

@Suite("Crash reports")
struct CrashReportTests {
    /// Shape of a real macOS .ips report (trimmed), including identifying fields we must drop.
    let ips = """
    {"app_name":"Ducky","timestamp":"2026-11-09 10:15:30.00 +0530","app_version":"0.2.0","build_version":"2","bug_type":"309","os_version":"macOS 27.2 (26B123)","incident_id":"6A953F4E-0000-0000-0000-1F85C94DEDA7","name":"Ducky"}
    {"crashReporterKey":"SECRET-KEY","procPath":"/Users/someone/Applications/Ducky.app/Contents/MacOS/Ducky","modelCode":"Mac16,7","exception":{"type":"EXC_BAD_ACCESS","signal":"SIGSEGV","subtype":"KERN_INVALID_ADDRESS at 0x0000000000000010"},"termination":{"namespace":"SIGNAL","code":11,"indicator":"Segmentation fault: 11"},"faultingThread":0,"threads":[{"triggered":true,"frames":[{"imageOffset":4242,"symbol":"AppModel.handleUpdate(old:new:)","symbolLocation":120,"imageIndex":0},{"imageOffset":99,"imageIndex":1},{"imageOffset":5,"symbol":"_dispatch_call_block_and_release","symbolLocation":32,"imageIndex":2}]}],"usedImages":[{"name":"Ducky"},{"name":"DuckyKit"},{"name":"libdispatch.dylib"}]}
    """

    @Test func parsesTheUsefulPartsOnly() throws {
        let summary = try #require(CrashReportParser.parse(ips))
        #expect(summary.appVersion == "0.2.0")
        #expect(summary.buildVersion == "2")
        #expect(summary.osVersion == "macOS 27.2 (26B123)")
        #expect(summary.exception == "EXC_BAD_ACCESS (SIGSEGV) KERN_INVALID_ADDRESS at 0x0000000000000010")
        #expect(summary.termination == "Namespace SIGNAL, Code 11, Segmentation fault: 11")
        #expect(summary.frames == [
            "Ducky  AppModel.handleUpdate(old:new:) + 120",
            "DuckyKit  +99",
            "libdispatch.dylib  _dispatch_call_block_and_release + 32",
        ])
        #expect(summary.date != nil)
        #expect(summary.title == "Crash: EXC_BAD_ACCESS (SIGSEGV) KERN_INVALID_ADDRESS at 0x0000000000000010 in AppModel.handleUpdate(old:new:) + 120")
    }

    @Test func issueLinkIsPrefilledAndLeaksNothingPersonal() throws {
        let summary = try #require(CrashReportParser.parse(ips))
        let url = CrashIssue.url(for: summary)
        let text = url.absoluteString.removingPercentEncoding ?? url.absoluteString
        #expect(url.host() == "github.com")
        #expect(text.contains("template=crash_report.yml"))
        #expect(text.contains("version=0.2.0 (2)") || text.contains("version=0.2.0+(2)"))
        #expect(text.contains("AppModel.handleUpdate"))
        for secret in ["SECRET-KEY", "/Users/someone", "Mac16,7", "6A953F4E"] {
            #expect(!text.contains(secret))
        }
        #expect(url.absoluteString.count < 8000)
        // "+ 120" must survive as a plus sign, not turn into a space on GitHub.
        #expect(url.absoluteString.contains("%2B%20120") || url.absoluteString.contains("%20%2B%20120"))
        #expect(!url.absoluteString.contains("+"))
    }

    @Test func recognisesOnlyOurReports() {
        #expect(CrashReportParser.isReport(ips, forProcessNamed: "Ducky"))
        #expect(!CrashReportParser.isReport(ips, forProcessNamed: "geoanalyticsd"))
        #expect(CrashReportParser.parse("not a report") == nil)
    }

    @Test func longStacksAreCapped() {
        let summary = CrashSummary(appVersion: "1", osVersion: "x", exception: "EXC_CRASH",
                                   frames: Array(repeating: String(repeating: "f", count: 400), count: 40))
        #expect(CrashIssue.url(for: summary).absoluteString.count < 8000)
    }
}

@Suite("MetricKit crash diagnostics")
struct MetricKitCrashTests {
    @Test func callStackTreeBecomesFrames() throws {
        let json = #"{"callStackTree":0,"callStacks":[{"threadAttributed":false,"callStackRootFrames":[{"binaryName":"libsystem_kernel.dylib","offsetIntoBinaryTextSegment":1}]},{"threadAttributed":true,"callStackRootFrames":[{"binaryName":"Ducky","offsetIntoBinaryTextSegment":4242,"subFrames":[{"binaryName":"DuckyKit","offsetIntoBinaryTextSegment":99}]}]}]}"#
        let summary = MetricKitCrash.summary(exceptionType: 1, signal: 11, terminationReason: "Namespace SIGNAL, Code 11",
                                             appVersion: "0.2.1", buildVersion: "3", osVersion: "macOS 27.2",
                                             callStackJSON: Data(json.utf8))
        #expect(summary.exception == "EXC_BAD_ACCESS (SIGSEGV)")
        #expect(summary.frames == ["Ducky  +4242", "DuckyKit  +99"])
        #expect(summary.title == "Crash: EXC_BAD_ACCESS (SIGSEGV) in Ducky +4242")
    }
}
