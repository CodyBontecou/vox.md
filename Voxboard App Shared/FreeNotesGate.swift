import Foundation
import Observation
import VoxboardShared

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

/// Every input the required plans and the one-time offer depend on. Views only
/// feed these; `FreeNotesCoordinator` decides.
struct FreeNotesInputs: Equatable {
    // Access and onboarding.
    var hasUnlocked = false
    var hasAccessEnded = false
    var introductionCompleted = true
    var hasFreeNotesRemaining = true
    /// A free note was used (the offer follows the first one).
    var eligibleForFreeNotes = true
    // The open note.
    var liveNoteOpen = false
    var firstSaveInFlight = false
    var recordingOrTranscriptPending = false
    var draftStartedWithFreeNote = false
    var initialLoadFinished = false
    var attachmentFlowOpen = false
    // The quiet moment.
    var keyboardVisible = false
    var hasText = false
    var recording = false
    var transcribing = false
    var saving = false
    var releaseNotesOpen = false
    var otherSheetOpen = false
}

extension FreeNotesInputs {
    /// The app-owned inputs, read from the usage tracker and the composer.
    @MainActor
    static func app(
        usage: UsageTracker, introductionCompleted: Bool, model: QuickCaptureViewModel,
        draftStartedWithFreeNote: Bool = false, releaseNotesOpen: Bool = false
    ) -> FreeNotesInputs {
        var inputs = FreeNotesInputs()
        inputs.hasUnlocked = usage.hasUnlocked
        inputs.hasAccessEnded = usage.hasAccessEnded
        inputs.introductionCompleted = introductionCompleted
        inputs.hasFreeNotesRemaining = usage.hasFreeNotesRemaining
        inputs.eligibleForFreeNotes = usage.isEligibleForFreeNotes
        inputs.liveNoteOpen = model.liveNote != nil
        inputs.firstSaveInFlight = model.isSubmitting || model.isAutoFirstSaveInFlight
        inputs.recordingOrTranscriptPending = model.isRecordingIntoComposer || model.hasLiveRecordedTranscriptPreview
        inputs.draftStartedWithFreeNote = draftStartedWithFreeNote
        inputs.initialLoadFinished = model.initialLoadFinished
        inputs.hasText = model.hasDurableCaptureContent
        inputs.recording = model.isRecordingIntoComposer
        inputs.transcribing = model.hasLiveRecordedTranscriptPreview
        inputs.saving = model.isSubmitting || model.isAutoFirstSaveInFlight
        inputs.releaseNotesOpen = releaseNotesOpen
        return inputs
    }

    /// Fields the app root owns (access, onboarding, the composer's state).
    mutating func applyApp(_ o: FreeNotesInputs) {
        hasUnlocked = o.hasUnlocked; hasAccessEnded = o.hasAccessEnded
        introductionCompleted = o.introductionCompleted
        hasFreeNotesRemaining = o.hasFreeNotesRemaining; eligibleForFreeNotes = o.eligibleForFreeNotes
        liveNoteOpen = o.liveNoteOpen; firstSaveInFlight = o.firstSaveInFlight
        recordingOrTranscriptPending = o.recordingOrTranscriptPending
        draftStartedWithFreeNote = o.draftStartedWithFreeNote
        initialLoadFinished = o.initialLoadFinished
        hasText = o.hasText; recording = o.recording; transcribing = o.transcribing; saving = o.saving
        releaseNotesOpen = o.releaseNotesOpen
    }

    /// Fields only the Capture view knows (keyboard, sheets, pickers).
    mutating func applyView(_ o: FreeNotesInputs) {
        keyboardVisible = o.keyboardVisible
        attachmentFlowOpen = o.attachmentFlowOpen
        otherSheetOpen = o.otherSheetOpen
    }
}

/// One place for the gate and offer decisions, driven by app-hosted tests.
@MainActor
@Observable
final class FreeNotesCoordinator {
    private(set) var inputs = FreeNotesInputs()
    /// The one-time offer follows a saved free note and waits here.
    private(set) var offerPending = false
    private(set) var offerShown: Bool
    /// Called when the offer is presented; the view opens the plans.
    @ObservationIgnored var presentOffer: () -> Void = {}
    @ObservationIgnored private let markShown: (Bool) -> Void
    @ObservationIgnored private let offerDelay: Duration
    @ObservationIgnored private var offerTask: Task<Void, Never>?

    init(offerShown: Bool = false, offerDelay: Duration = .seconds(1.2), markShown: @escaping (Bool) -> Void = { _ in }) {
        self.offerShown = offerShown
        self.offerDelay = offerDelay
        self.markShown = markShown
    }

    // MARK: Outputs

    var gate: FreeNotesGate {
        FreeNotesGate(
            hasUnlocked: inputs.hasUnlocked,
            hasAccessEnded: inputs.hasAccessEnded,
            introductionCompleted: inputs.introductionCompleted,
            hasFreeNotesRemaining: inputs.hasFreeNotesRemaining,
            liveNoteIsOpen: inputs.liveNoteOpen,
            firstSaveInFlight: inputs.firstSaveInFlight,
            recordingOrTranscriptPending: inputs.recordingOrTranscriptPending,
            attachmentFlowOpen: inputs.attachmentFlowOpen,
            draftStartedWithFreeNote: inputs.draftStartedWithFreeNote
        )
    }

    /// Unfinished onboarding replaces the app, as before.
    var replacesApp: Bool { gate.replacesApp }
    /// Relaunch, no free notes: neutral content until the load and restore end.
    var showsNeutral: Bool { gate.showsNeutralWhileRestoring(restoreFinished: inputs.initialLoadFinished) }
    /// The required plans as a layer over Capture.
    var showsRequiredPlans: Bool { !showsNeutral && gate.coversCapture }
    /// Something covers Capture (neutral or plans).
    var coversCapture: Bool { showsNeutral || showsRequiredPlans }
    /// Starting a recording with no free note left opens the plans as a closable
    /// sheet (over the open note, which stays open). Same rule as `UsageTracker.isAtLimit`.
    var recordingOpensPlansSheet: Bool { !inputs.hasUnlocked && !inputs.hasFreeNotesRemaining }

    var offerRules: FreeNoteOfferRules {
        FreeNoteOfferRules(
            keyboardUp: inputs.keyboardVisible,
            hasText: inputs.hasText,
            recording: inputs.recording,
            transcribing: inputs.transcribing,
            saving: inputs.saving || inputs.firstSaveInFlight,
            sheetOpen: inputs.releaseNotesOpen || inputs.otherSheetOpen || inputs.attachmentFlowOpen
        )
    }

    // MARK: Inputs

    /// Change some inputs; every change re-evaluates the offer.
    func update(_ edit: (inout FreeNotesInputs) -> Void) {
        var next = inputs
        edit(&next)
        guard next != inputs else { return }
        inputs = next
        reevaluateOffer()
    }

    /// A free note landed: the offer is now pending (once, for an eligible install with notes left).
    func noteSaved(usedCount: Int) {
        guard inputs.eligibleForFreeNotes, inputs.hasFreeNotesRemaining, usedCount > 0, !offerShown else { return }
        offerPending = true
        reevaluateOffer()
    }

    /// Re-check after anything that isn't an input change (app foregrounded).
    func reevaluateOffer() {
        offerTask?.cancel()
        offerTask = nil
        guard canPresentOffer else { return }
        offerTask = Task { @MainActor [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: offerDelay)
            guard !Task.isCancelled, canPresentOffer else { return }
            offerTask = nil
            offerPending = false
            offerShown = true
            markShown(true)
            presentOffer()
        }
    }

    private var canPresentOffer: Bool {
        offerRules.shouldPresent(pending: offerPending, alreadyShown: offerShown)
            && inputs.eligibleForFreeNotes && inputs.hasFreeNotesRemaining && !showsNeutral
    }
}
