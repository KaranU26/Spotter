# Make every target iPhone-only

Date: 2026-12-09 · Author: Opus (lead) · Implementer: Sonnet · Reviewer: Astra

## Problem

App Store Connect validation rejects the build: *"The UIInterfaceOrientationPortrait orientations were provided for the
UISupportedInterfaceOrientations Info.plist key in the com.kubhi.spotter bundle, but you need to include all of … to
support iPad multitasking."*

The app is meant to be iPhone-only and portrait-only. `App/project.yml` sets `TARGETED_DEVICE_FAMILY: "1"` in the
project-level `settings: base:` (line 16), but XcodeGen's per-target presets set `TARGETED_DEVICE_FAMILY = 1,2` on each
iOS target, which overrides the project level. `xcodebuild -showBuildSettings` resolves `1,2` for `Lift`, `LiftWidgets`
and `LiftTests`, and the archived app's Info.plist has `UIDeviceFamily = [1, 2]`. An iPad app must support all four
orientations, hence the rejection.

## Fix

Set `TARGETED_DEVICE_FAMILY: "1"` in each target's own `settings: base:`. Keep portrait-only. Non-goals: no iPad
support, no orientation change, no Swift changes.

## Standing rules

Follow literally. Stop and report on any mismatch or unexpected result. Don't commit. Paths are relative to
`/Users/karan/Developer/workout-app`.

## Step 1 — `App/project.yml`

1. Project level, before (line 16):
   ```yaml
       TARGETED_DEVICE_FAMILY: "1"
   ```
   After:
   ```yaml
       # iPhone only. XcodeGen's target presets override this with "1,2", so each target sets it again below.
       TARGETED_DEVICE_FAMILY: "1"
   ```
2. Target `Lift`, before:
   ```yaml
           PRODUCT_NAME: Lift
   ```
   After:
   ```yaml
           PRODUCT_NAME: Lift
           TARGETED_DEVICE_FAMILY: "1"
   ```
3. Target `LiftTests`, before:
   ```yaml
           BUNDLE_LOADER: "$(TEST_HOST)"
   ```
   After:
   ```yaml
           BUNDLE_LOADER: "$(TEST_HOST)"
           TARGETED_DEVICE_FAMILY: "1"
   ```
4. Target `LiftWidgets`, before:
   ```yaml
           PRODUCT_NAME: LiftWidgets
   ```
   After:
   ```yaml
           PRODUCT_NAME: LiftWidgets
           TARGETED_DEVICE_FAMILY: "1"
   ```

## Step 2 — Regenerate and check the settings

```bash
cd App && xcodegen
for t in Lift LiftWidgets LiftTests; do echo "$t:"; xcodebuild -project Lift.xcodeproj -target $t -showBuildSettings 2>/dev/null | grep " TARGETED_DEVICE_FAMILY"; done
```

Expect `TARGETED_DEVICE_FAMILY = 1` for all three. `git diff App/Config` must show no changes (the Info.plist files
don't carry the device family).

## Step 3 — Archive and check the built app

```bash
S=/private/tmp/claude-501/-Users-karan-Developer-workout-app/e93bc9f7-99a0-49d8-b518-600300d7f2fe/scratchpad/iphone-only
rm -rf "$S" && mkdir -p "$S"
cd App && xcodebuild -project Lift.xcodeproj -scheme Lift -destination 'generic/platform=iOS' -archivePath "$S/Lift.xcarchive" -allowProvisioningUpdates archive 2>&1 | grep -E "error|ARCHIVE"
plutil -p "$S/Lift.xcarchive/Products/Applications/Lift.app/Info.plist" | grep -A3 UIDeviceFamily
plutil -p "$S/Lift.xcarchive/Products/Applications/Lift.app/PlugIns/LiftWidgets.appex/Info.plist" | grep -A3 UIDeviceFamily
```

Expect `** ARCHIVE SUCCEEDED **`, and `UIDeviceFamily` listing only `1` for both the app and the widget extension.
Don't export or upload anything.

## Step 4 — App tests

```bash
cd App && xcodebuild test -project Lift.xcodeproj -scheme Lift -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' 2>&1 | tail -3
```

Expect `** TEST SUCCEEDED **`.

## Acceptance criteria

1. All three targets resolve `TARGETED_DEVICE_FAMILY = 1`.
2. The archived app and widget have `UIDeviceFamily = [1]`.
3. The app tests pass.
4. `git status` shows only `App/project.yml` and this spec.

## Report back

Files changed, each command with its last lines of output, deviations.
