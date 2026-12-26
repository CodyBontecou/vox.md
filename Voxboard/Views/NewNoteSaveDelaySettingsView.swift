import SwiftUI
import VoxboardShared

extension NewNoteSaveDelay {
    var displayName: String {
        guard let duration else { return String(localized: "Automatic") }
        return duration.formatted(.units(allowed: [.seconds], width: .wide))
    }

    /// The Settings row under Autosave.
    var settingsSummary: String {
        self == .automatic
            ? String(localized: "Automatic · after a short pause")
            : String(localized: "\(displayName) without typing")
    }
}

/// Settings → Autosave → Save new notes after (#605): how long Autosave waits
/// before it first writes a new note to the vault.
struct NewNoteSaveDelaySettingsView: View {
    @AppStorage(CapturePreferenceKeys.newNoteSaveDelay) private var selection = NewNoteSaveDelay.automatic

    var body: some View {
        Form {
            Section {
                ForEach(NewNoteSaveDelay.allCases) { delay in
                    Button {
                        selection = delay
                    } label: {
                        row(delay)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("new_note_save_delay_\(delay.rawValue)")
                    .accessibilityAddTraits(selection == delay ? .isSelected : [])
                }
            } footer: {
                Text("Vox.md waits this long after you stop typing, then writes a new note to your vault. Leaving the app saves it right away, except on Routes that add your location: those save when you come back. Once a note is open, edits save as you type.")
            }
            .listRowBackground(Geist.card)
        }
        .scrollContentBackground(.hidden)
        .background(Geist.bg.ignoresSafeArea())
        .navigationTitle("Save new notes after")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func row(_ delay: NewNoteSaveDelay) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(delay.displayName)
                        .font(Geist.label(.body))
                        .foregroundStyle(Geist.text)
                    if delay == .automatic {
                        Text("1.5 to 4 s")
                            .font(Geist.mono(size: 11, relativeTo: .caption))
                            .foregroundStyle(Geist.muted)
                    }
                }
                if delay == .automatic {
                    Text("Saves after a short pause, longer on Routes that use Apple Intelligence. Default.")
                        .font(Geist.caption())
                        .foregroundStyle(Geist.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            if selection == delay {
                Image(systemName: "checkmark")
                    .foregroundStyle(Geist.accentText)
                    .accessibilityHidden(true)
            }
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
