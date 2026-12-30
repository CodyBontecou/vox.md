import SwiftUI

/// Welcome's one-row note about anonymous setup counts
/// (docs/analytics/app-milestones.md): a muted notice in opt-out regions, or the
/// question with inline No thanks / Allow in opt-in regions. Nothing otherwise.
/// Used by the first-run introduction on iPhone/iPad and Mac.
struct AppMilestonesConsentRow: View {
    @ObservedObject var recorder: AppMilestoneRecorder
    /// Called after Allow, so the page on screen can be counted.
    var onAllow: () -> Void = {}

    var body: some View {
        switch recorder.welcomePresentation {
        case .none:
            EmptyView()
        case .notice:
            Text("Anonymous setup counts help improve Vox.md. Turn off in Settings.")
                .font(Geist.caption())
                .foregroundStyle(Thoughtful.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("onboarding.analytics.notice")
        case .prompt:
            // One compact row so the page keeps its resting layout: the question
            // (two lines at most) with two small inline text buttons beside it.
            HStack(alignment: .center, spacing: 12) {
                Text("Share anonymous setup counts to help improve Vox.md?")
                    .font(Geist.caption())
                    .foregroundStyle(Thoughtful.secondary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("onboarding.analytics.prompt")
                consentButton(String(localized: "No thanks"), id: "onboarding.analytics.decline", emphasized: false) {
                    recorder.decline()
                }
                consentButton(String(localized: "Allow"), id: "onboarding.analytics.allow", emphasized: true) {
                    recorder.allow()
                    onAllow()
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
        }
    }

    /// A small inline text button (Welcome is always dark, hence the welcome accent). The visible row stays caption-height; the hit
    /// area extends past it so the target is still about 44 pt tall.
    private func consentButton(_ title: String, id: String, emphasized: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .font(emphasized ? Geist.label(.caption) : Geist.caption())
                .foregroundStyle(emphasized ? Thoughtful.welcomeAccent : Thoughtful.secondary)
                .lineLimit(1)
                .fixedSize()
                .padding(.vertical, 6)
                .contentShape(Rectangle().inset(by: -10))
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(id)
    }
}
