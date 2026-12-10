# Remove "Apple" from the App Intent description and bump the build number

Date: 2026-12-09 · Author: Opus (lead) · Implementer: Sonnet · Reviewer: Astra

## Problem

App Store Connect rejected build 3 during processing:

> ITMS-90626: Invalid Siri Support - App Intent description 'Adds a weigh-in to Lift (and Apple Health, if syncing is
> on).' cannot contain 'apple'

App Intent descriptions may not contain "Apple". Both intent descriptions also call the app "Lift", but the app's
display name is "Spotter" (`INFOPLIST_KEY_CFBundleDisplayName: Spotter` in `App/project.yml`), so they're corrected
in the same pass. Build number 3 has been uploaded, so the next upload must be 4.

`grep -rn -i apple` over the intent files finds only this one string. No test asserts on either description.

Non-goals: no other intent changes (titles, phrases, parameters stay as they are), no type renames.

## Standing rules

Follow literally. Stop and report on any mismatch or unexpected result. Don't commit, export or upload. Paths are
relative to `/Users/karan/Developer/workout-app`.

## Step 1 — `App/Sources/Intents/LiftIntents.swift`

Line 53, before:
```swift
    static let description = IntentDescription("Starts an empty workout, or one of your routines, in Lift.")
```
After:
```swift
    static let description = IntentDescription("Starts an empty workout, or one of your routines, in Spotter.")
```

Line 83, before:
```swift
    static let description = IntentDescription("Adds a weigh-in to Lift (and Apple Health, if syncing is on).")
```
After:
```swift
    // App Store processing rejects intent descriptions that contain "Apple" (ITMS-90626), so this says "the Health app".
    static let description = IntentDescription("Adds a weigh-in to Spotter (and the Health app, if syncing is on).")
```

Check: `grep -n -i "apple" App/Sources/Intents/LiftIntents.swift` prints only the comment line.

## Step 2 — `App/project.yml`

Before:
```yaml
    CURRENT_PROJECT_VERSION: "3"
```
After:
```yaml
    CURRENT_PROJECT_VERSION: "4"
```

## Step 3 — Regenerate, archive and check

```bash
cd App && xcodegen
S=/private/tmp/claude-501/-Users-karan-Developer-workout-app/e93bc9f7-99a0-49d8-b518-600300d7f2fe/scratchpad/intent
rm -rf "$S" && mkdir -p "$S"
xcodebuild -project Lift.xcodeproj -scheme Lift -destination 'generic/platform=iOS' -archivePath "$S/Lift.xcarchive" -allowProvisioningUpdates archive 2>&1 | grep -E "error|ARCHIVE"
A="$S/Lift.xcarchive/Products/Applications/Lift.app"
plutil -p "$A/Info.plist" | grep -E "CFBundleVersion"
plutil -p "$A/PlugIns/LiftWidgets.appex/Info.plist" | grep -E "CFBundleVersion"
grep -rli "apple health" "$A/Metadata.appintents" ; echo "apple-health matches: $?"
grep -rl "the Health app" "$A/Metadata.appintents"
```

Expect `** ARCHIVE SUCCEEDED **`; both `CFBundleVersion => "4"`; `apple-health matches: 1` (grep found nothing); the last
grep prints at least one file under `Metadata.appintents`. Don't export or upload.

## Step 4 — App tests

```bash
xcrun simctl shutdown all
cd App && xcodebuild test -project Lift.xcodeproj -scheme Lift -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' 2>&1 | grep -E "Test run with|hung|TEST (SUCCEEDED|FAILED)" | tail -4
```

Expect `** TEST SUCCEEDED **` with 162 tests. If it fails only with "The test runner hung before establishing
connection", run both commands once more; any other failure, stop and report.

## Acceptance criteria

1. Neither intent description contains "Apple" or "Lift"; the weigh-in one says "the Health app".
2. The archive's `Metadata.appintents` has no "Apple Health".
3. App and widget are build `4`.
4. App tests pass.
5. `git status` shows only `App/Sources/Intents/LiftIntents.swift`, `App/project.yml` and this spec.

## Report back

Files changed, each command with its last lines of output, deviations.
