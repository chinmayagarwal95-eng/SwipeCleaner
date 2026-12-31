import Foundation
import Observation
@preconcurrency import Photos

enum SwipeDecision: String, Sendable {
    case delete
    case keep
}

struct ReviewAction: Identifiable, Sendable {
    let id = UUID()
    let localIdentifier: String
    let decision: SwipeDecision
    let previousIndex: Int
}

@MainActor
@Observable
final class ReviewStore {
    // MARK: - Observable State

    var authorizationStatus: PHAuthorizationStatus
    private(set) var assets: PHFetchResult<PHAsset>?
    private(set) var pendingDeletion: Set<String>
    private(set) var kept: Set<String>
    private(set) var currentIndex: Int = 0
    private(set) var undoStack: [ReviewAction] = []

    var isDeleting: Bool = false
    var isLoading: Bool = false
    var toastMessage: String?
    var errorMessage: String?

    // MARK: - Dependencies & Persistence

    let service: PhotoLibraryService
    private let userDefaults: UserDefaults
    private var changeObserver: LibraryChangeObserver?
    private var toastTask: Task<Void, Never>?

    private enum DefaultsKey {
        static let pendingDeletion = "SwipeCleaner.pendingDeletion"
        static let kept = "SwipeCleaner.kept"
    }

    init(
        service: PhotoLibraryService = PhotoLibraryService(),
        userDefaults: UserDefaults = .standard
    ) {
        self.service = service
        self.userDefaults = userDefaults
        self.authorizationStatus = service.authorizationStatus()

        let savedPending = userDefaults.stringArray(forKey: DefaultsKey.pendingDeletion) ?? []
        let savedKept = userDefaults.stringArray(forKey: DefaultsKey.kept) ?? []
        self.pendingDeletion = Set(savedPending)
        self.kept = Set(savedKept)
    }

    // MARK: - Computed Properties

    var totalCount: Int {
        assets?.count ?? 0
    }

    var reviewedCount: Int {
        min(pendingDeletion.count + kept.count, totalCount)
    }

    var pendingCount: Int {
        pendingDeletion.count
    }

    var isAuthorized: Bool {
        authorizationStatus == .authorized || authorizationStatus == .limited
    }

    var isLimitedAccess: Bool {
        authorizationStatus == .limited
    }

    var isDeniedOrRestricted: Bool {
        authorizationStatus == .denied || authorizationStatus == .restricted
    }

    var isEmptyLibrary: Bool {
        isAuthorized && !isLoading && totalCount == 0
    }

    var isFinished: Bool {
        isAuthorized && !isLoading && totalCount > 0 && currentIndex >= totalCount
    }

    var canUndo: Bool {
        !undoStack.isEmpty && !isDeleting
    }

    var canDelete: Bool {
        !pendingDeletion.isEmpty && !isDeleting
    }

    /// Returns up to `limit` unreviewed cards starting at `currentIndex` for the stacked deck UI.
    /// Lazily reads only those few `PHAsset`s from `PHFetchResult` to stay fast on 10k+ libraries.
    func visibleCards(limit: Int = 3) -> [PhotoItem] {
        guard let assets, currentIndex < assets.count else { return [] }

        let reviewed = pendingDeletion.union(kept)
        var items: [PhotoItem] = []
        items.reserveCapacity(limit)

        var idx = max(0, currentIndex)
        let count = assets.count
        while idx < count && items.count < limit {
            let asset = assets.object(at: idx)
            if !reviewed.contains(asset.localIdentifier) {
                items.append(PhotoItem(asset: asset))
            }
            idx += 1
        }
        return items
    }

    /// Resolves currently staged-for-deletion assets sorted newest-first for `RecentlyRemovedView`.
    func pendingDeletionItems() -> [PhotoItem] {
        guard !pendingDeletion.isEmpty else { return [] }
        let fetched = service.fetchAssets(withLocalIdentifiers: Array(pendingDeletion))
            .filter { $0.mediaType == .image }
            .sorted { lhs, rhs in
                (lhs.creationDate ?? .distantPast) > (rhs.creationDate ?? .distantPast)
            }
        return fetched.map(PhotoItem.init(asset:))
    }

    // MARK: - Lifecycle & Authorization

    func requestAccessAndLoad() async {
        let current = service.authorizationStatus()
        authorizationStatus = current

        if current == .notDetermined {
            let granted = await service.requestAuthorization()
            authorizationStatus = granted
        }

        if isAuthorized {
            registerObserverIfNeeded()
            reloadLibrary()
        }
    }

    func refreshAuthorizationAndReload() {
        let current = service.authorizationStatus()
        authorizationStatus = current

        if isAuthorized {
            registerObserverIfNeeded()
            reloadLibrary()
        } else {
            assets = nil
            currentIndex = 0
        }
    }

    func presentLimitedLibraryPicker() -> Bool {
        service.presentLimitedLibraryPicker()
    }

    /// Fetches the current library snapshot lazily, prunes stale persisted `localIdentifier`s,
    /// and positions `currentIndex` at the first unreviewed photo.
    func reloadLibrary() {
        guard isAuthorized else { return }

        isLoading = true
        let fetchResult = service.fetchAllImageAssets()
        assets = fetchResult

        pruneStaleIdentifiers()
        currentIndex = firstUnreviewedIndex(in: fetchResult, startingAt: 0)
        isLoading = false
    }

    // MARK: - Swiping & Undo

    func recordSwipe(_ decision: SwipeDecision, for item: PhotoItem) {
        guard !isDeleting, let assets else { return }

        let id = item.localIdentifier
        let previousIndex = currentIndex

        switch decision {
        case .delete:
            kept.remove(id)
            pendingDeletion.insert(id)
        case .keep:
            pendingDeletion.remove(id)
            kept.insert(id)
        }

        undoStack.append(
            ReviewAction(
                localIdentifier: id,
                decision: decision,
                previousIndex: previousIndex
            )
        )
        persistSets()

        currentIndex = firstUnreviewedIndex(in: assets, startingAt: currentIndex + 1)
    }

    func undoLastDecision() {
        guard !isDeleting, let last = undoStack.popLast(), let assets else { return }

        switch last.decision {
        case .delete:
            pendingDeletion.remove(last.localIdentifier)
        case .keep:
            kept.remove(last.localIdentifier)
        }
        persistSets()

        if let restoredIndex = index(of: last.localIdentifier, in: assets, hint: last.previousIndex) {
            currentIndex = restoredIndex
        } else {
            currentIndex = firstUnreviewedIndex(in: assets, startingAt: 0)
        }
    }

    /// Moves a staged photo out of `pendingDeletion` and into `kept` so it stays cleanly
    /// accounted for instead of being orphaned behind `currentIndex`.
    func restoreFromPending(_ localIdentifier: String) {
        guard !isDeleting else { return }
        guard pendingDeletion.remove(localIdentifier) != nil else { return }

        kept.insert(localIdentifier)
        undoStack.removeAll { $0.localIdentifier == localIdentifier }
        persistSets()

        if let assets {
            currentIndex = firstUnreviewedIndex(in: assets, startingAt: currentIndex)
        }
    }

    // MARK: - Batch Deletion

    /// Commits all staged `pendingDeletion` photos in a single `PHAssetChangeRequest` batch
    /// so iOS presents exactly one system confirmation sheet.
    func commitPendingDeletions() async {
        guard !isDeleting, !pendingDeletion.isEmpty else { return }

        isDeleting = true
        defer { isDeleting = false }

        let idsToDelete = Array(pendingDeletion)
        let assetsToDelete = service.fetchAssets(withLocalIdentifiers: idsToDelete)
            .filter { $0.mediaType == .image }

        do {
            if !assetsToDelete.isEmpty {
                try await service.deleteAssets(assetsToDelete)
            }

            let deletedCount = assetsToDelete.count
            pendingDeletion.removeAll()
            undoStack.removeAll()
            persistSets()

            let updatedFetch = service.fetchAllImageAssets()
            assets = updatedFetch
            pruneStaleIdentifiers()
            currentIndex = firstUnreviewedIndex(in: updatedFetch, startingAt: 0)

            if deletedCount > 0 {
                let noun = deletedCount == 1 ? "photo" : "photos"
                showToast("Moved \(deletedCount) \(noun) to Recently Deleted")
            } else {
                showToast("No remaining photos to delete")
            }
        } catch {
            // Leave pendingDeletion and undoStack intact on cancellation or error.
            guard !PhotoLibraryService.isUserCancelled(error) else { return }
            errorMessage = "Could not delete photos. Nothing was removed.\n\(error.localizedDescription)"
        }
    }

    // MARK: - Toast

    func showToast(_ message: String) {
        toastTask?.cancel()
        toastMessage = message
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled else { return }
            self?.toastMessage = nil
        }
    }

    // MARK: - Private Helpers

    private func registerObserverIfNeeded() {
        guard changeObserver == nil else { return }
        changeObserver = LibraryChangeObserver { [weak self] in
            guard let self, !self.isDeleting else { return }
            self.reloadLibrary()
        }
    }

    private func persistSets() {
        userDefaults.set(Array(pendingDeletion), forKey: DefaultsKey.pendingDeletion)
        userDefaults.set(Array(kept), forKey: DefaultsKey.kept)
    }

    /// Drops any persisted `localIdentifier`s that no longer exist (or are no longer accessible
    /// under limited library permission) without scanning the entire library.
    private func pruneStaleIdentifiers() {
        let allPersisted = pendingDeletion.union(kept)
        guard !allPersisted.isEmpty else { return }

        let existingIDs = Set(
            service.fetchAssets(withLocalIdentifiers: Array(allPersisted))
                .filter { $0.mediaType == .image }
                .map(\.localIdentifier)
        )

        let prunedPending = pendingDeletion.intersection(existingIDs)
        let prunedKept = kept.intersection(existingIDs)

        if prunedPending != pendingDeletion || prunedKept != kept {
            pendingDeletion = prunedPending
            kept = prunedKept
            persistSets()
        }
    }

    private func firstUnreviewedIndex(in fetchResult: PHFetchResult<PHAsset>, startingAt start: Int) -> Int {
        let count = fetchResult.count
        let clampedStart = max(0, start)
        guard clampedStart < count else { return count }

        let reviewed = pendingDeletion.union(kept)
        guard !reviewed.isEmpty else { return clampedStart }

        for idx in clampedStart..<count {
            let id = fetchResult.object(at: idx).localIdentifier
            if !reviewed.contains(id) {
                return idx
            }
        }
        return count
    }

    private func index(of localIdentifier: String, in fetchResult: PHFetchResult<PHAsset>, hint: Int) -> Int? {
        if hint >= 0, hint < fetchResult.count,
           fetchResult.object(at: hint).localIdentifier == localIdentifier {
            return hint
        }

        for idx in 0..<fetchResult.count {
            if fetchResult.object(at: idx).localIdentifier == localIdentifier {
                return idx
            }
        }
        return nil
    }
}

/// Bridges `PHPhotoLibraryChangeObserver` callbacks to `@MainActor` safely under Swift 6.
/// Unregisters automatically in `deinit` so `ReviewStore` needs no `nonisolated` cleanup hacks.
private final class LibraryChangeObserver: NSObject, PHPhotoLibraryChangeObserver, @unchecked Sendable {
    private let onChange: @MainActor @Sendable () -> Void

    init(onChange: @escaping @MainActor @Sendable () -> Void) {
        self.onChange = onChange
        super.init()
        PHPhotoLibrary.shared().register(self)
    }

    deinit {
        PHPhotoLibrary.shared().unregisterChangeObserver(self)
    }

    nonisolated func photoLibraryDidChange(_ changeInstance: PHChange) {
        Task { @MainActor [onChange] in
            onChange()
        }
    }
}
