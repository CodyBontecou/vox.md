import SwiftUI

/// Shown once when launch or Restore Purchases unlocks Vox.md Unlimited for
/// someone who bought the app while it was a paid download (#283).
///
/// It sits over the app root rather than inside the paywall: the paywall
/// closes (or the access gate is replaced) the moment access unlocks, and a
/// banner under a closing sheet still shows, where an alert might not.
struct EarlySupporterUnlockBanner: View {
    var dismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "heart.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Geist.success)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("Thanks for being an early supporter")
                    .font(Geist.label(.subheadline))
                    .foregroundStyle(Geist.text)
                Text("You bought Vox.md before it was free to download, so Vox.md Unlimited is unlocked.")
                    .font(Geist.caption(.footnote))
                    .foregroundStyle(Geist.muted)
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            Button("Dismiss", systemImage: "xmark", action: dismiss)
                .labelStyle(.iconOnly)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Geist.muted)
                .frame(width: 32, height: 32)
                .contentShape(Rectangle())
                .buttonStyle(.plain)
                .accessibilityIdentifier("earlySupporter.dismiss")
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 12)
        .background(Geist.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Geist.border, lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("earlySupporter.banner")
    }
}

extension View {
    /// Overlays `EarlySupporterUnlockBanner` while `isPresented`. It stays until
    /// dismissed: a sheet such as What's New can cover it at launch.
    func earlySupporterUnlockBanner(isPresented: Binding<Bool>) -> some View {
        overlay(alignment: .top) {
            if isPresented.wrappedValue {
                EarlySupporterUnlockBanner { isPresented.wrappedValue = false }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .frame(maxWidth: 560)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: isPresented.wrappedValue)
    }
}
