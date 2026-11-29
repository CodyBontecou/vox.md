import SwiftUI

/// Above the path line: whether the composer starts a new note, edits the
/// open note, or appends to the preset's note (#201).
struct CaptureNoteModeLabel: View {
    let mode: CaptureNoteMode

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbolName)
                .font(.system(size: 11, weight: .semibold))
                .accessibilityHidden(true)
            Text(title)
                .font(Geist.label(.caption))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(Geist.text)
        .padding(.leading, 4)
        .frame(minHeight: 18, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityIdentifier("capture_note_mode")
    }

    private var symbolName: String {
        switch mode {
        case .newNote: "doc.badge.plus"
        case .editing: "pencil"
        case .appending: "text.append"
        }
    }

    private var title: String {
        switch mode {
        case .newNote: String(localized: "New note")
        case .editing(let note): String(localized: "Editing \(note)")
        case .appending(let note?): String(localized: "Appending to \(note)")
        case .appending(nil): String(localized: "Appending to the Route’s note")
        }
    }
}
