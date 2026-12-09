import Foundation
import Observation
import SwiftUI
import Testing
@testable import Lift

// Fixes from the swiftui-pro review (docs/reviews/2026-12-06-swiftui-pro.md).

private final class ValueBox { var value: Double? }
/// Set from `withObservationTracking`'s Sendable onChange, which runs synchronously inside the change.
nonisolated private final class Flag: @unchecked Sendable { var fired = false }

@MainActor
@Suite("Keypad observation")
struct KeypadObservationTests {
    private func field(_ id: String, title: String = "Set 1", box: ValueBox) -> KeypadController.Field {
        KeypadController.Field(id: id, position: { [0, 0, 0] }, scrollID: id, title: title, unit: "kg", decimals: true, step: 2.5,
                               value: Binding(get: { box.value }, set: { box.value = $0 }), placeholder: { nil },
                               complete: nil, isCompleted: { false }, isAlive: { true })
    }

    /// Runs `change` and reports whether anything read in `read` was invalidated.
    private func invalidates(_ read: @escaping () -> Void, _ change: () -> Void) -> Bool {
        let flag = Flag()
        withObservationTracking(read) { flag.fired = true }
        change()
        return flag.fired
    }

    @Test func reRegisteringTheActiveFieldDoesntRedrawRows() {
        let pad = KeypadController(decimalSeparator: ".")
        let box = ValueBox()
        pad.focus(field("a", box: box))
        let redrew = invalidates({ _ = pad.activeID; _ = pad.isOpen; _ = pad.activeScrollID; _ = pad.active }) {
            pad.register(field("a", box: box))
        }
        #expect(!redrew)
        #expect(pad.current?.id == AnyHashable("a"))
    }

    @Test func typingDoesntTouchRowState() {
        let pad = KeypadController(decimalSeparator: ".")
        let box = ValueBox()
        pad.focus(field("a", box: box))
        let redrew = invalidates({ _ = pad.activeID; _ = pad.isOpen }) { pad.key("5") }
        #expect(!redrew)
        #expect(box.value == 5)
    }

    @Test func aNewTitleUpdatesTheHeader() {
        let pad = KeypadController(decimalSeparator: ".")
        let box = ValueBox()
        pad.focus(field("a", box: box))
        pad.register(field("a", title: "Set 2", box: box))
        #expect(pad.active?.title == "Set 2")
    }

    @Test func focusMovesAndCloseClears() {
        let pad = KeypadController(decimalSeparator: ".")
        let box = ValueBox()
        pad.focus(field("a", box: box))
        #expect(pad.isOpen && pad.activeID == AnyHashable("a") && pad.activeScrollID == AnyHashable("a"))
        pad.focus(field("b", box: box))
        #expect(pad.activeID == AnyHashable("b"))
        pad.close()
        #expect(!pad.isOpen && pad.activeID == nil && pad.active == nil && pad.current == nil)
    }
}

@MainActor
@Suite("Share file name")
struct ShareFileNameTests {
    @Test(arguments: [
        ("Push", "Push.png"),
        ("Push / Pull", "Push - Pull.png"),
        ("A:B", "A-B.png"),
        ("   ", "Workout.png"),
        ("Legs 🦵", "Legs 🦵.png"),
    ])
    func names(_ name: String, _ expected: String) {
        #expect(WorkoutSummaryView.shareFileName(name) == expected)
    }
}
