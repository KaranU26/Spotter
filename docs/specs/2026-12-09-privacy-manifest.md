# Add a privacy manifest and bump the build number

Date: 2026-12-09 · Author: Opus (lead) · Implementer: Sonnet · Reviewer: Astra

## Problem

Build 2 uploaded to App Store Connect successfully (`UPLOAD SUCCEEDED`, state `PROCESSING`), but it never appeared in
TestFlight. Apple rejects, after processing, any build that calls a "required reason" API without declaring it in a
privacy manifest (`PrivacyInfo.xcprivacy`, ITMS-91053). The app and its widget extension both read `UserDefaults`:

- `App/Sources/LiftApp.swift:70` (`@AppStorage`), `App/Sources/Design/Haptics.swift:12`,
  `App/Sources/Models/WidgetSync.swift:14-15`, `App/Sources/Models/CSVTransfer.swift:575`,
  `App/Sources/Models/HealthSync.swift:16,206`: the app's own defaults.
- `App/Shared/WidgetSnapshot.swift:81`: `UserDefaults(suiteName: "group.com.kubhi.spotter")`, the app group shared by
  the app and the widget.

No bundle has a privacy manifest. Nothing in `App/Sources`, `App/Shared`, `App/Widgets` or `StickKit/Sources` uses the
other required-reason APIs (file timestamps, system boot time, disk space, active keyboards) or the network, so the app
tracks nothing and collects no data that leaves the device. (File timestamp calls exist only in `App/Tests`, which
isn't shipped.)

Build number 2 has been uploaded once already, so the next upload must use 3.

## Fix

1. One manifest file, `App/Shared/PrivacyInfo.xcprivacy`. `App/Shared` is already a source folder of both the `Lift`
   and `LiftWidgets` targets (`App/project.yml`, `sources:` of each), and XcodeGen 2.49 copies `.xcprivacy` files into
   the resources phase, so both bundles get the file. It declares `UserDefaults` with reasons `CA92.1` (the app's own
   defaults) and `1C8F.1` (the shared app group), no tracking, and no collected data.
2. `CURRENT_PROJECT_VERSION` goes from `"2"` to `"3"`.

Non-goals: no Swift changes, no other settings.

## Standing rules

Follow literally. Stop and report on any mismatch or unexpected result. Don't commit, export or upload. Paths are
relative to `/Users/karan/Developer/workout-app`.

## Step 1 — Create `App/Shared/PrivacyInfo.xcprivacy`

Full file contents:

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>NSPrivacyTracking</key>
	<false/>
	<key>NSPrivacyTrackingDomains</key>
	<array/>
	<key>NSPrivacyCollectedDataTypes</key>
	<array/>
	<key>NSPrivacyAccessedAPITypes</key>
	<array>
		<dict>
			<key>NSPrivacyAccessedAPIType</key>
			<string>NSPrivacyAccessedAPICategoryUserDefaults</string>
			<key>NSPrivacyAccessedAPITypeReasons</key>
			<array>
				<string>CA92.1</string>
				<string>1C8F.1</string>
			</array>
		</dict>
	</array>
</dict>
</plist>
```

Check: `plutil -lint App/Shared/PrivacyInfo.xcprivacy` prints `OK`.

## Step 2 — `App/project.yml`

Before:
```yaml
    CURRENT_PROJECT_VERSION: "2"
```
After:
```yaml
    CURRENT_PROJECT_VERSION: "3"
```

## Step 3 — Regenerate and confirm the file is a resource of both targets

```bash
cd App && xcodegen
grep -c "PrivacyInfo.xcprivacy in Resources" Lift.xcodeproj/project.pbxproj
```

Expect `xcodegen` to succeed and the count to be `2` or more (one `PBXBuildFile` per target). If it is `0`, stop and
report: don't change `project.yml` to force it.

## Step 4 — Archive and check the bundles

```bash
S=/private/tmp/claude-501/-Users-karan-Developer-workout-app/e93bc9f7-99a0-49d8-b518-600300d7f2fe/scratchpad/privacy
rm -rf "$S" && mkdir -p "$S"
cd App && xcodebuild -project Lift.xcodeproj -scheme Lift -destination 'generic/platform=iOS' -archivePath "$S/Lift.xcarchive" -allowProvisioningUpdates archive 2>&1 | grep -E "error|ARCHIVE"
A="$S/Lift.xcarchive/Products/Applications/Lift.app"
plutil -p "$A/PrivacyInfo.xcprivacy"
plutil -p "$A/PlugIns/LiftWidgets.appex/PrivacyInfo.xcprivacy"
plutil -p "$A/Info.plist" | grep -E "CFBundleVersion|UIDeviceFamily" -A2
```

Expect `** ARCHIVE SUCCEEDED **`; both manifests print with `NSPrivacyAccessedAPICategoryUserDefaults`, `CA92.1` and
`1C8F.1`; `CFBundleVersion => "3"`; `UIDeviceFamily` is only `1`. Don't export or upload.

## Step 5 — App tests

```bash
xcrun simctl shutdown all
cd App && xcodebuild test -project Lift.xcodeproj -scheme Lift -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' 2>&1 | grep -E "Test run with|hung|TEST (SUCCEEDED|FAILED)" | tail -4
```

Expect `** TEST SUCCEEDED **` with 162 tests. If it fails only with "The test runner hung before establishing
connection", run the two commands once more; if it fails any other way, stop and report.

## Acceptance criteria

1. `App/Shared/PrivacyInfo.xcprivacy` exists with the exact contents above and lints `OK`.
2. The archived `Lift.app` and `LiftWidgets.appex` each contain `PrivacyInfo.xcprivacy`.
3. The archived app's `CFBundleVersion` is `3` and `UIDeviceFamily` is `[1]`.
4. App tests pass.
5. `git status` shows only `App/project.yml`, `App/Shared/PrivacyInfo.xcprivacy` and this spec.

## Report back

Files changed, each command with its last lines of output, deviations.

---

## Round 1 corrections (from Astra's review)

Correction to the Problem section: the app *does* read file timestamps in shipped code.
`DatabaseLocation.earlierStores()` (`App/Sources/Models/Database.swift:83`) reads `.creationDateKey` of the database
files in the app's container. That is required-reason category `NSPrivacyAccessedAPICategoryFileTimestamp`, reason
`C617.1`. The widget extension's version is also hardcoded to `1.0 (1)` while the app is `0.2 (3)`; the two must match.

Each bundle now gets its own manifest:

- **App** (`Lift.app`): UserDefaults `CA92.1` (its own defaults) and `1C8F.1` (`App/Shared/WidgetSnapshot.swift:81`,
  compiled into the app too, reads the app-group suite), plus FileTimestamp `C617.1`.
- **Widget** (`LiftWidgets.appex`): UserDefaults `1C8F.1` only. It never touches `UserDefaults.standard`.
- Neither declares `NSPrivacyTrackingDomains` (Apple recommends omitting it when tracking is off).

### C1 — Delete the shared manifest

```bash
rm App/Shared/PrivacyInfo.xcprivacy
```

### C2 — Create `App/Sources/PrivacyInfo.xcprivacy` (app only; `Sources` belongs only to target `Lift`)

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>NSPrivacyTracking</key>
	<false/>
	<key>NSPrivacyCollectedDataTypes</key>
	<array/>
	<key>NSPrivacyAccessedAPITypes</key>
	<array>
		<dict>
			<key>NSPrivacyAccessedAPIType</key>
			<string>NSPrivacyAccessedAPICategoryUserDefaults</string>
			<key>NSPrivacyAccessedAPITypeReasons</key>
			<array>
				<string>CA92.1</string>
				<string>1C8F.1</string>
			</array>
		</dict>
		<dict>
			<key>NSPrivacyAccessedAPIType</key>
			<string>NSPrivacyAccessedAPICategoryFileTimestamp</string>
			<key>NSPrivacyAccessedAPITypeReasons</key>
			<array>
				<string>C617.1</string>
			</array>
		</dict>
	</array>
</dict>
</plist>
```

### C3 — Create `App/Widgets/PrivacyInfo.xcprivacy` (widget only; `Widgets` belongs only to target `LiftWidgets`)

```xml
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>NSPrivacyTracking</key>
	<false/>
	<key>NSPrivacyCollectedDataTypes</key>
	<array/>
	<key>NSPrivacyAccessedAPITypes</key>
	<array>
		<dict>
			<key>NSPrivacyAccessedAPIType</key>
			<string>NSPrivacyAccessedAPICategoryUserDefaults</string>
			<key>NSPrivacyAccessedAPITypeReasons</key>
			<array>
				<string>1C8F.1</string>
			</array>
		</dict>
	</array>
</dict>
</plist>
```

Check: `plutil -lint App/Sources/PrivacyInfo.xcprivacy App/Widgets/PrivacyInfo.xcprivacy` prints `OK` twice.

### C4 — `App/project.yml`: take both targets' versions from the build settings

Target `Lift`, before:
```yaml
      properties:
        CADisableMinimumFrameDurationOnPhone: true
```
After:
```yaml
      properties:
        CFBundleShortVersionString: $(MARKETING_VERSION)
        CFBundleVersion: $(CURRENT_PROJECT_VERSION)
        CADisableMinimumFrameDurationOnPhone: true
```

Target `LiftWidgets`, before:
```yaml
      properties:
        CFBundleDisplayName: Spotter
```
After:
```yaml
      properties:
        CFBundleShortVersionString: $(MARKETING_VERSION)
        CFBundleVersion: $(CURRENT_PROJECT_VERSION)
        CFBundleDisplayName: Spotter
```

### C5 — Regenerate and check the wiring

```bash
cd App && xcodegen
grep -n "PrivacyInfo.xcprivacy" Lift.xcodeproj/project.pbxproj
grep -A1 -E "CFBundle(ShortVersionString|Version)<" Config/Lift-Info.plist Widgets/Info.plist
```

Expect two `PBXFileReference` lines (one per manifest), each with one `in Resources` build file, in different
resource phases; no reference to `Shared/PrivacyInfo.xcprivacy`. Both Info.plists now show `$(MARKETING_VERSION)` and
`$(CURRENT_PROJECT_VERSION)` (xcodegen rewrites them; that's expected and they are tracked in git).

### C6 — Archive and check

Same commands as Step 4, then also:

```bash
plutil -p "$A/PlugIns/LiftWidgets.appex/Info.plist" | grep -E "CFBundle(ShortVersionString|Version)"
plutil -p "$A/Info.plist" | grep -E "CFBundle(ShortVersionString|Version)"
```

Expect `** ARCHIVE SUCCEEDED **`; the app manifest lists UserDefaults (`CA92.1`, `1C8F.1`) and FileTimestamp
(`C617.1`); the widget manifest lists only UserDefaults `1C8F.1`; neither has `NSPrivacyTrackingDomains`; both bundles
are version `0.2`, build `3`; `UIDeviceFamily` is `[1]`.

### C7 — App tests

Same as Step 5.

### Updated acceptance criteria

1. `App/Shared/PrivacyInfo.xcprivacy` is gone; `App/Sources/PrivacyInfo.xcprivacy` and `App/Widgets/PrivacyInfo.xcprivacy`
   exist with the exact contents above and lint `OK`.
2. The archived app and widget each contain their own manifest with the contents above.
3. Both archived bundles are `0.2 (3)`; the app's `UIDeviceFamily` is `[1]`.
4. App tests pass.
5. `git status` shows only `App/project.yml`, `App/Config/Lift-Info.plist`, `App/Widgets/Info.plist`, the two new
   manifests and this spec.

---

## Round 2 correction (from Astra's review)

`WidgetSnapshot.empty()` is dead-stripped from the app binary: `strings -a Lift.app/Lift | grep -c initWithSuiteName`
is `0` (the widget binary has `1`). The app shares the snapshot through the group *container* (`widget.json`), not
group defaults. So the app declares UserDefaults `CA92.1` only.

### R2-1 — `App/Sources/PrivacyInfo.xcprivacy`

Before:
```xml
			<array>
				<string>CA92.1</string>
				<string>1C8F.1</string>
			</array>
```
After:
```xml
			<array>
				<string>CA92.1</string>
			</array>
```

`App/Widgets/PrivacyInfo.xcprivacy` is unchanged (it keeps `1C8F.1`).

### R2-2 — Verify

```bash
plutil -lint App/Sources/PrivacyInfo.xcprivacy
```
Then repeat C6 (archive and checks) and C7 (tests). Expect the app manifest to list UserDefaults `CA92.1` and
FileTimestamp `C617.1` only; everything else as in C6.
