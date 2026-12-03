import Foundation
import Observation
import SwiftData

/// Counts SwiftData saves, so views can cache work and redo it only when stored data changed.
@Observable
final class DataRevision {
    static let shared = DataRevision()
    private(set) var value = 0
    @ObservationIgnored private var observer: NSObjectProtocol?

    /// Starts observing `ModelContext.didSave` for every context. Idempotent.
    func start() {
        guard observer == nil else { return }
        // The notification can be posted from any context and thread, so the block only hops to the main actor.
        observer = NotificationCenter.default.addObserver(forName: ModelContext.didSave, object: nil, queue: nil) { [weak self] _ in
            Task { @MainActor [weak self] in self?.bump() }
        }
    }

    /// Used by the observer and by tests.
    func bump() {
        value += 1
    }
}
