# Swipe Cleaner

A zero-dependency **Swift 6 + SwiftUI** iOS 17+ app for cleaning up your photo library one photo at a time with a Tinder-style card stack.

- **Swipe left** → stage photo for deletion
- **Swipe right** → keep photo
- **Delete N Photos** → moves all staged photos to the system **Recently Deleted** album in a single `PHAssetChangeRequest` batch (one system confirmation dialog)

No network calls, no analytics, no login, and no third-party dependencies.

---

## Project Structure

```text
SwipeCleaner/
├── SwipeCleanerApp.swift
├── Models/
│   ├── PhotoItem.swift             // Identifiable, Hashable, @unchecked Sendable wrapper around PHAsset
│   └── ReviewStore.swift           // @MainActor @Observable state, persistence, undo, batch delete
├── Services/
│   └── PhotoLibraryService.swift   // Authorization, lazy PHFetchResult fetch, batch delete, image loading
├── Views/
│   ├── CardStackView.swift         // 3-card stack, top-card DragGesture, bars, banner, toast & alerts
│   ├── PhotoCardView.swift         // Single card, DELETE/KEEP overlays, cancellable async image loader
│   ├── SummaryView.swift           // Completion screen + direct delete trigger
│   ├── RecentlyRemovedView.swift   // In-app staging thumbnail grid + Restore action
│   └── PermissionView.swift        // Denied/restricted screen + Settings deeplink
├── Info.plist                      // Standalone plist with NSPhotoLibraryUsageDescription
└── README.md
```

---

## Running in Xcode (macOS)

1. Open **Xcode 16+** and create a new **iOS → App** project:
   - **Product Name:** `SwipeCleaner`
   - **Interface:** SwiftUI
   - **Language:** Swift
   - **Minimum Deployments:** iOS 17.0
   - **Swift Language Version:** Swift 6 (strict concurrency enabled)
2. Remove the generated `ContentView.swift` (and template `SwipeCleanerApp.swift`).
3. Drag the files/folders inside `SwipeCleaner/` into your Xcode project target.
4. **Configure Photo Library Permission** (choose **one**):
   - **Option A (Xcode Build Settings — recommended for modern templates):** Leave the target's generated Info.plist enabled, delete the standalone `Info.plist` from the target membership (avoid duplicate-plist build conflicts), and set:
     - `INFOPLIST_KEY_NSPhotoLibraryUsageDescription` = `"Swipe Cleaner needs access to your photos so you can review and delete them."`
   - **Option B (Standalone `Info.plist`):** Point **Target → Build Settings → Packaging → Info.plist File** to `SwipeCleaner/Info.plist` (which already contains `NSPhotoLibraryUsageDescription`) and ensure **Generate Info.plist File** is set to `No`.
5. Build and run on an iOS 17+ Simulator or physical iPhone.

---

## Architecture & Key Design Decisions

- **Swift 6 Strict Concurrency:**
  - `ReviewStore` is `@MainActor @Observable`.
  - `PhotoItem` and `PhotoLibraryService` use `@preconcurrency import Photos` and `@unchecked Sendable` cleanly for immutable `PHAsset` snapshots and `PHImageManager.default()`.
  - `PhotoLibraryService.deleteAssets(_:)` captures only `localIdentifier` `[String]` values (`Sendable`) inside `performChanges`, then refetches inside the closure before calling `PHAssetChangeRequest.deleteAssets(_:)`.
  - `PhotoLibraryService.requestImage(...)` extracts `isCancelled` / `isDegraded` booleans synchronously inside the PhotoKit callback before hopping to `@MainActor` (avoiding non-`Sendable` `[AnyHashable: Any]` crossings).
  - `LibraryChangeObserver` (private to `ReviewStore.swift`) bridges `PHPhotoLibraryChangeObserver` callbacks to `@MainActor` and unregisters itself inside its own `deinit`, avoiding `nonisolated` `deinit` friction on `@MainActor` `ReviewStore`.
- **Large Libraries (10k+ Photos):**
  - Assets are held lazily inside `PHFetchResult<PHAsset>` sorted by `creationDate` descending.
  - Only the top 3 unreviewed cards are instantiated via `visibleCards(limit: 3)` at any time.
  - Stale-ID pruning on relaunch queries PhotoKit strictly for persisted IDs (`pendingDeletion ∪ kept`) instead of scanning the entire library.
  - Images load opportunistically at card pixel dimensions (`cardSize * displayScale`, `.aspectFit`, `isNetworkAccessAllowed = true`), and active `PHImageRequestID`s are cancelled on `onDisappear` and card change.
- **Persistence:**
  - `pendingDeletion` and `kept` `localIdentifier` sets persist to `UserDefaults` and are pruned silently on relaunch.
  - `currentIndex` always jumps to the first unreviewed photo.
- **In-App Staging List (`RecentlyRemovedView`):**
  - PhotoKit does **not** expose the system "Recently Deleted" album. `RecentlyRemovedView` displays an **in-app staging list** of left-swiped photos not yet committed.
  - Tapping **Restore** moves a photo from `pendingDeletion` into `kept` so it stays cleanly accounted for rather than being orphaned behind `currentIndex`.
- **Single-Dialog Batch Deletion:**
  - Tapping **Delete N Photos** calls `PHPhotoLibrary.shared().performChanges` directly with no redundant SwiftUI pre-confirmation alert.
  - All gestures and action buttons are disabled while `isDeleting == true`.
  - On success: `pendingDeletion` and `undoStack` clear, the library refreshes, `currentIndex` recomputes safely to the next unreviewed photo (or `SummaryView`), and a brief toast appears.
  - On user cancellation (`PHPhotosError.Code.userCancelled`): ignored silently with staged state preserved.
  - On error: staged state and undo stack remain intact and an alert displays the error.

---

## Manual Verification Checklist

- [ ] **First launch (`.notDetermined`):** System permission sheet appears with the configured description.
- [ ] **Full access (`.authorized`):** Newest photo sits on top; next 2 cards sit behind at `0.95` and `0.90` scale.
- [ ] **Limited access (`.limited`):** Non-blocking yellow banner appears with **Manage** opening the system picker (falling back to Settings if no presenter is available); newly selected photos appear automatically.
- [ ] **Denied / Restricted:** `PermissionView` renders with an **Open Settings** button; granting access in Settings and returning refreshes the app automatically.
- [ ] **Swiping:** Dragging left/right shows proportional red **DELETE** / green **KEEP** overlays and rotates `translation.width / 20°`; short drags spring back; fast swiping never flashes stale images.
- [ ] **Undo & Restore:** **Undo** restores the last swiped card; **Restore** inside the staging sheet moves the photo to `kept` and updates the pending badge.
- [ ] **Batch Delete:** Tapping **Delete N Photos** displays exactly one iOS confirmation dialog; cancelling leaves pending/undo intact; confirming removes the photos, clears pending/undo, keeps position at the next unreviewed photo, and displays a toast.
- [ ] **Empty & Finished states:** Empty library shows `"No photos found."`; finishing all photos shows `SummaryView` with `"You reviewed all photos. N marked for deletion."`.
- [ ] **App relaunch:** Persisted `pendingDeletion`/`kept` sets resume at the first unreviewed photo; externally deleted IDs drop silently.
