# Batch 3: performance and battery

- **Date:** 2 Dec 2026
- **Status:** ready to implement
- **App:** Spotter (code name Lift), `App/`. SwiftUI + SwiftData, iOS 26.1, Swift 6, default actor isolation MainActor.
  The `StickKit/` Swift package (swift-tools 6.0, iOS 17 / macOS 14) holds the Metal renderer.
- **Branch:** `fixes/batch-1-2`. Batches 1 and 2 are committed on it, so the working tree starts clean at `50204b0`.

## Baseline

This batch's diff, untracked files included, without touching the real index:

```bash
cd /Users/karan/Developer/workout-app
I=$(mktemp); cp .git/index "$I"; GIT_INDEX_FILE="$I" git add -A
GIT_INDEX_FILE="$I" git diff --cached --stat HEAD -- . ':(exclude)docs'
GIT_INDEX_FILE="$I" git diff --cached HEAD -- . ':(exclude)docs'
rm "$I"
```

Don't commit, stash, reset, check out or create branches.

## Goal

Stop wasting the main thread, memory and battery, with no visible change to what the app shows:

1. **Image caches:** the exercise thumbnail and anatomy caches have no size limit. They render synchronously in view bodies
   and block the main thread while waiting on the GPU (audit H11).
2. **3D views:** every live 3D view (`StickMTKView`) draws at 60 fps with 4× MSAA forever, even off screen, in a hidden tab,
   in the background, or when nothing moves (audit M11).
3. **Catalog:** `ExerciseCatalog.animation(for:)` writes to an observed dictionary during view bodies, which invalidates
   every view reading the catalog (audit M12).
4. **Heavy work in view bodies:**
   - Profile recomputes streaks, 12-week totals and all-time volume on every redraw (audit H12).
   - The month and year recaps rebuild from all history on every redraw, including every day tap (audit C4, rest of it).
   - The finish screen loads every finished workout twice just to count them (audit M14).
5. **Rest timers:** two `TimelineView`s redraw 30 times a second during every rest (audit M14).
6. **Progress photos:** they're decoded and downscaled at full size on the main thread when added, and decoded in the body
   when viewed (audit M14).

## Product decisions (made by the product owner, 2 Dec 2026)

- **Rest bar and ring:** update once a second and animate smoothly between ticks, instead of redrawing continuously.
- Nothing else may look different. Same images, same 3D quality (4× MSAA stays), same numbers.

## Non-goals

- Moving statistics to a background `ModelActor`. Here they're cached on the main actor and recomputed only when data
  changes.
- Reduce Motion handling for the 3D views (audit H9), dark mode, contrast and hit targets: batch 4.
- Any schema change. **No stored-property changes to any `@Model`.**
- Widget, Health, Live Activity, CSV.
- Changing what 3D views look like: MSAA, outline widths, camera, spin speed.

---

## 1. Bounded, asynchronous image caches

### 1a. StickKit: a non-blocking snapshot

`StickKit/Sources/StickKit/StickRenderer.swift`: add the following beside the existing `snapshot(...)`. Keep the
synchronous one unchanged; the Mac tools and tests use it.

```swift
/// Same as `snapshot`, but waits for the GPU without blocking the calling thread.
public func snapshotAsync(_ scene: StickScene, camera: OrbitCamera, width: Int, height: Int, outlinePixels: Float,
                          backdrop: Backdrop = .stage, highlight: MuscleHighlight = .none) async throws -> CGImage
```

- Encode exactly as `snapshot` does. Share the setup through a private helper rather than duplicating it.
- Replace `commands.waitUntilCompleted()` with
  `await withCheckedContinuation { c in commands.addCompletedHandler { _ in c.resume() }; commands.commit() }`. Register the
  handler before `commit()`.
- After the await, check `commands.status == .completed` (throw `StickRendererError.setupFailed("snapshot gpu")` otherwise),
  then read the buffer and build the `CGImage` as today.
- `StickRenderer` is `@MainActor`. Encoding stays on the main actor, which is cheap. Only the GPU wait is no longer
  blocking. Don't make the renderer usable off the main actor.

### 1b. App: one bounded cache type

New file `App/Sources/Design/RenderedImageCache.swift`:

```swift
/// UIImages keyed by string, bounded by decoded size, emptied on a memory warning. Renders each key once even when
/// several views ask at the same time.
@MainActor
final class RenderedImageCache {
    init(name: String, costLimit: Int)
    func cached(_ key: String) -> UIImage?
    /// Returns the cached image, or runs `render` once per key (concurrent callers share the same task) and caches the result.
    func image(_ key: String, render: @escaping @MainActor () async -> UIImage?) async -> UIImage?
    func removeAll()
    /// Bytes an image holds once decoded: `bytesPerRow × height` of its CGImage, or `width × height × 4` at its scale.
    nonisolated static func cost(of image: UIImage) -> Int
}
```

- Back it with `NSCache<NSString, UIImage>`, with `totalCostLimit = costLimit` and each entry's cost set by `cost(of:)`.
- Keep in-flight renders in `[String: Task<UIImage?, Never>]`, removing each entry when its task finishes. A nil result
  isn't cached.
- Observe `UIApplication.didReceiveMemoryWarningNotification` and call `removeAll()`. A block-based observer stored in the
  instance is fine; `shared` instances live forever.

### 1c. `ThumbnailCache` (`App/Sources/Views/Components/ExerciseVisuals.swift`)

- Back it with `RenderedImageCache(name: "thumbnails", costLimit: 24 * 1024 * 1024)`.
- **API:**
  - `func cached(for info: ExerciseInfo, points: CGFloat, scale: CGFloat, backdrop: Backdrop = .stage) -> UIImage?`
  - `func image(for info: ExerciseInfo, catalog: ExerciseCatalog, points: CGFloat, scale: CGFloat, backdrop: Backdrop = .stage) async -> UIImage?`
  - The async one renders with `snapshotAsync`.
  - Keep the cache key exactly as it is today.
- **`ExerciseThumbnail`:**
  - Show `cached(...)` if present, otherwise today's gradient placeholder.
  - Load in `.task(id: key)`, where the key covers the info id, size, scale and scheme, into `@State var image: UIImage?`.
  - When the image arrives, it replaces the placeholder without animation, so lists don't flicker.
- **`FinishWorkoutView.share(star:)`:** make it async. Await `ThumbnailCache.shared.image(...)` before building the card.
  Call it from the Share button with `Task { await share(star:) }`. The `TypeScale.category` swap and restore must still
  wrap only the `ImageRenderer` work, after the await, so a suspension can't leave the global changed.

### 1d. `AnatomyRenderer` (`App/Sources/Views/Exercises/MusclesWorked.swift`)

- Back it with `RenderedImageCache(name: "anatomy", costLimit: 16 * 1024 * 1024)`.
- **Bucket the size**, so GeometryReader sizes that differ by a point share an image:
  `nonisolated static func bucket(_ size: CGSize) -> CGSize`, which rounds each side **up** to a multiple of 8 points with
  a minimum of 8. Render at the bucketed size and use the bucketed size in the key. The view already shows the image
  `.resizable()`, so the slight scale is invisible.
- **API:** like 1c, `cached(...)` plus `image(...) async` rendering with `snapshotAsync`. The pose, camera and backdrop
  setup don't change.
- **`AnatomyView`:** show `cached` if present, otherwise a plain clear placeholder of the same frame. Load in
  `.task(id: key)`. Keep today's `.transition(.opacity)` and `.id(...)` behaviour when the highlight changes.

### 1e. Catalog observation churn (`App/Sources/Models/Catalog.swift`)

Mark `private var animations: [String: StickAnimation]` as `@ObservationIgnored`. Nothing else changes.

---

## 2. 3D views pause when nobody can see them move

### 2a. A testable policy (StickKit)

New file `StickKit/Sources/StickKit/RenderPolicy.swift`:

```swift
public enum RenderMode: Equatable, Sendable { case paused, onDemand, continuous }

public struct RenderPolicy: Sendable {
    /// - visible: the owner says it's on screen (`isActive`), it's in a window, and the app is active.
    /// - moving: an animation is playing (`animation != nil && playbackSpeed != 0`), or it spins (`idleSpin != 0`),
    ///   or the user touched it in the last 6 seconds (the spin eases back in over 5.5 s).
    public static func mode(visible: Bool, moving: Bool) -> RenderMode
    // !visible → .paused; visible && moving → .continuous; visible && !moving → .onDemand
    /// 30 in Low Power Mode, else 60.
    public static func framesPerSecond(lowPower: Bool) -> Int
}
```

### 2b. `StickMTKView` (`StickKit/Sources/StickKit/StickView.swift`)

- **New property:** `public var isActive: Bool = true`. Its `didSet` calls `updateRendering()`.
- **`updateRendering()`** (private), which applies `RenderPolicy.mode`:
  - `.continuous`: `enableSetNeedsDisplay = false; isPaused = false`.
  - `.onDemand`: `isPaused = true; enableSetNeedsDisplay = true; setNeedsDisplay()`, so it draws one fresh frame and then
    stops.
  - `.paused`: `isPaused = true; enableSetNeedsDisplay = true`. No draw.
  - Also sets `preferredFramesPerSecond = RenderPolicy.framesPerSecond(lowPower: ProcessInfo.processInfo.isLowPowerModeEnabled)`.
- **Call `updateRendering()`:**
  - on `didMoveToWindow()` (override)
  - in the `didSet` of `animation`, `playbackSpeed`, `idleSpin`, `isActive`, `stickScene`, `backdrop`, `highlight`,
    `camera` and `outlinePoints`. In `.onDemand` mode these must redraw the still frame.
  - on app state changes (iOS: `UIApplication.didEnterBackgroundNotification`, `willEnterForegroundNotification`,
    `didBecomeActiveNotification`, `willResignActiveNotification`), tracking `appActive` in a private Bool
  - on `NSProcessInfoPowerStateDidChange` (any platform), hopping to the main actor
  - on `layoutSubviews` (iOS) when the drawable size changes, to redraw the still frame
- **Interaction:** `noteInteraction()` also calls `updateRendering()`, so a drag on a still figure goes continuous. After
  the 6-second window, the view must return to `.onDemand` by itself:
  - In `draw(_:)`, after drawing, if the view is in `.continuous` mode only because of a recent touch and that window has
    passed, call `updateRendering()`.
  - Or schedule a one-shot `Task` that sleeps 6 s and then calls it.
  - Either way, don't leak timers.
- **Observers:** use block-based NotificationCenter observers, removed in `deinit` (or `isolated deinit` if needed).
  Don't capture `self` strongly.
- **macOS:** the app-state notifications are iOS-only; treat the app as always active on macOS. `StickPreview` must keep
  animating. With `isActive` defaulting to true it does.
- **`draw(_:)`:** the frame time `dt` is already clamped to 0.1 s, so resuming doesn't jump the animation. Keep that.

### 2c. `StickView` wrapper

Add `public var isActive: Bool = true` to both initialisers (defaulted) and set it in `update(_:)`.

### 2d. App: tell the view when it's on screen (`App/Sources/Views/Components/ExerciseVisuals.swift`)

- **`ExerciseAnimationView`:**
  - Add `@State private var onScreen = true`, set by `.onScrollVisibilityChange(threshold: 0.05) { onScreen = $0 }`.
    That modifier only fires inside scroll views, which is fine: elsewhere it stays true.
  - Add `@Environment(\.scenePhase) private var scenePhase`.
  - Pass `isActive: onScreen && scenePhase == .active` to `StickView`.
- Views in hidden tabs and cells scrolled out of a List leave the window, so 2b's `didMoveToWindow` pauses them.
- Don't change `spin`, `speed` or Reduce Motion behaviour.

---

## 3. Compute statistics once per data change, not once per redraw

### 3a. A data revision

New file `App/Sources/Models/DataRevision.swift`:

```swift
/// Counts SwiftData saves, so views can cache work and redo it only when stored data changed.
@Observable
final class DataRevision {
    static let shared = DataRevision()
    private(set) var value = 0
    /// Starts observing `ModelContext.didSave` for every context. Idempotent.
    func start()
    func bump()   // value += 1; internal, used by the observer and tests
}
```

- **Observer:** on each `ModelContext.didSave` notification, hop to the main actor and `bump()`. The notification can be
  posted from any context and thread; don't touch the context from the observer.
- **`LiftApp`:** call `DataRevision.shared.start()` in `init()`, and inject it with `.environment(DataRevision.shared)` on
  `RootView()`.

### 3b. Profile (`App/Sources/Views/Profile/ProfileView.swift`, `ProfileView` only)

- **New value type** (put it in `Stats.swift`):

  ```swift
  struct ProfileSummary: Equatable {
      var weeks: [Stats.Week]          // the 12-week chart, as today
      var streak: Int
      var longestStreak: Int           // already max(longest, streak), as the view does today
      var workoutCount: Int
      var totalVolume: Double          // kg
      var totalDuration: TimeInterval
      @MainActor init(_ workouts: [Workout], catalog: ExerciseCatalog, bodyweight: Double, now: Date = .now, calendar: Calendar = .current)
  }
  ```

  Make `Stats.Week` `Equatable` if it isn't already.
- **Computation:**
  - Compute each workout's volume **once** and reuse it for both `weeks` and `totalVolume`. Today it's computed twice.
  - Pass `calendar` through to `streak`, `longestStreak` and the week bucketing.
  - `Stats.weeks` uses `Calendar.current` internally; add a `calendar:` parameter, defaulted, if that's needed for tests.
- **View:**
  - `@State private var summary: ProfileSummary?`
  - `@State private var visible = false`, set in `.onAppear` and `.onDisappear`.
  - `.task(id: SummaryKey(revision: revision.value, count: workouts.count, bodyweight: bodyweight, visible: visible))`.
    When visible, set `summary = ProfileSummary(workouts, ...)`. When not visible, do nothing.
  - `SummaryKey` is a small private `Hashable` struct.
  - The body reads only `summary`. While it's nil on first appear, compute it synchronously once in `onAppear` before
    the task runs, so the first frame isn't empty.
  - Switching the metric must not recompute anything.

### 3c. Month and year recap (`App/Sources/Views/History/CalendarView.swift`)

- **`CalendarView`:**
  - `@State private var recaps: (current: Recap, previous: Recap)?`, or a small `Equatable` struct.
  - Compute in `.task(id: RecapKey(month:, revision:, count: workouts.count, bodyweight:))`, using the same inputs as today:
    `monthWorkouts`, the `comparisonWindow` workouts, and `history: workouts` for the current month's recap.
  - Tapping a day (`selectedDay`) is not part of the key, so it must not recompute.
- **`MonthRecapCard`:**
  - Takes `recap: Recap?` and `previous: Recap?` instead of workout arrays, plus `month` and `partial` as today.
  - It no longer builds `Recap` in its body.
  - While `recap` is nil, show the card's title with `.redacted(reason: .placeholder)` content of the same layout, or
    simply the title alone. Don't show "No workouts this month." until a computed recap says so.
- **`YearRecapView`:** the same pattern. `@State recap` and `perMonth` are computed in `.task(id: (year, revision, count,
  bodyweight))`.
- `Recap.init` itself doesn't change.

### 3d. Finish screen (`App/Sources/Views/Workout/FinishWorkoutView.swift`)

- **`Stats.swift`:**

  ```swift
  /// Finished workouts, optionally only those started on or after `since`. A count query; no workouts are loaded.
  static func finishedCount(since: Date? = nil, in context: ModelContext) -> Int
  ```

  It uses `context.fetchCount` with `#Predicate<Workout> { $0.endedAt != nil }`, or with `&& $0.startedAt >= since` when
  `since` is set. It returns 0 on error.
- **`WorkoutSummaryView`:**
  - Remove `@Query ... finished`.
  - Add `@State private var workoutNumber = 0`, set from `Stats.finishedCount(in: context)` when the view appears.
  - The headline reads `workoutNumber`.
- **`WeeklyGoalBar`:**
  - Remove its `@Query`.
  - `@Environment(\.modelContext)`, with `@State private var done = 0` set when it appears from
    `Stats.finishedCount(since: weekStart, in: context)`.
- **Records:** move the `Stats.newRecords` call from `.onAppear` to the **start** of the existing `.task`, before its sleep,
  so presenting the sheet isn't blocked. The reveal still happens after the sleep, with records already set.
- **Check:** confirm that the summary is shown after the workout is saved as finished. The count must include this workout,
  as `finished.count` does today. If the summary can appear before the save, call out where and handle it.

---

## 4. Rest timers tick once a second (`App/Sources/Views/Workout/WorkoutLog.swift`)

New pure helper, in `WorkoutSession.swift` next to `countdownRange`:

```swift
enum RestProgress {
    /// Fraction of the rest left at `date`, clamped to 0...1. `total` <= 0 counts as 1 second.
    static func fraction(end: Date, total: TimeInterval, at date: Date) -> Double
    /// The tick dates line up with whole seconds before `end`, so the bar moves when the countdown text changes.
    static func tickStart(end: Date, now: Date) -> Date   // end - ceil(end - now) seconds, or now if end <= now
}
```

- **`InlineRestBar`** and **`RestTimerBar.ring`:** replace `TimelineView(.animation(minimumInterval: 1.0 / 30))` with
  `TimelineView(.periodic(from: RestProgress.tickStart(end:now: .now), by: 1))`.
  - At a tick for `context.date`, draw the bar or ring at
    `RestProgress.fraction(end:total:at: context.date.addingTimeInterval(1))`, animated with `.linear(duration: 1)` and
    keyed on that fraction. It slides smoothly and lands as the next second starts.
  - Under Reduce Motion, use no animation; it just steps once a second.
- **`RestTimerBar`** reads `session.restRemaining`. Switch it to `RestProgress.fraction` with `session.restEnd`, if that's
  available there. Otherwise keep `restRemaining`, and say so.
- The `Text(timerInterval:)` countdowns don't change; they update themselves.
- **Accessibility:** unchanged.

---

## 5. Progress photos off the main thread (`App/Sources/Views/Profile/MeasurementsView.swift`)

New file `App/Sources/Models/PhotoProcessing.swift`, a `nonisolated enum PhotoProcessing`:

```swift
/// Downscales to at most `maxPixels` on the long side, applying the EXIF orientation, and re-encodes as JPEG.
/// Nil if the data isn't an image. Never upscales.
static func prepare(_ data: Data, maxPixels: Int = 1600, quality: CGFloat = 0.82) -> Data?
/// A decoded image no larger than `maxPixels` on its long side, ready to draw.
static func decoded(_ data: Data, maxPixels: Int) -> UIImage?
```

- **`prepare`:**
  - Use ImageIO: `CGImageSourceCreateWithData`, then `CGImageSourceCreateThumbnailAtIndex` with
    `kCGImageSourceCreateThumbnailFromImageAlways: true`, `kCGImageSourceCreateThumbnailWithTransform: true`,
    `kCGImageSourceThumbnailMaxPixelSize: min(maxPixels, longest side)` and `kCGImageSourceShouldCacheImmediately: true`.
  - Encode the JPEG with `CGImageDestination` (`UTType.jpeg`) at `quality`.
  - Never upscale.
- **`decoded`:** the same thumbnail call, wrapped in a `UIImage(cgImage:)`.
- **`importPhotos`:**
  - For each item, load the data as today.
  - Then `let jpeg = await Task.detached(priority: .userInitiated) { PhotoProcessing.prepare(data) }.value`, with
    `captureDate(data)` also off the main thread. `captureDate` must become `nonisolated`.
  - Skip items where `prepare` returns nil. Today an undecodable item is skipped, while a decodable one that fails JPEG
    encoding keeps the original data; now both are skipped.
  - Insert on the main actor.
  - Remove `downscaled(_:maxSide:)` if nothing else uses it. Check with grep.
- **`PhotoViewer` and `PhotoCompareView`:**
  - Replace `UIImage(data: photo.imageData)` in the body with a small `AsyncPhotoImage(data:maxPixels:)` view.
  - It decodes with `Task.detached { PhotoProcessing.decoded(data, maxPixels:) }` in `.task(id: photo.persistentModelID)`,
    showing a `ProgressView` until then.
  - Use 2048 px for the viewer and 1200 px for compare.
  - Read `photo.imageData` on the main actor before detaching.

---

## Tests

New `App/Tests/Batch3Tests.swift` (Swift Testing). Use the in-memory container pattern from `Batch1Tests.swift`, keeping
the container alive for the whole test. StickKit tests go in a new `StickKit/Tests/StickKitTests/RenderPolicyTests.swift`;
match the existing test target's folder name.

**StickKit**

1. **`RenderPolicy.mode`:** all four combinations of `visible` and `moving`.
2. **`RenderPolicy.framesPerSecond`:** 30 in Low Power Mode, 60 otherwise.
3. **`snapshotAsync`:** if `StickRenderer.shared` is non-nil (Metal is available on the Mac test host), it returns an
   image of the requested width and height. Its pixels equal the synchronous `snapshot` for the same scene; compare
   `CGImage` data bytes. Skip with a note when Metal is unavailable.

**App**

4. **`RenderedImageCache`:**
   - With a cost limit of about 3 images, inserting 6 large images leaves `cached` nil for at least one of the first ones.
     `NSCache` eviction isn't strictly ordered, so assert only that the total isn't kept.
   - Two concurrent `image(_:render:)` calls for one key run `render` once (count calls).
   - `removeAll()` empties it.
   - A nil render result isn't cached: a second call renders again.
5. **`AnatomyRenderer.bucket`:** (100.4, 201) becomes (104, 208), (8, 8) stays (8, 8), and (0.5, 3) becomes (8, 8).
6. **`DataRevision`:** after inserting and saving in an in-memory container, `value` increases. Allow for the main-actor
   hop: await until it changes, with a timeout of about 1 s. Use a separate `DataRevision()` instance, not `.shared`, if
   `start()` allows it.
7. **`ProfileSummary`:**
   - Build workouts across several weeks, including weight × reps and bodyweight sets.
   - `streak`, `longestStreak`, `workoutCount`, `totalVolume` and `totalDuration` match the old per-field computations
     (`Stats.streak`, `Stats.longestStreak`, the sum of `volume(catalog:bodyweight:)`, and the sum of `duration`).
   - `weeks` equals `Stats.weeks(... volume:)`.
8. **`Stats.finishedCount`:**
   - Two finished workouts this week, one finished last week and one unfinished give 3 overall and 2 since this week's
     start.
9. **`RestProgress`:**
   - `fraction` at start, middle, end and past the end gives 1, 0.5, 0 and 0.
   - A total of 0 doesn't divide by zero.
   - `tickStart` is `end - 30` for `now = end - 29.4`, and `now` when `now > end`.
10. **`PhotoProcessing`:**
    - A generated 4000 × 3000 JPEG becomes one whose long side is 1600 and which keeps the 4:3 aspect, ±1 px.
    - A 1000 × 800 image keeps its size (no upscaling).
    - Garbage data returns nil.
    - An image tagged with EXIF orientation 6 (rotated) comes out portrait.

Existing tests must keep passing. Update a call site in an existing test only if a signature you were told to change
forces it.

## Order of work

1. StickKit: `RenderPolicy`, `snapshotAsync`, `StickMTKView` and `StickView` (1a, 2a–2c), with their tests. Run
   `swift test`.
2. `RenderedImageCache`, then `ThumbnailCache`, `AnatomyRenderer`, the share card and the catalog fix (1b–1e).
3. `ExerciseAnimationView` visibility (2d).
4. `DataRevision` and its injection (3a).
5. Profile, recaps and finish screen (3b–3d).
6. Rest timers (4).
7. Photos (5).
8. App tests. Run `xcodegen`, then the full build and tests, and fix everything.

## Build and test commands

```bash
cd /Users/karan/Developer/workout-app/StickKit && swift test 2>&1 | tail -5
cd /Users/karan/Developer/workout-app/App && xcodegen && xcodebuild test -project Lift.xcodeproj -scheme Lift \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro Max' 2>&1 | tee /tmp/batch3-test.log | tail -60
grep -E "✘|error:|TEST (SUCCEEDED|FAILED)|Test run with" /tmp/batch3-test.log
grep "warning:" /tmp/batch3-test.log | grep -v -E "CoreData|appintentsmetadataprocessor" | sort -u
```

Also build the Mac tools, so StickKit changes don't break them: `cd StickKit && swift build`.

Baseline: 94 app tests in 27 suites, and 19 StickKit tests.

## Acceptance criteria

1. `swift build` and `swift test` pass in `StickKit/`, with at least 19 + 3 tests. The Lift scheme builds, the widget
   included, and `** TEST SUCCEEDED **` reports at least 94 + 7 tests.
2. No `@Model` stored property is added, removed or changed.
3. No `TimelineView(.animation` remains in `WorkoutLog.swift`.
4. `ThumbnailCache` and `AnatomyRenderer` have no `[String: UIImage]` dictionary. Both go through `RenderedImageCache`,
   and nothing in `App/` calls the synchronous `snapshot(` any more.
5. `StickMTKView` has `isActive`, overrides `didMoveToWindow`, and uses `RenderPolicy`. `ExerciseAnimationView` passes
   `isActive`.
6. `ExerciseCatalog.animations` is `@ObservationIgnored`.
7. `ProfileView.body`, `MonthRecapCard.body` and `YearRecapView.body` don't call `Stats.streak`, `Stats.longestStreak`,
   `Stats.weeks`, `Recap(` or `volume(`.
8. `FinishWorkoutView.swift` has no `@Query`.
9. `MeasurementsView.swift` has no `UIImage(data:` in a view body.
10. No new compiler warnings in touched files.
11. Only the files listed below changed.

## Files this batch may change

- `StickKit/Sources/StickKit/StickRenderer.swift`: `snapshotAsync` and the shared private helper only
- `StickKit/Sources/StickKit/StickView.swift`
- `StickKit/Sources/StickKit/RenderPolicy.swift`: **new**
- `StickKit/Tests/<existing test target folder>/RenderPolicyTests.swift`: **new**
- `App/Sources/Design/RenderedImageCache.swift`: **new**
- `App/Sources/Models/DataRevision.swift` and `App/Sources/Models/PhotoProcessing.swift`: **new**
- `App/Sources/Models/Stats.swift`: `ProfileSummary`, `finishedCount`, `Week: Equatable`, and an optional `calendar:` on
  `weeks`
- `App/Sources/Models/WorkoutSession.swift`: `RestProgress` only
- `App/Sources/Models/Catalog.swift`: `@ObservationIgnored` only
- `App/Sources/LiftApp.swift`: start and inject `DataRevision`
- `App/Sources/Views/Components/ExerciseVisuals.swift`
- `App/Sources/Views/Exercises/MusclesWorked.swift`: `AnatomyRenderer` and `AnatomyView` only
- `App/Sources/Views/Profile/ProfileView.swift`: `ProfileView` only
- `App/Sources/Views/History/CalendarView.swift`
- `App/Sources/Views/Workout/FinishWorkoutView.swift`
- `App/Sources/Views/Workout/WorkoutLog.swift`: `InlineRestBar` and `RestTimerBar` only
- `App/Sources/Views/Profile/MeasurementsView.swift`: photo import and display only
- `App/Tests/Batch3Tests.swift`: **new**

## Do not touch

- `StickKit/Sources/StickAuthoring`, the executables, `Package.swift` and the `.stk` and `athlete.body` resources
- `Exercises/`, `App/project.yml`, `App/Config/`, `App/DESIGN.md`, `App/AUDIT.md`, `README.md`, the widget targets and
  `App/Shared/`
- Batch 1 and 2 logic: the edit session, keypad, archive and lock, CSV, streak maths, widget snapshot
- git state: no commit, stash, reset, checkout or branch. The throwaway-index diff above is fine.

If anything here doesn't fit the real code (an API differs, a modifier isn't available, a test can't be written as
described), make the smallest change that meets the intent, and **list it under "Deviations"** in your report.
