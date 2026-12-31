import Foundation
@preconcurrency import Photos

/// Lightweight `Identifiable` wrapper around a PhotoKit `PHAsset`.
///
/// `PHAsset` objects are immutable metadata snapshots vended by PhotoKit and are safe to pass
/// across actor boundaries. Conforming to `@unchecked Sendable` with `@preconcurrency import Photos`
/// satisfies Swift 6 strict concurrency checking across iOS 17+ SDK versions.
struct PhotoItem: Identifiable, Hashable, @unchecked Sendable {
    let id: String
    let asset: PHAsset

    var localIdentifier: String { id }

    init(asset: PHAsset) {
        self.id = asset.localIdentifier
        self.asset = asset
    }

    static func == (lhs: PhotoItem, rhs: PhotoItem) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(id)
    }
}
