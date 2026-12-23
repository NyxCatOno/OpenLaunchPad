# Releasing OpenLaunchPad

[Documentation index](README.md) · [Development and verification](DEVELOPMENT.md)

Installed copies update through Sparkle. **Check for Updates** in the search
field's menu reads `appcast.xml` from the latest GitHub release and installs the
DMG only if its EdDSA signature matches the public key in the app.

## The update signing key

`OPENLAUNCHPAD_UPDATE_KEY` in `project.yml` is the public half. The private half
stays in the owner's login Keychain, under the account `OpenLaunchPad`
(`OPENLAUNCHPAD_KEY_ACCOUNT` selects another). Sparkle's tools live in this
project's `.build`, and `release.sh` uses the same copy. Fetch them once, then
export a backup to keep in a password manager, never in the repository:

```sh
xcodebuild -project OpenLaunchPad.xcodeproj -scheme OpenLaunchPad -clonedSourcePackagesDirPath "$PWD/.build" -resolvePackageDependencies
.build/artifacts/sparkle/Sparkle/bin/generate_keys --account OpenLaunchPad -x BACKUP_FILE
```

On another Mac, import the backup with `-f BACKUP_FILE` and delete the file
afterwards. If the key is lost, installed copies can no longer update
themselves. Do not replace the key for any other reason. While the public key is
empty, the menu command is hidden and `release.sh` refuses to build.

## Developer ID and notarization

Install a **Developer ID Application** certificate with its private key. Run
`security find-identity -v -p codesigning` to check it. If more than one such
identity is available, set `OPENLAUNCHPAD_SIGNING_IDENTITY` to its 40-character
SHA-1 fingerprint. Keep the existing Sparkle key when changing Apple signatures.

Set up Apple's Keychain profile once on the release Mac. Enter the app-specific
password at the prompt. Keep credentials out of the repository and shell history.

```sh
xcrun notarytool store-credentials openlaunchpad-notary --team-id TEAM_ID --apple-id APPLE_ID
xcrun notarytool history -p openlaunchpad-notary
```

Set `OPENLAUNCHPAD_NOTARY_PROFILE` to use another saved profile. See
[Apple's notarization workflow](https://developer.apple.com/documentation/security/customizing-the-notarization-workflow)
and [Sparkle's signing instructions](https://sparkle-project.org/documentation/sandboxing/#code-signing).

## Steps

Build and publish from clean `main` with GitHub CLI access. Use an unused tag
and a build number above every published build. Output goes to
`Builds/release/VERSION-BUILD/`. Replace VERSION and BUILD in the commands below.

1. Raise both apps' versions in `project.yml`, run `xcodegen generate`, update
   the changelog and both READMEs, then commit.
2. Run `scripts/release.sh build VERSION BUILD`. It runs the core tests, builds
   arm64 Release and signs the Sparkle helpers, frameworks, agent and launcher
   from the inside out with Hardened Runtime and secure timestamps.
3. Run `scripts/release.sh notarize VERSION BUILD`. This submits the app to Apple
   in a ZIP, staples the app, then creates, signs, submits and staples the DMG.
   Only the final verified DMG is hashed. Keep the submission JSON files. Rerun
   the same command after an interruption to resume with the saved IDs.
   On rejection, inspect the corresponding log, correct the problem and move
   the old output directory aside before rebuilding.
4. Run `scripts/release.sh verify VERSION BUILD` to repeat the checksum, ticket,
   signature and Gatekeeper checks on the DMG and the app mounted from it.
   Test first launch from a downloaded copy on a clean Mac when available.
5. Push `main` and write the release notes to `Builds/release/VERSION-BUILD/notes.md`.
   Run `scripts/release.sh publish VERSION BUILD Builds/release/VERSION-BUILD/notes.md`.
   This rechecks build inputs and the DMG before signing the update with Sparkle.
6. Compare both published assets with the local files. On a Mac with the previous
   release, choose **Check for Updates** and confirm that it offers, installs,
   and reopens the new version.

Publishing creates a tag and a public GitHub release. Follow those steps only
when a release is requested; documentation/build work alone does not publish.

If `publish` stops on a GitHub server error, check the releases including drafts
(`gh api repos/LuckyFishOno/OpenLaunchPad/releases`) before running it again. A
second run creates another release. If an unpublished draft was left, upload the
missing files to it with `gh release upload`, compare their digests with the
local files, and publish it with `gh release edit TAG --draft=false --latest`.
`releases/latest/download` can serve the previous release for a few minutes
afterwards.

Copies without the updater (1.1 and earlier) must be updated by hand once. From
1.2.1 on, opening the replaced app also ends the outdated agent.

To test against another feed, pass `OPENLAUNCHPAD_FEED_URL` and
`OPENLAUNCHPAD_UPDATE_KEY` to `xcodebuild`.
