import Foundation
@preconcurrency import Photos
import PhotosUI
import UIKit

/// Encapsulates all PhotoKit interactions: authorization, lazy asset fetching,
/// single-batch deletion, opportunistic image loading, and request cancellation.
///
/// Kept stateless apart from the shared `PHImageManager` reference so it is safe
/// to use across Swift 6 strict concurrency boundaries.
final class PhotoLibraryService: @unchecked Sendable {
    private let imageManager: PHImageManager

    init(imageManager: PHImageManager = .default()) {
        self.imageManager = imageManager
    }

    // MARK: - Authorization

    func authorizationStatus() -> PHAuthorizationStatus {
        PHPhotoLibrary.authorizationStatus(for: .readWrite)
    }

    func requestAuthorization() async -> PHAuthorizationStatus {
        await PHPhotoLibrary.requestAuthorization(for: .readWrite)
    }

    /// Presents Apple's system limited-library picker from the topmost active view controller.
    /// Returns `false` if no presenter could be located so the caller can fall back to Settings.
    @MainActor
    func presentLimitedLibraryPicker() -> Bool {
        let scenes = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }

        let activeScene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first

        guard var presenter = activeScene?.windows
            .first(where: \.isKeyWindow)?.rootViewController
            ?? activeScene?.windows.first?.rootViewController
        else {
            return false
        }

        while let presented = presenter.presentedViewController {
            presenter = presented
        }

        PHPhotoLibrary.shared().presentLimitedLibraryPicker(from: presenter)
        return true
    }

    // MARK: - Fetching

    /// Returns a lazy `PHFetchResult<PHAsset>` of all images sorted newest-first (`creationDate` descending).
    /// Using `PHFetchResult` keeps memory usage low even for libraries with 10,000+ photos.
    func fetchAllImageAssets() -> PHFetchResult<PHAsset> {
        let options = PHFetchOptions()
        options.sortDescriptors = [
            NSSortDescriptor(key: "creationDate", ascending: false)
        ]
        return PHAsset.fetchAssets(with: .image, options: options)
    }

    /// Fetches currently existing image assets matching the supplied `localIdentifier`s.
    func fetchAssets(withLocalIdentifiers identifiers: [String]) -> [PHAsset] {
        guard !identifiers.isEmpty else { return [] }
        let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
        var assets: [PHAsset] = []
        assets.reserveCapacity(fetchResult.count)
        fetchResult.enumerateObjects { asset, _, _ in
            assets.append(asset)
        }
        return assets
    }

    // MARK: - Batch Deletion

    /// Deletes all specified assets in a single `PHAssetChangeRequest` batch so iOS
    /// presents exactly one system confirmation dialog and moves them to Recently Deleted.
    ///
    /// Captures only `localIdentifier` strings (strictly `Sendable`) inside the `performChanges`
    /// closure to remain warning-free under Swift 6 strict concurrency checking.
    func deleteAssets(_ assets: [PHAsset]) async throws {
        let identifiers = assets.map(\.localIdentifier)
        guard !identifiers.isEmpty else { return }

        try await PHPhotoLibrary.shared().performChanges {
            let fetchResult = PHAsset.fetchAssets(withLocalIdentifiers: identifiers, options: nil)
            guard fetchResult.count > 0 else { return }

            var assetsToDelete: [PHAsset] = []
            assetsToDelete.reserveCapacity(fetchResult.count)
            fetchResult.enumerateObjects { asset, _, _ in
                assetsToDelete.append(asset)
            }
            PHAssetChangeRequest.deleteAssets(assetsToDelete as NSArray)
        }
    }

    static func isUserCancelled(_ error: Error) -> Bool {
        if let phError = error as? PHPhotosError {
            return phError.code == .userCancelled
        }
        let nsError = error as NSError
        return nsError.domain == PHPhotosErrorDomain
            && nsError.code == PHPhotosError.Code.userCancelled.rawValue
    }

    // MARK: - Image Loading

    /// Requests an image opportunistically and returns the active `PHImageRequestID` so the
    /// caller can cancel it when the card disappears or changes.
    ///
    /// Because `deliveryMode` is `.opportunistic`, `completion` may be invoked more than once
    /// (first with a degraded preview, then with the target-sized image).
    @discardableResult
    func requestImage(
        for asset: PHAsset,
        targetSize: CGSize,
        contentMode: PHImageContentMode = .aspectFit,
        completion: @escaping @MainActor @Sendable (UIImage?, Bool) -> Void
    ) -> PHImageRequestID {
        let options = PHImageRequestOptions()
        options.deliveryMode = .opportunistic
        options.resizeMode = .fast
        options.isNetworkAccessAllowed = true
        options.isSynchronous = false

        return imageManager.requestImage(
            for: asset,
            targetSize: targetSize,
            contentMode: contentMode,
            options: options
        ) { image, info in
            let isCancelled = (info?[PHImageCancelledKey] as? Bool) ?? false
            let isDegraded = (info?[PHImageResultIsDegradedKey] as? Bool) ?? false
            guard !isCancelled else { return }

            Task { @MainActor in
                completion(image, isDegraded)
            }
        }
    }

    func cancelImageRequest(_ requestID: PHImageRequestID) {
        guard requestID != PHInvalidImageRequestID else { return }
        imageManager.cancelImageRequest(requestID)
    }
}
