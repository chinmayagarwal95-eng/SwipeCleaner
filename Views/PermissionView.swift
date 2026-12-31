import Photos
import SwiftUI
import UIKit

/// Shown when photo library access is `.denied` or `.restricted`.
struct PermissionView: View {
    let status: PHAuthorizationStatus
    @Environment(\.openURL) private var openURL

    private var isRestricted: Bool {
        status == .restricted
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            VStack(spacing: 24) {
                Image(systemName: isRestricted ? "lock.rectangle.on.rectangle" : "photo.on.rectangle.angled")
                    .font(.system(size: 56, weight: .light))
                    .foregroundStyle(.white.opacity(0.85))
                    .padding(.bottom, 4)

                VStack(spacing: 10) {
                    Text(isRestricted ? "Photo Access Restricted" : "Photo Access Needed")
                        .font(.title2.weight(.semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)

                    Text(explanationText)
                        .font(.body)
                        .foregroundStyle(.white.opacity(0.7))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 320)
                }

                Button {
                    if let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        openURL(settingsURL)
                    }
                } label: {
                    Label("Open Settings", systemImage: "gear")
                        .font(.headline)
                        .frame(maxWidth: 240)
                        .padding(.vertical, 14)
                }
                .buttonStyle(.borderedProminent)
                .tint(.white)
                .foregroundStyle(.black)
                .padding(.top, 8)
            }
            .padding(32)
        }
    }

    private var explanationText: String {
        if isRestricted {
            return "Access to your photo library is restricted on this device. Check Screen Time or device management settings if you want to allow Swipe Cleaner to review and delete photos."
        } else {
            return "Swipe Cleaner needs access to your photos so you can review and delete them. You can grant full or limited access in Settings."
        }
    }
}

#Preview {
    PermissionView(status: .denied)
}
