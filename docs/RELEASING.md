# Build verification and releases

[README](../README.md) covers installation and basic development. The
[release criteria in S005](PLAN.md#s005-публичный-устанавливаемый-выпуск)
track public release readiness. [S016](PLAN.md#s016-обновления-через-sparkle)
tracks Sparkle verification.

## Local builds

Use a full Xcode installation with its license accepted. The shared Pressure
scheme builds for arm64 and x86_64 with macOS 14 as its deployment target.
Release builds use `com.github.tomfordrumm.pressure`. Debug builds use
`local.pressure.development` and disable Sparkle. After adding or removing an
app source file or resource, run `python3 scripts/generate-project.py`.

```sh
scripts/test.sh
scripts/build.sh
open "$(cat build/artifact-path.txt)"
scripts/package.sh
```

The DMG in `build/` takes its version from
[Info.plist](../Sources/PressureApp/Info.plist). The build script stages the app
outside File Provider directories and writes the result path to
`build/artifact-path.txt`. Rebuild if the temporary app has been removed.

## Focused checks

Run the native quit, cancel, launch notification, and sound tests against the
disposable fixture.

```sh
scripts/build-action-fixture.sh
PRESSURE_ACTION_FIXTURE="$(cat build/action-fixture-path.txt)" \
  PRESSURE_SOUND_RESOURCES="$PWD/Resources/Sounds" scripts/test.sh
```

To check the app actions by hand, open the fixture with an unsaved test document
and a short CPU task.

```sh
open -n "$(cat build/action-fixture-path.txt)" --args --document --busy
```

Select **Pressure Action Fixture** in the panel. Request a normal quit, cancel
the fixture’s save dialog, and check that it stays open. Open the Force Quit
confirmation, cancel it once, then open it again and confirm. Check that the
fixture exits and disappears from the panel. The CPU task lasts at most 120
seconds.

Use an active macOS desktop session for tests that check display-link frames and
the leaderboard consent form.

```sh
PRESSURE_TEST_DESKTOP=1 scripts/test.sh
php backend/rules-test.php
```

Set `PRESSURE_PREVIEW_DIR` to save synthetic panel snapshots. For achievement
card exports, give `AchievementVisualTests` the source asset directory via
`PRESSURE_TEST_ASSETS` and an output directory via `PRESSURE_TEST_EXPORTS`. The
Debug-only preview below provides synthetic readings and charts, locale and
appearance controls, and Settings with in-memory preferences.

```sh
swift run --disable-sandbox --scratch-path /private/tmp/pressure-ui-preview PressureAchievementPreview --monitor
```

The preview uses a separate test setup with no production collector, Keychain,
progress, or network access. Use the installed release candidate for launch,
sleep and wake, VoiceOver, and live leaderboard verification.

## Monitor diagnostics

Run `swift run --disable-sandbox --scratch-path .build/spm PressureProbe` for
three read-only samples and an anonymized system summary. The
[technical design](PROJECT.md) documents the load policy, GPU support, and how
Pressure calculates and presents its readings.

For extended calibration, quit Pressure and start the build with diagnostics
enabled for that session.

```sh
open "$(cat build/artifact-path.txt)" --args --diagnostics
```

Recording stops after 24 hours or when Pressure quits. The two rotating files in
`~/Library/Logs/Pressure/`, `diagnostics.jsonl` and
`diagnostics.previous.jsonl`, are limited to 64 MiB each. They contain system
readings, effective scores, lifecycle events, collection timings, and errors.
They omit app names, PIDs, paths, and document contents.

## Local signing and notarization

Use a Developer ID Application identity and a `notarytool` profile already
saved in Keychain. Replace the example values with the identity and profile
names.

```sh
export SIGN_IDENTITY='Developer ID Application: …'
export NOTARY_PROFILE='my-notary-profile'
scripts/build.sh
scripts/notarize.sh
scripts/verify-release.sh build/Pressure-X.Y.Z.dmg
```

`scripts/notarize.sh` waits for Apple to accept both the app and DMG, staples
their tickets, and refreshes the DMG checksum.

## Verify a candidate in GitHub Actions

Open the [Release workflow](https://github.com/tomfordrumm/Pressure/actions/workflows/release.yml)
and run it manually from `main`. After approval in the `release` environment,
the workflow runs the tests, checks the universal build, signs and notarizes
the app and DMG, runs Gatekeeper, and verifies the Sparkle ZIP signature and
appcast. The default run records the checks in its log. The optional
`attach_candidate` input adds the verified DMG, ZIP, and checksums as a
seven-day Actions artifact. Signed-in GitHub users with read access can download
attached artifacts. [GitHub Actions artifact access](https://docs.github.com/en/actions/how-tos/manage-workflow-runs/download-workflow-artifacts).

The protected environment uses `DEVELOPER_ID_P12_BASE64`,
`DEVELOPER_ID_P12_PASSWORD`, `NOTARY_KEY_P8_BASE64`, `NOTARY_KEY_ID`,
`NOTARY_ISSUER_ID`, and `SPARKLE_PRIVATE_KEY`. The Sparkle key must match
`SUPublicEDKey` in the app. Keep secrets in Keychain or the GitHub environment.

## Publish a release

After the checks in [S005](PLAN.md#s005-публичный-устанавливаемый-выпуск) and
explicit approval to publish, tag a commit from `main` with `vX.Y.Z`. The tag
must match `CFBundleShortVersionString` in Info.plist and `CFBundleVersion`
must increase for each release. The tag workflow publishes the verified
versioned DMG, Sparkle ZIP, and SHA-256 files to GitHub Releases. It downloads
the public ZIP, checks that its bytes match the signed archive, and then deploys
`appcast.xml` to GitHub Pages over HTTPS.
