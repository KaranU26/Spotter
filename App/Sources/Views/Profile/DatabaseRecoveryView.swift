import SwiftUI

/// Shown instead of the app when the database can't be opened. It uses nothing from the app's environment
/// (no catalog, session, model context or overlay host): none of those exist in this state.
struct DatabaseRecoveryView: View {
    @State private var failure: DatabaseFailure
    let onChange: (AppServices.State) -> Void

    @State private var retryFailed = false
    @State private var preparing = false
    @State private var shareError: String?
    @State private var confirmingFresh = false
    @State private var hasFiles = false

    init(failure: DatabaseFailure, onChange: @escaping (AppServices.State) -> Void) {
        _failure = State(initialValue: failure)
        self.onChange = onChange
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Image(systemName: "externaldrive.badge.exclamationmark")
                    .font(.system(size: 44, weight: .semibold))
                    .foregroundStyle(Theme.signalText)
                    .accessibilityHidden(true)

                Text("Spotter can't open your workouts")
                    .font(.display(26, .bold))
                    .foregroundStyle(Theme.chalk)
                    .accessibilityAddTraits(.isHeader)

                Text("Your data is still on this phone. Try again, or share the database files to keep a copy before starting fresh.")
                    .font(.system(size: TypeScale.size(16)))
                    .foregroundStyle(Theme.ash)

                DisclosureGroup("Details") {
                    Text("\(failure.summary)\n\n\(failure.details)")
                        .font(.system(size: TypeScale.size(12), design: .monospaced))
                        .foregroundStyle(Theme.ash)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.top, 8)
                }
                .foregroundStyle(Theme.chalk)
                .tint(Theme.chalk)

                VStack(spacing: 12) {
                    Button("Try again") { tryAgain() }
                        .buttonStyle(.primary)
                        .disabled(preparing)
                    if retryFailed {
                        Text("Still can't open it.")
                            .font(.system(size: TypeScale.size(14)))
                            .foregroundStyle(Theme.signalText)
                    }
                    if hasFiles {
                        Button(preparing ? "Preparing…" : "Share database files") { share() }
                            .buttonStyle(.secondary)
                            .disabled(preparing)
                        if let shareError {
                            Text("Couldn't prepare the files: \(shareError)")
                                .font(.system(size: TypeScale.size(14)))
                                .foregroundStyle(Theme.signalText)
                        }
                    }
                    Button("Start fresh…", role: .destructive) { confirmingFresh = true }
                        .buttonStyle(.secondary)
                        .disabled(preparing)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.ink)
        .onAppear { hasFiles = !DatabaseFiles.items(for: DatabaseLocation.activeStoreURL()).isEmpty }
        .alert("Start fresh?", isPresented: $confirmingFresh) {
            Button("Start fresh", role: .destructive) { startFresh() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current database stays on this phone, untouched. Spotter starts a new, empty one. You can share the old one later from Settings › Data.")
        }
    }

    private func tryAgain() {
        let state = AppServices.retry()
        if case let .failed(new) = state {
            failure = new
            retryFailed = true
            shareError = nil
            hasFiles = !DatabaseFiles.items(for: DatabaseLocation.activeStoreURL()).isEmpty
        }
        onChange(state)
    }

    private func share() {
        guard !preparing else { return }
        preparing = true
        shareError = nil
        let items = DatabaseFiles.items(for: DatabaseLocation.activeStoreURL())
        Task {
            do {
                let zip = try await Task.detached { try DatabaseFiles.archive(items) }.value
                preparing = false
                ShareSheet.present(zip)
            } catch {
                preparing = false
                shareError = error.localizedDescription
            }
        }
    }

    private func startFresh() {
        let state = AppServices.startFresh()
        if case let .failed(new) = state {
            // The new store failed to open too: show that failure, and share that store's files.
            failure = new
            retryFailed = true
            shareError = nil
            hasFiles = !DatabaseFiles.items(for: DatabaseLocation.activeStoreURL()).isEmpty
        }
        onChange(state)
    }
}
