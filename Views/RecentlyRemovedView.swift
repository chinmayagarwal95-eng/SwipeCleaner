import Photos
import SwiftUI
import UIKit

/// In-app staging sheet listing photos currently marked for deletion (`pendingDeletion`).
///
/// Important: This is an **in-app staging list only**. PhotoKit does not expose the
/// system "Recently Deleted" album. Tapping **Restore** removes a photo from
/// `pendingDeletion` and moves it into `kept` so it remains cleanly accounted for.
struct RecentlyRemovedView: View {
    @Bindable var store: ReviewStore
    @Environment(\.dismiss) private var dismiss

    @State private var stagedItems: [PhotoItem] = []

    private let columns = [
        GridItem(.adaptive(minimum: 110, maximum: 160), spacing: 12)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        stagingDisclaimer

                        if stagedItems.isEmpty {
                            emptyState
                        } else {
                            LazyVGrid(columns: columns, spacing: 14) {
                                ForEach(stagedItems) { item in
                                    StagedPhotoCell(
                                        item: item,
                                        service: store.service,
                                        isDisabled: store.isDeleting
                                    ) {
                                        withAnimation(.easeInOut(duration: 0.2)) {
                                            store.restoreFromPending(item.localIdentifier)
                                        }
                                    }
                                }
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("Pending Deletion")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
            .toolbarBackground(Color(white: 0.08), for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
        .preferredColorScheme(.dark)
        .onAppear {
            refreshItems()
        }
        .onChange(of: store.pendingDeletion) { _, _ in
            refreshItems()
        }
    }

    private var stagingDisclaimer: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(.white.opacity(0.7))
                .padding(.top, 1)

            Text("This is an in-app staging list only. PhotoKit does not expose the system \"Recently Deleted\" album. Restoring a photo moves it to your kept list.")
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.7))
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.green.opacity(0.8))

            Text("No photos pending deletion")
                .font(.headline)
                .foregroundStyle(.white.opacity(0.85))

            Text("Swipe left on a photo to stage it here before confirming deletion.")
                .font(.subheadline)
                .foregroundStyle(.white.opacity(0.55))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 64)
    }

    private func refreshItems() {
        stagedItems = store.pendingDeletionItems()
    }
}

private struct StagedPhotoCell: View {
    let item: PhotoItem
    let service: PhotoLibraryService
    let isDisabled: Bool
    let onRestore: () -> Void

    @Environment(\.displayScale) private var displayScale

    @State private var thumbnail: UIImage?
    @State private var loadedAssetID: String?
    @State private var activeRequestID: PHImageRequestID = PHInvalidImageRequestID

    private let thumbnailSide: CGFloat = 120

    var body: some View {
        VStack(spacing: 8) {
            Color(white: 0.14)
                .aspectRatio(1, contentMode: .fit)
                .overlay {
                    if let thumbnail {
                        Image(uiImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        ProgressView()
                            .tint(.white.opacity(0.6))
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(.white.opacity(0.1), lineWidth: 1)
                )

            Button(action: onRestore) {
                Text("Restore")
                    .font(.caption.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
            }
            .buttonStyle(.bordered)
            .tint(.green)
            .disabled(isDisabled)
        }
        .onAppear {
            loadThumbnail()
        }
        .onChange(of: item.id) { _, _ in
            loadThumbnail()
        }
        .onDisappear {
            cancelActiveRequest()
        }
    }

    private func loadThumbnail() {
        cancelActiveRequest()

        let requestedID = item.id
        if loadedAssetID != requestedID {
            thumbnail = nil
            loadedAssetID = requestedID
        }

        let targetSize = CGSize(
            width: thumbnailSide * displayScale,
            height: thumbnailSide * displayScale
        )

        activeRequestID = service.requestImage(
            for: item.asset,
            targetSize: targetSize,
            contentMode: .aspectFill
        ) { image, isDegraded in
            guard self.loadedAssetID == requestedID else { return }
            if let image {
                self.thumbnail = image
            }
            if !isDegraded {
                self.activeRequestID = PHInvalidImageRequestID
            }
        }
    }

    private func cancelActiveRequest() {
        if activeRequestID != PHInvalidImageRequestID {
            service.cancelImageRequest(activeRequestID)
            activeRequestID = PHInvalidImageRequestID
        }
    }
}
