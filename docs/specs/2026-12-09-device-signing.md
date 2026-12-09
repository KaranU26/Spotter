# Real bundle IDs and signing team, for running on a personal iPhone

Date: 2026-12-09 · Author: Opus (lead) · Implementer: Sonnet · Reviewer: Astra

## Goal

The owner wants to run the app on their own iPhone with their paid Apple Developer account. Replace the placeholder
`com.example.lift` identifiers with the owner's, and set the signing team, so Xcode's automatic signing works.

| What | Old | New |
|---|---|---|
| App bundle ID | `com.example.lift` | `com.kubhi.spotter` |
| Widget extension | `com.example.lift.widgets` | `com.kubhi.spotter.widgets` |
| Unit tests | `com.example.lift.tests` | `com.kubhi.spotter.tests` |
| App Group | `group.com.example.lift` | `group.com.kubhi.spotter` |
| URL type name | `com.example.lift` | `com.kubhi.spotter` |
| Bundle ID prefix (xcodegen) | `com.example` | `com.kubhi` |
| Development team | (none) | `343VM49F7W` |

## Non-goals

- The URL scheme stays `lift` (`lift://start`, used by the widgets). Product, target and scheme names stay `Lift`.
- No change to app behaviour, data storage, or any Swift file except the one string in step 2.
- Don't edit the old specs in `docs/specs/` that mention `group.com.example.lift`; they're history.

## Standing rules

- Follow the steps literally and in order. If a "before" snippet doesn't match, or a result differs from what's
  expected, stop and report (command, full output, file and line). Don't improvise.
- Don't commit. Don't edit `App/Sources/**`, `App/Tests/**` or `docs/specs/2026-12-04-batch4-hardening.md`; they hold
  the owner's uncommitted work.
- Paths are relative to `/Users/karan/Developer/workout-app`.

## Step 1 — `App/project.yml`

Make exactly these edits:

1. Line 4. Before: `  bundleIdPrefix: com.example` → After: `  bundleIdPrefix: com.kubhi`
2. Under `settings: base:` (top level), directly after the line `    CODE_SIGN_STYLE: Automatic`, add:
   ```yaml
       DEVELOPMENT_TEAM: 343VM49F7W
   ```
   (four spaces of indentation, the same as `CODE_SIGN_STYLE`).
3. Line 45. Before: `          - CFBundleURLName: com.example.lift` → After: `          - CFBundleURLName: com.kubhi.spotter`
4. Line 52 (target `Lift` entitlements). Before:
   `        com.apple.security.application-groups: [group.com.example.lift]` → After:
   `        com.apple.security.application-groups: [group.com.kubhi.spotter]`
5. Line 55. Before: `        PRODUCT_BUNDLE_IDENTIFIER: com.example.lift` → After: `        PRODUCT_BUNDLE_IDENTIFIER: com.kubhi.spotter`
6. Line 82. Before: `        PRODUCT_BUNDLE_IDENTIFIER: com.example.lift.tests` → After:
   `        PRODUCT_BUNDLE_IDENTIFIER: com.kubhi.spotter.tests`
7. Line 103 (target `LiftWidgets` entitlements). Same before/after as edit 4.
8. Line 106. Before: `        PRODUCT_BUNDLE_IDENTIFIER: com.example.lift.widgets` → After:
   `        PRODUCT_BUNDLE_IDENTIFIER: com.kubhi.spotter.widgets`

Check: `grep -n "example" App/project.yml` → no output.

## Step 2 — `App/Shared/WidgetSnapshot.swift`

Line 44. Before:

```swift
    static let appGroup = "group.com.example.lift"
```

After:

```swift
    static let appGroup = "group.com.kubhi.spotter"
```

## Step 3 — Regenerate

Run: `cd App && xcodegen` → expect `Created project at …/Lift.xcodeproj`.

Then `git diff App/Config` must show exactly these changes and nothing else:
- `App/Config/Lift.entitlements` and `App/Config/LiftWidgets.entitlements`: `group.com.example.lift` →
  `group.com.kubhi.spotter`.
- `App/Config/Lift-Info.plist`: the `CFBundleURLName` string `com.example.lift` → `com.kubhi.spotter` (the
  `CADisableMinimumFrameDurationOnPhone` lines from the earlier fluid-motion change are already there and stay).

Check: `grep -rn "com\.example" App/project.yml App/Config App/Shared App/Widgets` → no output.
Check: `grep -c "DEVELOPMENT_TEAM = 343VM49F7W" App/Lift.xcodeproj/project.pbxproj` → a number ≥ 2.

## Step 4 — `README.md`

Before (section "Running on a real iPhone"):

```
The Simulator runs without signing. A real device needs your development team set on the Lift and LiftWidgets
targets, because HealthKit and the App Group (`group.com.example.lift`) are signed capabilities. If you change the
bundle IDs, change the App Group in `App/project.yml` and `WidgetSnapshot.appGroup` to match.
```

After:

```
The bundle IDs are `com.kubhi.spotter` (plus `.widgets` and `.tests`) and the App Group is
`group.com.kubhi.spotter`, signed with team `343VM49F7W`. The team is `DEVELOPMENT_TEAM` in `App/project.yml`: set
it there, not in Xcode's Signing tab, because `xcodegen` rewrites the project. To run on a phone: sign in to the
developer account in Xcode → Settings → Accounts, connect the iPhone (iOS 26.1 or later), turn on Settings → Privacy
& Security → Developer Mode, then `cd App && xcodegen && open Lift.xcodeproj`, pick the phone and Run. If you change
the bundle IDs, change the App Group in `App/project.yml` and `WidgetSnapshot.appGroup` to match.
```

## Step 5 — Verify

1. Compiles for a device (no signing needed for this check):
   ```bash
   cd App && xcodebuild -project Lift.xcodeproj -scheme Lift -destination 'generic/platform=iOS' CODE_SIGNING_ALLOWED=NO build 2>&1 | tail -5
   ```
   Expect `** BUILD SUCCEEDED **`.
2. App tests:
   ```bash
   cd App && xcodebuild test -project Lift.xcodeproj -scheme Lift -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' 2>&1 | tail -5
   ```
   Expect `** TEST SUCCEEDED **`.
3. Signed device build (may fail for account reasons, which is fine):
   ```bash
   cd App && xcodebuild -project Lift.xcodeproj -scheme Lift -destination 'generic/platform=iOS' -allowProvisioningUpdates build 2>&1 | grep -E "error|BUILD" | head -10
   ```
   If it succeeds, report that. If it fails only because no Apple account is signed in to Xcode, or there's no
   signing certificate or provisioning profile, report the error lines verbatim and treat the step as done (the
   owner signs in to Xcode next). Any other failure: stop and report.

## Acceptance criteria

1. No `com.example` in `App/project.yml`, `App/Config/**`, `App/Shared/**` or `App/Widgets/**`.
2. `DEVELOPMENT_TEAM = 343VM49F7W` is in the generated project for the app targets.
3. Both entitlements files list only `group.com.kubhi.spotter`, and `WidgetSnapshot.appGroup` matches it.
4. The unsigned device build and the app tests succeed.
5. `git status` shows changes only in `App/project.yml`, `App/Config/*`, `App/Shared/WidgetSnapshot.swift`,
   `README.md` and this spec, plus the earlier fluid-motion files and the owner's untouched batch-4 changes.

## Report back

Files changed, each command with its last lines of output, the Step 5.3 result, and any deviations.
