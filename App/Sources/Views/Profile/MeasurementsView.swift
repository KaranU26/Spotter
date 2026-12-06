import Charts
import ImageIO
import PhotosUI
import SwiftData
import SwiftUI

/// Time windows for progress charts.
enum ChartRange: String, CaseIterable, Identifiable {
    case month = "1M", quarter = "3M", year = "1Y", all = "All"

    var id: String { rawValue }

    func start(from now: Date = .now) -> Date? {
        let calendar = Calendar.current
        switch self {
        case .month: return calendar.date(byAdding: .month, value: -1, to: now)
        case .quarter: return calendar.date(byAdding: .month, value: -3, to: now)
        case .year: return calendar.date(byAdding: .year, value: -1, to: now)
        case .all: return nil
        }
    }
}

extension Array where Element == BodyMeasurement {
    /// One point per calendar day (the last one logged that day), oldest first, for charts.
    func dailyLatest() -> [BodyMeasurement] {
        let calendar = Calendar.current
        let sorted = self.sorted { $0.date < $1.date }
        var result: [BodyMeasurement] = []
        for m in sorted {
            if let last = result.last, calendar.isDate(last.date, inSameDayAs: m.date) {
                result[result.count - 1] = m
            } else {
                result.append(m)
            }
        }
        return result
    }
}

/// Body weight, body fat, tape measurements and progress photos.
struct MeasurementsView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \BodyMeasurement.date) private var measurements: [BodyMeasurement]
    @Query(sort: \ProgressPhoto.date, order: .reverse) private var photos: [ProgressPhoto]
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    @State private var logging = false
    @State private var range: ChartRange = .quarter
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var viewing: ProgressPhoto?
    @State private var comparing = false

    var body: some View {
        let byKind = Dictionary(grouping: measurements, by: \.kind)
        ScrollView {
            VStack(spacing: 16) {
                weightCard(byKind[.weight] ?? [])

                Card {
                    Text("Measurements").font(.headline)
                    let tracked = MeasurementKind.allCases.filter { $0 != .weight && byKind[$0] != nil }
                    if tracked.isEmpty {
                        Text("Log body fat or tape measurements to see them here.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    ForEach(tracked) { kind in
                        NavigationLink {
                            MeasurementDetailView(kind: kind)
                        } label: {
                            MeasurementRow(kind: kind, entries: byKind[kind] ?? [])
                        }
                        .buttonStyle(.plain)
                        if kind != tracked.last { Divider() }
                    }
                }

                photosCard
            }
            .padding(16)
        }
        .background(Theme.background)
        .inkList()
        .navigationTitle("Body")
        .task { await HealthSync.shared.importBodyWeights(context: context) }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    logging = true
                } label: {
                    Label("Log", systemImage: "plus")
                }
            }
        }
        .sheet(isPresented: $logging) {
            LogMeasurementsView().overlayHost()
        }
        .fullScreenCover(item: $viewing) { photo in
            PhotoViewer(photos: photos, selection: photo).overlayHost()
        }
        .fullScreenCover(isPresented: $comparing) {
            if let first = photos.last, let latest = photos.first {
                PhotoCompareView(before: first, after: latest)
            }
        }
        .onChange(of: pickedPhotos) { _, items in
            guard !items.isEmpty else { return }
            Task { await importPhotos(items) }
        }
    }

    private func weightCard(_ entries: [BodyMeasurement]) -> some View {
        let start = range.start()
        let shown = entries.filter { start == nil || $0.date >= start! }.dailyLatest()
        return Card {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Body weight").font(.headline)
                    if let latest = entries.last {
                        Text(MeasurementKind.weight.format(latest.value, unit))
                            .font(.title2.bold().monospacedDigit())
                    }
                }
                Spacer()
                if let first = shown.first, let last = shown.last, shown.count > 1 {
                    ChangeLabel(kind: .weight, change: last.value - first.value, unit: unit)
                }
            }
            if shown.count >= 2 {
                Chart(shown) { m in
                    LineMark(x: .value("Date", m.date), y: .value(unit.rawValue, unit.fromKg(m.value)))
                        .interpolationMethod(.monotone)
                    PointMark(x: .value("Date", m.date), y: .value(unit.rawValue, unit.fromKg(m.value)))
                        .symbolSize(18)
                }
                .chartYScale(domain: .automatic(includesZero: false))
                .foregroundStyle(Theme.accent)
                .frame(height: 170)
            } else {
                Text(entries.isEmpty ? "Log your weight to start a chart." : "Log a few more weigh-ins to see a trend.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            SegmentedTabs(options: ChartRange.allCases.map { ($0, $0.rawValue) }, selection: $range, compact: true)
            if !entries.isEmpty {
                NavigationLink("All weigh-ins") { MeasurementDetailView(kind: .weight) }
                    .font(.subheadline)
            }
        }
    }

    private var photosCard: some View {
        Card {
            HStack {
                Text("Progress photos").font(.headline)
                Spacer()
                if photos.count >= 2 {
                    Button("Compare") { comparing = true }.font(.subheadline)
                }
                PhotosPicker(selection: $pickedPhotos, maxSelectionCount: 10, matching: .images) {
                    Label("Add", systemImage: "plus").font(.subheadline.weight(.semibold))
                }
            }
            if photos.isEmpty {
                Text("Add photos to see how you change over time. They stay on this phone.")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                    ForEach(photos) { photo in
                        Button {
                            viewing = photo
                        } label: {
                            PhotoThumbnail(photo: photo)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    /// Shrinks to 1600 px JPEG and dates each photo by when it was taken (from its EXIF data),
    /// falling back to now. Reading EXIF needs no photo library permission.
    private func importPhotos(_ items: [PhotosPickerItem]) async {
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self) else { continue }
            // Decoding, resizing and encoding a full-size photo stays off the main thread.
            let (jpeg, taken) = await Task.detached(priority: .userInitiated) {
                (PhotoProcessing.prepare(data), Self.captureDate(data))
            }.value
            guard let jpeg else { continue }
            context.insert(ProgressPhoto(date: taken ?? .now, imageData: jpeg))
        }
        context.saveOrLog()
        pickedPhotos = []
    }

    nonisolated static func captureDate(_ data: Data) -> Date? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, CGImageSourceGetPrimaryImageIndex(source), nil) as? [CFString: Any],
              let exif = props[kCGImagePropertyExifDictionary] as? [CFString: Any],
              let text = exif[kCGImagePropertyExifDateTimeOriginal] as? String
        else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        guard let date = formatter.date(from: text), date <= .now else { return nil }
        return date
    }
}

struct ChangeLabel: View {
    let kind: MeasurementKind
    let change: Double
    let unit: WeightUnit

    var body: some View {
        let shown = kind.display(abs(change), unit) * (change < 0 ? -1 : 1)
        let text = (shown > 0 ? "+" : shown < 0 ? "−" : "±") + abs(shown).formatted(.number.precision(.fractionLength(0...1)))
            + (kind == .bodyFat ? "%" : " \(kind.unitLabel(unit))")
        let good: Bool? = kind.lowerIsBetter.map { $0 ? change < 0 : change > 0 }
        Text(text)
            .font(.subheadline.weight(.semibold).monospacedDigit())
            .foregroundStyle(abs(change) < 0.0001 || good == nil ? .secondary : good! ? Theme.positiveText : Theme.ash)
    }
}

struct MeasurementRow: View {
    let kind: MeasurementKind
    let entries: [BodyMeasurement]
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg

    var body: some View {
        HStack {
            Label(kind.title, systemImage: kind.systemImage)
            Spacer()
            if let last = entries.last {
                if entries.count > 1, let first = entries.first {
                    ChangeLabel(kind: kind, change: last.value - first.value, unit: unit)
                }
                Text(kind.format(last.value, unit)).monospacedDigit()
            }
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .contentShape(Rectangle())
    }
}

/// One measurement over time: chart and every entry (swipe to delete).
struct MeasurementDetailView: View {
    let kind: MeasurementKind

    @Environment(\.modelContext) private var context
    @Query private var entries: [BodyMeasurement]
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @State private var range: ChartRange = .all

    init(kind: MeasurementKind) {
        self.kind = kind
        let raw = kind.rawValue
        _entries = Query(filter: #Predicate<BodyMeasurement> { $0.kindRaw == raw }, sort: \.date, order: .reverse)
    }

    var body: some View {
        let start = range.start()
        let shown = entries.filter { start == nil || $0.date >= start! }.dailyLatest()
        List {
            Section {
                if shown.count >= 2 {
                    Chart(Array(shown)) { m in
                        LineMark(x: .value("Date", m.date), y: .value(kind.unitLabel(unit), kind.display(m.value, unit)))
                            .interpolationMethod(.monotone)
                        PointMark(x: .value("Date", m.date), y: .value(kind.unitLabel(unit), kind.display(m.value, unit)))
                            .symbolSize(18)
                    }
                    .chartYScale(domain: .automatic(includesZero: false))
                    .foregroundStyle(Theme.accent)
                    .frame(height: 200)
                }
                SegmentedTabs(options: ChartRange.allCases.map { ($0, $0.rawValue) }, selection: $range, compact: true)
            }
            Section("Entries") {
                ForEach(entries) { m in
                    HStack {
                        Text(m.date.formatted(date: .abbreviated, time: .omitted))
                        Spacer()
                        Text(kind.format(m.value, unit)).monospacedDigit()
                    }
                }
                .onDelete { offsets in
                    for i in offsets {
                        let measurement = entries[i]
                        if measurement.kind == .weight, !measurement.fromHealth {
                            let syncID = measurement.healthSyncID
                            Task { await HealthSync.shared.deleteWeight(syncID: syncID) }
                        }
                        context.delete(measurement)
                    }
                    context.saveOrLog()
                    if kind == .weight { BodyWeight.sync(context) }
                }
            }
        }
        .inkList()
        .navigationTitle(kind.title)
    }
}

/// Log any subset of measurements for one date.
struct LogMeasurementsView: View {
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(WeightUnit.storageKey) private var unit: WeightUnit = .kg
    @State private var date = Date.now
    @State private var values: [MeasurementKind: Double] = [:]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DateRow(title: "Date", date: $date)
                        .listRowInsets(EdgeInsets())
                }
                Section {
                    row(.weight)
                    row(.bodyFat)
                }
                Section("Tape measurements") {
                    ForEach(MeasurementKind.allCases.filter(\.isLength)) { row($0) }
                }
            }
            .inkList()
            .navigationTitle("Log Measurements")
            .navigationBarTitleDisplayMode(.inline)
            .scrollDismissesKeyboard(.interactively)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save", action: save).bold().disabled(values.isEmpty)
                }
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("Done") { dismissKeyboard() }
                }
            }
        }
    }

    private func row(_ kind: MeasurementKind) -> some View {
        HStack {
            Text(kind.title)
            Spacer()
            NumberField(value: Binding(get: { values[kind] }, set: { values[kind] = $0 }), placeholder: "–", decimals: true)
                .frame(width: 90)
            Text(kind.unitLabel(unit)).foregroundStyle(.secondary).frame(width: 28, alignment: .leading)
        }
    }

    private func save() {
        for (kind, shown) in values where shown > 0 {
            let measurement = BodyMeasurement(date: date, kind: kind, value: kind.store(shown, unit))
            context.insert(measurement)
            Task { await HealthSync.shared.save(measurement) }
        }
        context.saveOrLog()
        BodyWeight.sync(context)
        dismiss()
    }
}

struct PhotoThumbnail: View {
    let photo: ProgressPhoto
    @State private var image: UIImage?

    var body: some View {
        Color(white: 0.15)
            .aspectRatio(3 / 4, contentMode: .fit)
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().scaledToFill()
                }
            }
            .overlay(alignment: .bottomLeading) {
                Text(photo.date.formatted(.dateTime.day().month(.abbreviated)))
                    .font(.caption2.weight(.semibold))
                    .padding(4)
                    .background(.black.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                    .padding(4)
            }
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .task(id: photo.persistentModelID) {
                let data = photo.imageData
                image = await Task.detached { UIImage(data: data)?.preparingThumbnail(of: CGSize(width: 300, height: 400)) }.value
            }
    }
}

/// A progress photo decoded off the main thread at no more than `maxPixels` on its long side.
struct AsyncPhotoImage: View {
    let photo: ProgressPhoto
    let maxPixels: Int
    private enum Phase { case loading, loaded(UIImage), failed }
    @State private var phase: Phase = .loading

    var body: some View {
        Group {
            switch phase {
            case .loading:
                ProgressView()
            case .loaded(let image):
                Image(uiImage: image).resizable().scaledToFit()
            case .failed:
                VStack(spacing: 8) {
                    Image(systemName: "photo").font(.title)
                    Text("Photo unavailable").font(.subheadline)
                }
                .foregroundStyle(.secondary)
                .accessibilityElement(children: .combine)
            }
        }
        .task(id: photo.persistentModelID) {
            phase = .loading
            let data = photo.imageData
            let pixels = maxPixels
            let image = await Task.detached(priority: .userInitiated) { PhotoProcessing.decoded(data, maxPixels: pixels) }.value
            guard !Task.isCancelled else { return }
            phase = image.map { .loaded($0) } ?? .failed
        }
    }
}

struct PhotoViewer: View {
    let photos: [ProgressPhoto]
    @State var selection: ProgressPhoto

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Environment(\.overlay) private var overlay

    /// Photos still in the store: a deleted model can be read while the sheet is dismissing.
    private var livePhotos: [ProgressPhoto] { photos.filter { !$0.isDeleted && $0.modelContext != nil } }

    private var title: String {
        selection.isDeleted || selection.modelContext == nil ? "" : selection.date.formatted(date: .abbreviated, time: .omitted)
    }

    var body: some View {
        NavigationStack {
            TabView(selection: $selection) {
                ForEach(livePhotos) { photo in
                    AsyncPhotoImage(photo: photo, maxPixels: 2048)
                        .tag(photo)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .background(Color.black)
            .inkList()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .destructiveAction) {
                    Button(role: .destructive) {
                        overlay.confirm("Delete this photo?", message: "It's removed from Spotter. Your photo library isn't touched.",
                                        confirm: "Delete photo", destructive: true) {
                            context.delete(selection)
                            context.saveOrLog()
                            dismiss()
                        }
                    } label: { Image(systemName: "trash") }
                }
            }
        }
        // The page behind the photo is black, so the bars and captions are always the dark variants.
        .environment(\.colorScheme, .dark)
    }
}

/// First and latest photo side by side.
struct PhotoCompareView: View {
    let before: ProgressPhoto
    let after: ProgressPhoto
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            HStack(spacing: 4) {
                ForEach([before, after]) { photo in
                    VStack(spacing: 8) {
                        AsyncPhotoImage(photo: photo, maxPixels: 1200)
                        Text(photo.date.formatted(date: .abbreviated, time: .omitted))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(maxHeight: .infinity)
            .background(Color.black)
            .inkList()
            .navigationTitle(Self.span(before.date, after.date))
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .environment(\.colorScheme, .dark)
    }

    static func span(_ a: Date, _ b: Date) -> String {
        let days = abs(Calendar.current.dateComponents([.day], from: a, to: b).day ?? 0)
        if days >= 60 { return "\(days / 30) months apart" }
        if days >= 14 { return "\(days / 7) weeks apart" }
        if days == 0 { return "Same day" }
        return days == 1 ? "1 day apart" : "\(days) days apart"
    }
}
