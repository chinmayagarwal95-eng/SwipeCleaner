import SwiftUI
import UIKit

/// Main photo-review screen containing the limited-access banner, top progress/pending bar,
/// 3-card depth stack with top-card-only `DragGesture`, bottom Undo/Delete bar, toast, and alerts.
struct CardStackView: View {
    @Bindable var store: ReviewStore
    @Environment(\.openURL) private var openURL

    @State private var dragOffset: CGSize = .zero
    @State private var isAnimatingSwipe: Bool = false
    @State private var showingRecentlyRemoved: Bool = false

    private let swipeThreshold: CGFloat = 100

    private var dragProgress: CGFloat {
        min(1, abs(dragOffset.width) / 160)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 12) {
                if store.isLimitedAccess {
                    limitedAccessBanner
                }

                topBar

                mainContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)

                bottomBar
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 16)

            if let toast = store.toastMessage {
                toastOverlay(message: toast)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(100)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: store.toastMessage)
        .sheet(isPresented: $showingRecentlyRemoved) {
            RecentlyRemovedView(store: store)
        }
        .alert(
            "Deletion Failed",
            isPresented: Binding(
                get: { store.errorMessage != nil },
                set: { if !$0 { store.errorMessage = nil } }
            )
        ) {
            Button("OK", role: .cancel) {
                store.errorMessage = nil
            }
        } message: {
            Text(store.errorMessage ?? "")
        }
    }

    // MARK: - Limited Access Banner

    private var limitedAccessBanner: some View {
        HStack(spacing: 12) {
            Image(systemName: "photo.badge.exclamationmark")
                .foregroundStyle(.yellow)

            Text("Only selected photos are shown.")
                .font(.footnote.weight(.medium))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(2)

            Spacer(minLength: 4)

            Button("Manage") {
                if !store.presentLimitedLibraryPicker(),
                   let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                    openURL(settingsURL)
                }
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(.yellow)
            .disabled(store.isDeleting)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color(white: 0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack {
            Text("\(store.reviewedCount) / \(store.totalCount)")
                .font(.headline.monospacedDigit())
                .foregroundStyle(.white.opacity(0.9))

            Spacer()

            Button {
                showingRecentlyRemoved = true
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "trash.fill")
                        .font(.caption.weight(.semibold))
                    Text("\(store.pendingCount) pending")
                        .font(.subheadline.weight(.semibold).monospacedDigit())
                }
                .foregroundStyle(store.pendingCount > 0 ? .red : .white.opacity(0.65))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(
                    (store.pendingCount > 0 ? Color.red.opacity(0.18) : Color(white: 0.16)),
                    in: Capsule()
                )
            }
            .disabled(store.isDeleting)
            .accessibilityLabel("\(store.pendingCount) photos pending deletion. Open staging list.")
        }
        .padding(.horizontal, 4)
    }

    // MARK: - Main Content

    @ViewBuilder
    private var mainContent: some View {
        if store.isLoading && store.totalCount == 0 {
            ProgressView("Loading photos…")
                .tint(.white)
                .foregroundStyle(.white.opacity(0.8))
        } else if store.isEmptyLibrary {
            emptyLibraryView
        } else if store.isFinished {
            SummaryView(
                store: store,
                onShowPending: { showingRecentlyRemoved = true }
            )
        } else {
            cardDeck
        }
    }

    private var emptyLibraryView: some View {
        VStack(spacing: 14) {
            Image(systemName: "photo.stack")
                .font(.system(size: 52, weight: .light))
                .foregroundStyle(.white.opacity(0.45))

            Text("No photos found.")
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white.opacity(0.85))

            if store.isLimitedAccess {
                Text("Tap Manage above to select photos to review.")
                    .font(.subheadline)
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
            }
        }
        .padding(32)
    }

    // MARK: - 3-Card Depth Stack

    private var cardDeck: some View {
        let cards = store.visibleCards(limit: 3)

        return GeometryReader { proxy in
            let offscreenDistance = max(proxy.size.width * 1.4, 520)

            ZStack {
                ForEach(Array(cards.enumerated()).reversed(), id: \.element.id) { index, item in
                    let isTopCard = (index == 0)
                    let baseScale: CGFloat = index == 0 ? 1.0 : (index == 1 ? 0.95 : 0.90)
                    let promotedScale: CGFloat = isTopCard
                        ? 1.0
                        : min(1.0, baseScale + 0.05 * dragProgress)
                    let baseYOffset: CGFloat = CGFloat(index) * 14
                    let promotedYOffset: CGFloat = isTopCard
                        ? 0
                        : max(0, baseYOffset - 14 * dragProgress)

                    PhotoCardView(
                        item: item,
                        service: store.service,
                        dragTranslationWidth: isTopCard ? dragOffset.width : 0,
                        swipeThreshold: swipeThreshold
                    )
                    .scaleEffect(promotedScale)
                    .offset(
                        x: isTopCard ? dragOffset.width : 0,
                        y: isTopCard ? dragOffset.height : promotedYOffset
                    )
                    .rotationEffect(.degrees(isTopCard ? Double(dragOffset.width / 20) : 0))
                    .zIndex(Double(cards.count - index))
                    .allowsHitTesting(isTopCard && !store.isDeleting && !isAnimatingSwipe)
                    .gesture(
                        swipeGesture(for: item, offscreenDistance: offscreenDistance),
                        including: (isTopCard && !store.isDeleting && !isAnimatingSwipe) ? .all : .none
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.bottom, 20)
        }
    }

    private func swipeGesture(for item: PhotoItem, offscreenDistance: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 5)
            .onChanged { value in
                guard !store.isDeleting, !isAnimatingSwipe else { return }
                dragOffset = value.translation
            }
            .onEnded { value in
                guard !store.isDeleting, !isAnimatingSwipe else { return }
                let width = value.translation.width

                if width < -swipeThreshold {
                    completeSwipe(.delete, for: item, offscreenDistance: offscreenDistance)
                } else if width > swipeThreshold {
                    completeSwipe(.keep, for: item, offscreenDistance: offscreenDistance)
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.72)) {
                        dragOffset = .zero
                    }
                }
            }
    }

    private func completeSwipe(_ decision: SwipeDecision, for item: PhotoItem, offscreenDistance: CGFloat) {
        isAnimatingSwipe = true
        let targetX = decision == .delete ? -offscreenDistance : offscreenDistance

        withAnimation(.easeIn(duration: 0.2), completionCriteria: .logicallyComplete) {
            dragOffset = CGSize(width: targetX, height: dragOffset.height * 0.35)
        } completion: {
            store.recordSwipe(decision, for: item)
            dragOffset = .zero
            isAnimatingSwipe = false
        }
    }

    // MARK: - Bottom Bar

    private var deleteButtonTitle: String {
        let count = store.pendingCount
        return count == 1 ? "Delete 1 Photo" : "Delete \(count) Photos"
    }

    private var bottomBar: some View {
        HStack(spacing: 12) {
            Button {
                store.undoLastDecision()
            } label: {
                Label("Undo", systemImage: "arrow.uturn.backward")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 14)
            }
            .buttonStyle(.bordered)
            .tint(.white)
            .disabled(!store.canUndo || isAnimatingSwipe)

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
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
            }
            .buttonStyle(.borderedProminent)
            .tint(.red)
            .disabled(!store.canDelete || isAnimatingSwipe)
        }
    }

    // MARK: - Toast Overlay

    private func toastOverlay(message: String) -> some View {
        VStack {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(message)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial, in: Capsule())
            .environment(\.colorScheme, .dark)
            .shadow(color: .black.opacity(0.35), radius: 10, x: 0, y: 4)
            .padding(.top, 56)

            Spacer()
        }
        .allowsHitTesting(false)
    }
}
