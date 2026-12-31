import Photos
import SwiftUI
import UIKit

/// Single photo card in the swipe deck with asynchronous opportunistic PhotoKit image loading,
/// `PHImageRequestID` cancellation, and proportional `DELETE` / `KEEP` overlays.
struct PhotoCardView: View {
    let item: PhotoItem
    let service: PhotoLibraryService
    let dragTranslationWidth: CGFloat
    var swipeThreshold: CGFloat = 100

    @Environment(\.displayScale) private var displayScale

    @State private var image: UIImage?
    @State private var loadedAssetID: String?
    @State private var activeRequestID: PHImageRequestID = PHInvalidImageRequestID
    @State private var didFailToLoad: Bool = false

    private var deleteProgress: CGFloat {
        guard dragTranslationWidth < 0 else { return 0 }
        return min(1, abs(dragTranslationWidth) / swipeThreshold)
    }

    private var keepProgress: CGFloat {
        guard dragTranslationWidth > 0 else { return 0 }
        return min(1, dragTranslationWidth / swipeThreshold)
    }

    var body: some View {
        GeometryReader { proxy in
            let cardSize = proxy.size
            let pixelTargetSize = CGSize(
                width: max(1, cardSize.width * displayScale),
                height: max(1, cardSize.height * displayScale)
            )

            ZStack {
                Color(white: 0.08)

                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: cardSize.width, height: cardSize.height)
                } else if didFailToLoad {
                    VStack(spacing: 10) {
                        Image(systemName: "photo")
                            .font(.system(size: 40, weight: .light))
                            .foregroundStyle(.white.opacity(0.45))
                        Text("Unable to load photo")
                            .font(.subheadline)
                            .foregroundStyle(.white.opacity(0.55))
                    }
                } else {
                    ProgressView()
                        .tint(.white.opacity(0.75))
                        .scaleEffect(1.1)
                }

                // Red DELETE overlay when dragging left
                if deleteProgress > 0.02 {
                    Color.red.opacity(0.18 * deleteProgress)
                        .allowsHitTesting(false)

                    stampBadge(title: "DELETE", color: .red, systemImage: "trash.fill")
                        .rotationEffect(.degrees(12))
                        .opacity(deleteProgress)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(24)
                        .allowsHitTesting(false)
                }

                // Green KEEP overlay when dragging right
                if keepProgress > 0.02 {
                    Color.green.opacity(0.18 * keepProgress)
                        .allowsHitTesting(false)

                    stampBadge(title: "KEEP", color: .green, systemImage: "checkmark.circle.fill")
                        .rotationEffect(.degrees(-12))
                        .opacity(keepProgress)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .padding(24)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: cardSize.width, height: cardSize.height)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(.white.opacity(0.08), lineWidth: 1)
            )
            .shadow(color: .black.opacity(0.45), radius: 18, x: 0, y: 10)
            .onAppear {
                loadImage(targetSize: pixelTargetSize)
            }
            .onChange(of: item.id) { _, _ in
                loadImage(targetSize: pixelTargetSize)
            }
            .onDisappear {
                cancelActiveRequest()
            }
        }
    }

    private func stampBadge(title: String, color: Color, systemImage: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: systemImage)
                .font(.headline.weight(.bold))
            Text(title)
                .font(.title2.weight(.heavy))
                .tracking(1.5)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(color, lineWidth: 3)
        )
    }

    private func loadImage(targetSize: CGSize) {
        cancelActiveRequest()

        let requestedID = item.id
        if loadedAssetID != requestedID {
            image = nil
            didFailToLoad = false
            loadedAssetID = requestedID
        }

        activeRequestID = service.requestImage(
            for: item.asset,
            targetSize: targetSize,
            contentMode: .aspectFit
        ) { loadedImage, isDegraded in
            // Guard against a callback queued just before cancelImageRequest took effect.
            guard self.loadedAssetID == requestedID else { return }

            if let loadedImage {
                self.image = loadedImage
                self.didFailToLoad = false
            } else if !isDegraded {
                self.didFailToLoad = true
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
