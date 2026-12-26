import StoreKit
import SwiftUI

/// Lifetime owners should never keep paying for a subscription (#519). Apple
/// does not let an app cancel one, so this opens Apple's cancel flow right after
/// a Lifetime purchase or Restore, and shows a one-time notice on launch when a
/// subscription will still renew.
private struct LifetimeCancelPrompt: ViewModifier {
    @Bindable var storeManager: StoreManager
    @State private var showsCancelSheet = false
    @State private var cancelSheetWasRequested = false

    private func presentCancelSheet() {
        cancelSheetWasRequested = true
        #if DEBUG
        // e2e: the store fixture has no Apple Account, so Apple's sheet would stay up (or close
        // at once) and hide the app from the test. The marker above records the request instead.
        if storeManager.usesDebugFixture { return }
        #endif
        showsCancelSheet = true
    }

    func body(content: Content) -> some View {
        content
            .manageSubscriptionsSheet(isPresented: $showsCancelSheet)
            .overlay(alignment: .topLeading) {
                // Apple's sheet is system UI outside the app's accessibility tree (and closes at
                // once on a simulator without an account), so this marker stays once the cancel
                // flow was requested, for the e2e tests.
                if cancelSheetWasRequested {
                    Color.clear.frame(width: 1, height: 1)
                        .accessibilityElement()
                        .accessibilityLabel("Cancel subscription requested")
                        .accessibilityIdentifier("lifetimeCancel.sheetRequested")
                }
            }
            .onChange(of: storeManager.requestsSubscriptionCancelFlow) { _, requested in
                guard requested else { return }
                storeManager.requestsSubscriptionCancelFlow = false
                presentCancelSheet()
            }
            .onChange(of: showsCancelSheet) { _, isPresented in
                if isPresented { cancelSheetWasRequested = true }
            }
            .onChange(of: showsCancelSheet) { _, isPresented in
                // Re-read the entitlements: the person may have just cancelled.
                if !isPresented { Task { await storeManager.syncCurrentEntitlements() } }
            }
            .alert(
                "Your subscription is still renewing",
                isPresented: $storeManager.showsLifetimeCancelNotice
            ) {
                Button("Cancel subscription") {
                    storeManager.dismissLifetimeCancelNotice()
                    presentCancelSheet()
                }
                Button("Not now", role: .cancel) { storeManager.dismissLifetimeCancelNotice() }
            } message: {
                Text("You own Lifetime, so your access is active either way. Cancel your subscription so you aren't charged for it again.")
            }
    }
}

extension View {
    func lifetimeCancelPrompt(storeManager: StoreManager) -> some View {
        modifier(LifetimeCancelPrompt(storeManager: storeManager))
    }
}
