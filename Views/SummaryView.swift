import SwiftUI

/// Completion screen shown when every accessible photo in the library has been reviewed.
struct SummaryView: View {
    @Bindable var store: ReviewStore
    let onShowPending: () -> Void

    private var deleteButtonTitle: String {
        let count = store.pendingCount
        return count == 1 ? "Delete 1 Photo" : "Delete \(count) Photos"
    }

    var body: some View {
        VStack(spacing: 24) {
            Image(systemName: store.pendingCount > 0 ? "trash.circle" : "checkmark.circle.fill")
                .font(.system(size: 64, weight: .light))
                .foregroundStyle(store.pendingCount > 0 ? .red : .green)

            VStack(spacing: 8) {
                Text("All Caught Up")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)

                Text("You reviewed all photos. \(store.pendingCount) marked for deletion.")
                    .font(.body)
                    .foregroundStyle(.white.opacity(0.75))
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 300)
            }

            if store.pendingCount > 0 {
                VStack(spacing: 12) {
                    Button {
                        Task {
                            await store.commitPendingDeletions()
                        }
                    } label: {
                        HStack(spacing: 8) {
                            if store.isDeleting {
                                ProgressView()
                                    .tint(.white)
                            } else {
                                Image(systemName: "trash")
                            }
                            Text(store.isDeleting ? "Deleting…" : deleteButtonTitle)
                        }
                        .font(.headline)
                        .frame(maxWidth: 260)
                        .padding(.vertical, 14)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .disabled(!store.canDelete)

                    Button("Review Pending Photos", action: onShowPending)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.white.opacity(0.8))
                        .disabled(store.isDeleting)
                }
                .padding(.top, 4)
            }
        }
        .padding(32)
    }
}
