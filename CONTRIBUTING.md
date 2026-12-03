# Contributing

Start with `ARCHITECTURE.md` for how the app fits together.

## Setup

- macOS 15 or later, Xcode 27, [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`).
- `Ducky.xcodeproj` is generated from `project.yml` and not checked in. Run `xcodegen generate`
  (or `scripts/build.sh`) after changing `project.yml` or adding/removing files in `App/` or `CLI/`.
- Signing: nothing to set up. Builds are signed ad-hoc ("Sign to Run Locally"), which needs no
  Apple account; macOS asks for permissions again after each rebuild. To sign with your own team
  (permissions then stick), see the comment at the top of `Config/Signing.xcconfig`.

## Build and test

```bash
scripts/build.sh                             # Debug build of app + CLI; fails on any compiler warning
swift test --package-path Packages/DuckyKit  # unit tests (fast, no signing needed)
scripts/install.sh                           # Release build → /Applications/Ducky.app, relaunch
```

Install to `/Applications` before testing launch at login or permissions: macOS ties them to
the app copy that asked.

The `ducky` tool (`build/DerivedData/Build/Products/Debug/ducky`) shows what the app sees:
`list`, `watch`, `apps`, `defaults`, `volume`, `ddc`, `bench`, `crash-report`, `set-output`,
`set-input`, `set-alert`.

## Rules of the codebase

- **Zero warnings.** Swift 6 language mode with complete strict concurrency; `scripts/build.sh`
  fails on any warning.
- **No third-party dependencies.**
- **Unsafe and private-API code only in `CoreAudio/`, `Engine/` and `Display/`.** Everything
  else uses their safe APIs (`AudioSystem`, `AppVolumeEngine`, `DisplayAudio`).
- **Decisions are pure and tested.** New behaviour goes into a value type that takes a snapshot
  and settings and returns a decision, with tests in `Packages/DuckyKit/Tests` (Swift Testing:
  `@Test`, `#expect`). `AppModel` only carries the decisions out.
- **Devices by UID, never by `AudioObjectID`.**
- **Settings stay compatible.** New settings get a default and are decoded with
  `decodeIfPresent`; add the key to `CodingKeys` (a test fails if you forget). Bump
  `AppSettings.currentVersion` only for a breaking change, with a migration and a test.
- **Errors show inline** in the popover, never as alerts that steal focus.
- **New Core Audio listeners report precisely what changed** (`SnapshotChanges`), so the
  monitor keeps re-reading only what's needed. `ducky bench` checks incremental reads match full ones.

## Testing on hardware

Anything that touches devices is checked by hand with the lists in `docs/TESTING.md`
(switching, Bluetooth, per-app volume, calls, monitor volume, crash reporting).

## Releasing (maintainer)

Needs the maintainer's Apple Developer account in Xcode (Developer ID + notarization).

1. Bump `MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in `project.yml`.
2. `scripts/release.sh`: archive, Developer ID signing, notarization, stapling; output in
   `build/release/Ducky-<version>.zip` with a `.sha256`.
3. Tag the commit, then publish the zip as a GitHub release in the public repo
   (`ForeignerfromJupiter/ducky`), marked latest so the in-app update check finds it. Upload both
   `Ducky-<version>.zip` and `Ducky-<version>.zip.sha256` with exactly those names: Ducky installs
   updates itself only when it finds both and the app inside is Developer ID–signed by the same team.

## Docs

- `ARCHITECTURE.md`: how it fits together.
- `docs/TESTING.md`: manual hardware checklists.
- `docs/NOTES.md`: findings and ideas for later.
- `docs/PRD.md`: the original product requirements (historical).
- `CLAUDE.md`: detailed conventions for AI coding assistants; also a useful deep reference.
