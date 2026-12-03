import CryptoKit
import Foundation
import Security

/// Why an update couldn't be installed; the message is shown in the popover and Settings.
public enum UpdateError: Error, Equatable, Sendable, LocalizedError {
    case noDownload
    case download(String)
    case checksumMismatch
    case unpackFailed
    case badSignature
    case wrongApp(String)
    case cannotReplace(String)

    public var errorDescription: String? {
        switch self {
        case .noDownload: "This release has no download Ducky can install."
        case .download(let reason): "The download failed (\(reason))."
        case .checksumMismatch: "The download was damaged (checksum didn't match)."
        case .unpackFailed: "The download couldn't be unpacked."
        case .badSignature: "The download isn't signed by Ducky's developer, so it wasn't installed."
        case .wrongApp(let reason): "The download isn't the expected Ducky (\(reason))."
        case .cannotReplace(let reason): "Ducky couldn't replace itself (\(reason))."
        }
    }
}

/// Who signed the running copy of Ducky. Only a copy signed with a team ID can check that an
/// update comes from the same developer, so ad-hoc builds (forks, "Sign to Run Locally") never
/// install updates themselves.
public struct SigningIdentity: Equatable, Sendable {
    public let teamID: String?
    /// Signed with a Developer ID certificate (the published releases), as opposed to an Apple
    /// Development build made on the developer's own Mac.
    public let isDeveloperID: Bool

    public init(teamID: String?, isDeveloperID: Bool) {
        self.teamID = teamID
        self.isDeveloperID = isDeveloperID
    }

    /// Read from the running process's code signature.
    public static func current() -> SigningIdentity {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return SigningIdentity(teamID: nil, isDeveloperID: false) }
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        if SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode {
            _ = SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info)
        }
        let teamID = (info as? [String: Any])?[kSecCodeInfoTeamIdentifier as String] as? String
        var requirement: SecRequirement?
        let isDeveloperID = SecRequirementCreateWithString(UpdateInstaller.developerIDRequirement as CFString, [], &requirement) == errSecSuccess
            && requirement.map { SecCodeCheckValidity(code, [], $0) == errSecSuccess } == true
        return SigningIdentity(teamID: teamID, isDeveloperID: isDeveloperID)
    }
}

/// A downloaded, verified update waiting to be swapped in.
public struct PreparedUpdate: Equatable, Sendable {
    public let version: String
    /// The new Ducky.app, on the same volume as the installed one.
    public let app: URL
    /// Holds the zip and the unpacked app; removed after installing.
    public let stagingDirectory: URL
}

/// Downloads a release, checks it and swaps it in for the running app. Every step must pass:
/// the zip matches the release's SHA-256, and the app inside is a valid Developer ID signature
/// from the running copy's own team with Ducky's bundle ID and the expected version.
public enum UpdateInstaller {
    /// Apple's Developer ID Certification Authority marker on the intermediate certificate.
    static let developerIDRequirement = "anchor apple generic and certificate 1[field.1.2.840.113635.100.6.2.6]"

    /// The code requirement a downloaded Ducky.app must meet.
    static func requirement(bundleID: String, teamID: String) -> String {
        "\(developerIDRequirement) and identifier \"\(bundleID)\" and certificate leaf[subject.OU] = \"\(teamID)\""
    }

    /// The hash from a `shasum -a 256` line ("<hex>  Ducky-0.2.3.zip"), lowercased.
    static func checksum(from text: String) -> String? {
        guard let token = text.split(whereSeparator: \.isWhitespace).first, token.count == 64,
              token.allSatisfy(\.isHexDigit) else { return nil }
        return token.lowercased()
    }

    static func sha256(of file: URL) throws -> String {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    /// Downloads, checks and unpacks `update` next to `installed`. Nothing is replaced yet.
    public static func prepare(_ update: AvailableUpdate, replacing installed: URL, bundleID: String, teamID: String,
                               session: URLSession = .shared) async throws -> PreparedUpdate {
        guard let downloadURL = update.downloadURL, let checksumURL = update.checksumURL else { throw UpdateError.noDownload }
        let fm = FileManager.default
        // A temporary folder on the same volume as the installed app, so the final swap is a rename.
        let staging: URL
        do {
            staging = try fm.url(for: .itemReplacementDirectory, in: .userDomainMask, appropriateFor: installed, create: true)
        } catch {
            throw UpdateError.cannotReplace(error.localizedDescription)
        }
        do {
            let expected: String
            let zip = staging.appending(path: "Ducky-\(update.version).zip")
            do {
                let (checksumData, checksumResponse) = try await session.data(from: checksumURL)
                guard (checksumResponse as? HTTPURLResponse)?.statusCode == 200,
                      let hash = checksum(from: String(decoding: checksumData, as: UTF8.self)) else {
                    throw UpdateError.download("no checksum")
                }
                expected = hash
                let (file, response) = try await session.download(from: downloadURL)
                guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                    throw UpdateError.download("HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)")
                }
                try fm.moveItem(at: file, to: zip)
            } catch let error as UpdateError {
                throw error
            } catch {
                throw UpdateError.download(error.localizedDescription)
            }
            guard try sha256(of: zip) == expected else { throw UpdateError.checksumMismatch }
            let app = try unpack(zip, into: staging.appending(path: "unpacked"))
            try verify(app: app, version: update.version, bundleID: bundleID, teamID: teamID)
            return PreparedUpdate(version: update.version, app: app, stagingDirectory: staging)
        } catch {
            try? fm.removeItem(at: staging)
            throw error
        }
    }

    /// Unzips with `ditto` (keeps signatures, symlinks and extended attributes intact).
    static func unpack(_ zip: URL, into directory: URL) throws -> URL {
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        process.arguments = ["-x", "-k", zip.path(percentEncoded: false), directory.path(percentEncoded: false)]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        do {
            try process.run()
        } catch {
            throw UpdateError.unpackFailed
        }
        process.waitUntilExit()
        let apps = ((try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "app" }
        guard process.terminationStatus == 0, apps.count == 1, let app = apps.first else { throw UpdateError.unpackFailed }
        return app
    }

    /// The whole bundle's signature (all architectures, nested code, strict) against `requirement`,
    /// then the bundle ID and version in its Info.plist.
    static func verify(app: URL, version: String, bundleID: String, teamID: String) throws {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(Self.requirement(bundleID: bundleID, teamID: teamID) as CFString, [], &requirement) == errSecSuccess,
              let requirement else { throw UpdateError.badSignature }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess else { throw UpdateError.badSignature }
        guard let info = NSDictionary(contentsOf: app.appending(path: "Contents/Info.plist")) else { throw UpdateError.wrongApp("no Info.plist") }
        guard info["CFBundleIdentifier"] as? String == bundleID else { throw UpdateError.wrongApp("different bundle ID") }
        guard info["CFBundleShortVersionString"] as? String == version else { throw UpdateError.wrongApp("not version \(version)") }
    }

    /// Swaps the prepared app in for `installed` in one step. The running process keeps going on
    /// the old code it has loaded; relaunch to start the new version.
    public static func install(_ prepared: PreparedUpdate, replacing installed: URL) throws {
        let fm = FileManager.default
        defer { try? fm.removeItem(at: prepared.stagingDirectory) }
        do {
            _ = try fm.replaceItemAt(installed, withItemAt: prepared.app, backupItemName: nil, options: [])
        } catch {
            throw UpdateError.cannotReplace(error.localizedDescription)
        }
    }

    /// Discards a prepared update that won't be installed.
    public static func discard(_ prepared: PreparedUpdate) {
        try? FileManager.default.removeItem(at: prepared.stagingDirectory)
    }

    /// Whether the app at `installed` can be replaced by the current user (not translocated,
    /// not on a read-only disk image, folder writable).
    public static func canReplace(_ installed: URL) -> Bool {
        let path = installed.path(percentEncoded: false)
        guard installed.pathExtension == "app", !path.contains("/AppTranslocation/") else { return false }
        let fm = FileManager.default
        return fm.isWritableFile(atPath: installed.deletingLastPathComponent().path(percentEncoded: false))
            && fm.isWritableFile(atPath: path)
    }
}
