import Foundation

/// Decides when the required plans replace the app once the free notes are
/// used. Mirrors Android's `showsFreeNotesGate`: only an empty Capture screen
/// is replaced, never a note someone is still writing.
struct FreeNotesGate: Equatable {
    var hasUnlocked = false
    var hasAccessEnded = false
    var introductionCompleted = true
    var hasFreeNotesRemaining = true
    /// A Live Note is open.
    var liveNoteIsOpen = false
    /// A first save is running (the receipt is published before the note is bound).
    var firstSaveInFlight = false
    /// A recording is running, or its transcript is still on its way into the note.
    var recordingOrTranscriptPending = false
    /// A photo, scan, file picker or permission dialog will report back to the note.
    var attachmentFlowOpen = false
    /// The composer holds a draft that was started while a free note was left.
    var draftStartedWithFreeNote = false

    var holdsOpenNote: Bool {
        liveNoteIsOpen || firstSaveInFlight || recordingOrTranscriptPending
            || attachmentFlowOpen || draftStartedWithFreeNote
    }

    /// The gate would show if nothing held it open.
    var wouldGate: Bool {
        !hasUnlocked && !hasAccessEnded && (!introductionCompleted || !hasFreeNotesRemaining)
    }

    var showsGate: Bool {
        guard wouldGate else { return false }
        // Unfinished onboarding always shows the plans, as before.
        if !introductionCompleted { return true }
        return !holdsOpenNote
    }

    /// Unfinished onboarding replaces the app, exactly as before.
    var replacesApp: Bool { wouldGate && !introductionCompleted }

    /// Onboarding is done and no free note is left: the plans are a layer over
    /// Capture, once no note is being written.
    var coversCapture: Bool { showsGate && introductionCompleted }

    /// Relaunch: neutral content until the composer has restored an open note,
    /// only where the gate would otherwise replace Capture.
    func showsNeutralWhileRestoring(restoreFinished: Bool) -> Bool {
        !restoreFinished && introductionCompleted && wouldGate
    }
}

/// When the one-time plans offer may appear: a quiet moment on Capture.
struct FreeNoteOfferRules: Equatable {
    var keyboardUp = false
    var hasText = false
    var recording = false
    var transcribing = false
    var saving = false
    var sheetOpen = false

    var isQuiet: Bool {
        !(keyboardUp && hasText) && !recording && !transcribing && !saving && !sheetOpen
    }
}

extension FreeNoteOfferRules {
    /// The offer is presented only when it is pending, not yet shown and the
    /// moment is quiet. The caller marks it shown when it presents.
    func shouldPresent(pending: Bool, alreadyShown: Bool) -> Bool {
        pending && !alreadyShown && isQuiet
    }
}
