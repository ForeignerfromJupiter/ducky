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

    func body(tag: String, assets: [(String, String)]) -> Data {
        let list = assets.map { #"{"name":"\#($0.0)","browser_download_url":"\#($0.1)"}"# }.joined(separator: ",")
        return Data(#"{"tag_name":"\#(tag)","html_url":"https://github.com/ForeignerfromJupiter/ducky/releases/tag/\#(tag)","draft":false,"assets":[\#(list)]}"#.utf8)
    }

    @Test func releaseAssetsMakeItInstallable() throws {
        let base = "https://github.com/ForeignerfromJupiter/ducky/releases/download/v0.2.3/"
        let update = try #require(try UpdateChecker.evaluate(body(tag: "v0.2.3", assets: [
            ("Ducky-0.2.3.zip", base + "Ducky-0.2.3.zip"), ("Ducky-0.2.3.zip.sha256", base + "Ducky-0.2.3.zip.sha256"),
        ]), current: "0.2.2"))
        #expect(update.canInstall)
        #expect(update.downloadURL?.lastPathComponent == "Ducky-0.2.3.zip")
    }

    @Test func missingChecksumOrOtherHostIsNotInstallable() throws {
        let base = "https://github.com/ForeignerfromJupiter/ducky/releases/download/v0.2.3/"
        let noChecksum = try UpdateChecker.evaluate(body(tag: "v0.2.3", assets: [("Ducky-0.2.3.zip", base + "Ducky-0.2.3.zip")]), current: "0.2.2")
        #expect(noChecksum?.canInstall == false)
        let elsewhere = try UpdateChecker.evaluate(body(tag: "v0.2.3", assets: [
            ("Ducky-0.2.3.zip", "https://example.com/Ducky-0.2.3.zip"), ("Ducky-0.2.3.zip.sha256", base + "Ducky-0.2.3.zip.sha256"),
        ]), current: "0.2.2")
        #expect(elsewhere?.canInstall == false)
        // A zip for another version isn't picked.
        let wrongName = try UpdateChecker.evaluate(body(tag: "v0.2.3", assets: [
            ("Ducky-0.2.2.zip", base + "Ducky-0.2.2.zip"), ("Ducky-0.2.2.zip.sha256", base + "Ducky-0.2.2.zip.sha256"),
        ]), current: "0.2.2")
        #expect(wrongName?.canInstall == false)
        // Old-style responses without assets still offer the page.
        #expect(try UpdateChecker.evaluate(body(tag: "v0.2.3"), current: "0.2.2")?.canInstall == false)
    }
}

@Suite("Update installer")
struct UpdateInstallerTests {
    @Test func checksumFileIsParsed() {
        let hash = String(repeating: "Ab", count: 32)
        #expect(UpdateInstaller.checksum(from: "\(hash)  Ducky-0.2.3.zip\n") == hash.lowercased())
        #expect(UpdateInstaller.checksum(from: "nothing here") == nil)
        #expect(UpdateInstaller.checksum(from: String(repeating: "z", count: 64)) == nil)
        #expect(UpdateInstaller.checksum(from: "") == nil)
    }

    @Test func requirementPinsDeveloperIDTeamAndBundleID() {
        let r = UpdateInstaller.requirement(bundleID: "com.ashik.audiorouter", teamID: "TEAM123456")
        #expect(r.contains("anchor apple generic"))
        #expect(r.contains("certificate 1[field.1.2.840.113635.100.6.2.6]"))
        #expect(r.contains(#"identifier "com.ashik.audiorouter""#))
        #expect(r.contains(#"certificate leaf[subject.OU] = "TEAM123456""#))
    }

    @Test func appleSignedAppIsNotAcceptedAsDucky() {
        // Valid signature, but not Developer ID from the team, so it must be refused.
        #expect(throws: UpdateError.badSignature) {
            try UpdateInstaller.verify(app: URL(fileURLWithPath: "/System/Applications/Calculator.app"), version: "1", bundleID: "com.apple.calculator", teamID: "TEAM123456")
        }
    }

    @Test func damagedZipIsRefused() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ducky-unpack-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let zip = dir.appending(path: "Ducky.zip")
        try Data("not a zip".utf8).write(to: zip)
        #expect(throws: UpdateError.unpackFailed) { try UpdateInstaller.unpack(zip, into: dir.appending(path: "out")) }
        // Same hash as `shasum -a 256`.
        #expect(try UpdateInstaller.sha256(of: zip) == "a3989126344744ef800dbc88bf7e744853f3f2eac75c9ab3301f4e845ef22078")
    }

    @Test func settingIsOnByDefaultAndOldFilesLoad() throws {
        #expect(AppSettings().installUpdatesAutomatically)
        #expect(try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8)).installUpdatesAutomatically)
    }
}

@Suite("Update schedule")
struct UpdateScheduleTests {
    @Test func aFailedCheckIsRetriedSoonerThanTomorrow() {
        #expect(UpdateSchedule.delay(afterFailures: 0) == .seconds(86_400))
        #expect(UpdateSchedule.delay(afterFailures: 1) == .seconds(300))
        #expect(UpdateSchedule.delay(afterFailures: 2) == .seconds(900))
        #expect(UpdateSchedule.delay(afterFailures: 50) == .seconds(3600))
    }
}
