import Photos
import SwiftUI

@main
struct SwipeCleanerApp: App {
    @State private var store = ReviewStore()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            rootContent
                .preferredColorScheme(.dark)
                .task {
                    await store.requestAccessAndLoad()
                }
                .onChange(of: scenePhase) { _, newPhase in
                    // Re-check authorization and reload when returning from Settings,
                    // without interfering with the initial prompt or an in-flight delete.
                    if newPhase == .active,
                       store.authorizationStatus != .notDetermined,
                       !store.isDeleting {
                        store.refreshAuthorizationAndReload()
                    }
                }
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        if store.isAuthorized {
            CardStackView(store: store)
        } else if store.isDeniedOrRestricted {
            PermissionView(status: store.authorizationStatus)
        } else {
            ZStack {
                Color.black.ignoresSafeArea()
                ProgressView("Requesting Photo Access…")
                    .tint(.white)
                    .foregroundStyle(.white.opacity(0.8))
            }
        }
    }
}
