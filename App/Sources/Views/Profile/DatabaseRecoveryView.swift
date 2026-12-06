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
    @State private var freshError: String?
    @State private var movingData = false
    @State private var hasFiles = false

    init(failure: DatabaseFailure, onChange: @escaping (AppServices.State) -> Void) {
        _failure = State(initialValue: failure)
        self.onChange = onChange
    }

    private var busy: Bool { preparing || movingData }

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
                        .disabled(busy)
                    if retryFailed {
                        Text("Still can't open it.")
                            .font(.system(size: TypeScale.size(14)))
                            .foregroundStyle(Theme.signalText)
                    }
                    if hasFiles {
                        Button(preparing ? "Preparing…" : "Share database files") { share() }
                            .buttonStyle(.secondary)
                            .disabled(busy)
                        if let shareError {
                            Text("Couldn't prepare the files: \(shareError)")
                                .font(.system(size: TypeScale.size(14)))
                                .foregroundStyle(Theme.signalText)
                        }
                    }
                    Button("Start fresh…", role: .destructive) { confirmingFresh = true }
                        .buttonStyle(.secondary)
                        .disabled(busy)
                    if movingData {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text("Moving your data…")
                                .font(.system(size: TypeScale.size(14)))
                                .foregroundStyle(Theme.ash)
                        }
                    }
                    if let freshError {
                        Text("Couldn't start fresh: \(freshError)")
                            .font(.system(size: TypeScale.size(14)))
                            .foregroundStyle(Theme.signalText)
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Theme.ink)
        .onAppear { hasFiles = !DatabaseFiles.items(for: Database.defaultStoreURL).isEmpty }
        .alert("Start fresh?", isPresented: $confirmingFresh) {
            Button("Start fresh", role: .destructive) { startFresh() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your current database is moved to a backup folder inside Spotter, not deleted. You'll start with no workouts. You can share the backup later from Settings › Data.")
        }
    }

    private func tryAgain() {
        let state = AppServices.retry()
        if case let .failed(new) = state {
            failure = new
            retryFailed = true
        }
        onChange(state)
    }

    private func share() {
        guard !preparing else { return }
        preparing = true
        shareError = nil
        let items = DatabaseFiles.items(for: Database.defaultStoreURL)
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
        guard !busy else { return }
        freshError = nil
        movingData = true
        Task {
            defer { movingData = false }
            do {
                onChange(try await AppServices.startFresh())
            } catch {
                freshError = error.localizedDescription
            }
        }
    }
}
