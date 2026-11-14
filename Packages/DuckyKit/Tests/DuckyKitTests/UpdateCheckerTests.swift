import Foundation
import Testing
@testable import DuckyKit

@Suite("Update checker")
struct UpdateCheckerTests {
    @Test func versionsCompareNumerically() {
        #expect(AppVersion("0.10.0")! > AppVersion("0.9.0")!)
        #expect(AppVersion("v0.2.0-alpha")! > AppVersion("0.1.0")!)
        #expect(AppVersion("1.0")! == AppVersion("1.0.0")!)
        #expect(AppVersion("v0.1.0-alpha")! == AppVersion("0.1.0")!)
        #expect(AppVersion("banana") == nil)
    }

    func body(tag: String, draft: Bool = false) -> Data {
        Data(#"{"tag_name":"\#(tag)","html_url":"https://github.com/ForeignerfromJupiter/ducky/releases/tag/\#(tag)","draft":\#(draft),"prerelease":false}"#.utf8)
    }

    @Test func newerReleaseIsOffered() throws {
        let update = try UpdateChecker.evaluate(body(tag: "v0.2.0"), current: "0.1.0")
        #expect(update?.version == "0.2.0")
        #expect(update?.pageURL.absoluteString.hasSuffix("/v0.2.0") == true)
    }

    @Test func sameOrOlderOrDraftIsNotOffered() throws {
        #expect(try UpdateChecker.evaluate(body(tag: "v0.1.0-alpha"), current: "0.1.0") == nil)
        #expect(try UpdateChecker.evaluate(body(tag: "v0.0.9"), current: "0.1.0") == nil)
        #expect(try UpdateChecker.evaluate(body(tag: "v9.0.0", draft: true), current: "0.1.0") == nil)
    }

    @Test func liveCurrentReleaseParses() throws {
        // Shape of the real API response for the published v0.1.0-alpha.
        #expect(try UpdateChecker.evaluate(body(tag: "v0.1.0-alpha"), current: "0.0.1")?.version == "0.1.0")
    }
}
