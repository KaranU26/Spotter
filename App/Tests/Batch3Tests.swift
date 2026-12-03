import Foundation
import ImageIO
import SwiftData
import Testing
import UIKit
import UniformTypeIdentifiers
@testable import Lift

@MainActor
private func makeContainer() throws -> ModelContainer {
    try ModelContainer(for: Schema(AppSchema.models), configurations: ModelConfiguration(isStoredInMemoryOnly: true))
}

private func gregorian(firstWeekday: Int = 2) -> Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.firstWeekday = firstWeekday
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

private func solidImage(_ side: Int) -> UIImage {
    let format = UIGraphicsImageRendererFormat()
    format.scale = 1
    return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
        UIColor.red.setFill()
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
    }
}

@MainActor
private final class Counter { var value = 0 }

// MARK: - RenderedImageCache

@MainActor
@Suite("Rendered image cache")
struct RenderedImageCacheTests {
    @Test func insertingPastTheLimitEvictsSomething() async {
        let sample = solidImage(256)
        let each = RenderedImageCache.cost(of: sample)
        let cache = RenderedImageCache(name: "test", costLimit: each * 3)
        let keys = (0..<6).map { "k\($0)" }
        for key in keys { _ = await cache.image(key) { solidImage(256) } }
        // NSCache doesn't evict in a strict order, so only check the whole set isn't kept.
        #expect(keys.contains { cache.cached($0) == nil })
    }

    @Test func concurrentRequestsRenderOnce() async {
        let cache = RenderedImageCache(name: "test", costLimit: 10_000_000)
        let renders = Counter()
        async let a = cache.image("same") { renders.value += 1; await Task.yield(); return solidImage(32) }
        async let b = cache.image("same") { renders.value += 1; await Task.yield(); return solidImage(32) }
        let (first, second) = await (a, b)
        #expect(renders.value == 1)
        #expect(first != nil && first === second)
    }

    @Test func removeAllEmptiesIt() async {
        let cache = RenderedImageCache(name: "test", costLimit: 10_000_000)
        _ = await cache.image("a") { solidImage(32) }
        #expect(cache.cached("a") != nil)
        cache.removeAll()
        #expect(cache.cached("a") == nil)
    }

    @Test func aNilResultIsNotCached() async {
        let cache = RenderedImageCache(name: "test", costLimit: 10_000_000)
        let renders = Counter()
        let first = await cache.image("nil") { renders.value += 1; return nil }
        let second = await cache.image("nil") { renders.value += 1; return nil }
        #expect(first == nil && second == nil)
        #expect(renders.value == 2)
        #expect(cache.cached("nil") == nil)
    }

    @Test func costIsDecodedBytes() {
        let image = solidImage(100)
        #expect(RenderedImageCache.cost(of: image) >= 100 * 100 * 4)
    }
}

// MARK: - Anatomy buckets

@MainActor
@Suite("Anatomy buckets")
struct AnatomyBucketTests {
    @Test func roundsUpToMultiplesOfEight() {
        #expect(AnatomyRenderer.bucket(CGSize(width: 100.4, height: 201)) == CGSize(width: 104, height: 208))
        #expect(AnatomyRenderer.bucket(CGSize(width: 8, height: 8)) == CGSize(width: 8, height: 8))
        #expect(AnatomyRenderer.bucket(CGSize(width: 0.5, height: 3)) == CGSize(width: 8, height: 8))
    }
}

// MARK: - DataRevision

@MainActor
@Suite("Data revision")
struct DataRevisionTests {
    @Test func savingBumpsTheValue() async throws {
        let container = try makeContainer()
        let revision = DataRevision()
        revision.start()
        revision.start()   // idempotent
        let before = revision.value
        container.mainContext.insert(Workout(name: "Saved"))
        try container.mainContext.save()
        // The notification hops to the main actor, so wait for it.
        let deadline = ContinuousClock.now + .seconds(1)
        while revision.value == before, ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(10)) }
        #expect(revision.value > before)
        withExtendedLifetime(container) {}
    }
}

// MARK: - ProfileSummary

@MainActor
@Suite("Profile summary")
struct ProfileSummaryTests {
    @Test func matchesTheOldPerFieldComputations() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = gregorian()
        let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 17, hour: 12))!
        let catalog = ExerciseCatalog()
        let bodyweight = 80.0

        var workouts: [Workout] = []
        // This week, last week, then a gap, then three weeks further back.
        for daysAgo in [0, 7, 21, 28, 35, 90] {
            let start = calendar.date(byAdding: .day, value: -daysAgo, to: now)!
            let workout = Workout(name: "W\(daysAgo)", startedAt: start)
            workout.endedAt = start.addingTimeInterval(3000 + Double(daysAgo))
            let squat = WorkoutExercise(exerciseID: "back-squat", order: 0, restSeconds: 90)
            squat.sets = [WorkoutSet(order: 0, weight: 100, reps: 5), WorkoutSet(order: 1, weight: 100 + Double(daysAgo), reps: 3)]
            let pullUp = WorkoutExercise(exerciseID: "pull-up", order: 1, restSeconds: 90)
            pullUp.sets = [WorkoutSet(order: 0, weight: nil, reps: 8)]
            workout.exercises = [squat, pullUp]
            for entry in workout.exercises { for set in entry.sets { set.completed = true } }
            context.insert(workout)
            workouts.append(workout)
        }
        try context.save()

        let summary = ProfileSummary(workouts, catalog: catalog, bodyweight: bodyweight, now: now, calendar: calendar)

        let streak = Stats.streak(workouts, now: now, calendar: calendar)
        #expect(summary.streak == streak)
        #expect(summary.longestStreak == max(Stats.longestStreak(workouts, calendar: calendar), streak))
        #expect(summary.workoutCount == workouts.count)
        let volume = workouts.reduce(0) { $0 + $1.volume(catalog, bodyweight: bodyweight) }
        #expect(abs(summary.totalVolume - volume) < 0.0001)
        #expect(summary.totalVolume > 0)
        #expect(summary.totalDuration == workouts.reduce(0) { $0 + $1.duration })
        let weeks = Stats.weeks(workouts, now: now, calendar: calendar) { $0.volume(catalog, bodyweight: bodyweight) }
        #expect(summary.weeks == weeks)
        #expect(summary.weeks.count == 12)
        withExtendedLifetime(container) {}
    }
}

extension ProfileSummaryTests {
    @Test func theReferenceDateDecidesWhichWeekIsThisWeek() throws {
        let container = try makeContainer()
        let calendar = gregorian()
        let wednesday = calendar.date(from: DateComponents(year: 2026, month: 6, day: 17, hour: 12))!
        let workout = Workout(name: "W", startedAt: wednesday)
        workout.endedAt = wednesday.addingTimeInterval(3600)
        container.mainContext.insert(workout)
        try container.mainContext.save()
        let catalog = ExerciseCatalog()

        let sameWeek = ProfileSummary([workout], catalog: catalog, bodyweight: 0, now: wednesday, calendar: calendar)
        #expect(sameWeek.weeks.last?.workouts == 1)
        #expect(sameWeek.streak == 1)

        // A week later the same workout belongs to last week, and the streak is still alive but not "this week".
        let nextWeek = calendar.date(byAdding: .day, value: 7, to: wednesday)!
        let later = ProfileSummary([workout], catalog: catalog, bodyweight: 0, now: nextWeek, calendar: calendar)
        #expect(later.weeks.last?.workouts == 0)
        #expect(later.weeks.dropLast().last?.workouts == 1)
        #expect(later != sameWeek)
        withExtendedLifetime(container) {}
    }
}

// MARK: - finishedCount

@MainActor
@Suite("Finished count")
struct FinishedCountTests {
    @Test func countsFinishedWorkoutsOverallAndSinceADate() throws {
        let container = try makeContainer()
        let context = container.mainContext
        let calendar = Calendar.current
        let weekStart = Stats.weekStart(.now, calendar: calendar)
        func workout(_ start: Date, finished: Bool) {
            let w = Workout(name: "W", startedAt: start)
            if finished { w.endedAt = start.addingTimeInterval(600) }
            context.insert(w)
        }
        workout(weekStart.addingTimeInterval(60), finished: true)
        workout(weekStart.addingTimeInterval(3600), finished: true)
        workout(weekStart.addingTimeInterval(-86_400 * 3), finished: true)
        workout(weekStart.addingTimeInterval(7200), finished: false)
        try context.save()
        #expect(Stats.finishedCount(in: context) == 3)
        #expect(Stats.finishedCount(since: weekStart, in: context) == 2)
        withExtendedLifetime(container) {}
    }
}

// MARK: - RestProgress

@Suite("Rest progress")
struct RestProgressTests {
    @Test func fractionAtKeyMoments() {
        let end = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(RestProgress.fraction(end: end, total: 60, at: end.addingTimeInterval(-60)) == 1)
        #expect(RestProgress.fraction(end: end, total: 60, at: end.addingTimeInterval(-30)) == 0.5)
        #expect(RestProgress.fraction(end: end, total: 60, at: end) == 0)
        #expect(RestProgress.fraction(end: end, total: 60, at: end.addingTimeInterval(5)) == 0)
        // Before the start it never exceeds 1.
        #expect(RestProgress.fraction(end: end, total: 60, at: end.addingTimeInterval(-90)) == 1)
    }

    @Test func zeroTotalDoesNotDivideByZero() {
        let end = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(RestProgress.fraction(end: end, total: 0, at: end.addingTimeInterval(-0.5)) == 0.5)
        #expect(RestProgress.fraction(end: end, total: -3, at: end) == 0)
    }

    @Test func tickStartLinesUpWithWholeSecondsBeforeTheEnd() {
        let end = Date(timeIntervalSinceReferenceDate: 1000)
        #expect(RestProgress.tickStart(end: end, now: end.addingTimeInterval(-29.4)) == end.addingTimeInterval(-30))
        #expect(RestProgress.tickStart(end: end, now: end.addingTimeInterval(1)) == end.addingTimeInterval(1))
        let later = end.addingTimeInterval(10)
        #expect(RestProgress.tickStart(end: end, now: later) == later)
    }
}

// MARK: - PhotoProcessing

@Suite("Photo processing")
struct PhotoProcessingTests {
    private func jpeg(width: Int, height: Int, orientation: Int? = nil) throws -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { context in
            UIColor.blue.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.yellow.setFill()
            context.fill(CGRect(x: 0, y: 0, width: width / 2, height: height / 2))
        }
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, try #require(image.cgImage), properties as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func size(of data: Data) throws -> (width: Int, height: Int) {
        let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
        let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        return (try #require(props[kCGImagePropertyPixelWidth] as? Int), try #require(props[kCGImagePropertyPixelHeight] as? Int))
    }

    @Test func largePhotoIsScaledToTheLongSide() throws {
        let out = try #require(PhotoProcessing.prepare(try jpeg(width: 4000, height: 3000)))
        let (w, h) = try size(of: out)
        #expect(abs(w - 1600) <= 1)
        #expect(abs(h - 1200) <= 1)
    }

    @Test func smallPhotoIsNotUpscaled() throws {
        let out = try #require(PhotoProcessing.prepare(try jpeg(width: 1000, height: 800)))
        let (w, h) = try size(of: out)
        #expect(abs(w - 1000) <= 1)
        #expect(abs(h - 800) <= 1)
    }

    @Test func garbageIsRejected() {
        #expect(PhotoProcessing.prepare(Data("not an image".utf8)) == nil)
        #expect(PhotoProcessing.decoded(Data(), maxPixels: 100) == nil)
    }

    @Test func exifOrientationIsApplied() throws {
        let out = try #require(PhotoProcessing.prepare(try jpeg(width: 400, height: 300, orientation: 6)))
        let (w, h) = try size(of: out)
        #expect(h > w)
        #expect(abs(w - 300) <= 1 && abs(h - 400) <= 1)
    }

    @Test func multiImageFileUsesItsPrimaryImage() throws {
        // A two-image TIFF. ImageIO can't write a HEIF whose primary image isn't first, so this checks the
        // primary-index path on a multi-image source (its primary index is 0), not a non-zero one.
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.tiff.identifier as CFString, 2, nil))
        for side in [600, 200] {
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { c in
                UIColor.green.setFill()
                c.fill(CGRect(x: 0, y: 0, width: side, height: side))
            }
            CGImageDestinationAddImage(destination, try #require(image.cgImage), nil)
        }
        #expect(CGImageDestinationFinalize(destination))
        let source = try #require(CGImageSourceCreateWithData(output as Data as CFData, nil))
        #expect(CGImageSourceGetCount(source) == 2)
        let out = try #require(PhotoProcessing.prepare(output as Data, maxPixels: 300))
        let (w, h) = try size(of: out)
        #expect(abs(w - 300) <= 1 && abs(h - 300) <= 1)
    }

    @Test func decodedRespectsTheLimit() throws {
        let image = try #require(PhotoProcessing.decoded(try jpeg(width: 4000, height: 3000), maxPixels: 1200))
        #expect(abs(image.size.width - 1200) <= 1)
        #expect(abs(image.size.height - 900) <= 1)
    }
}
