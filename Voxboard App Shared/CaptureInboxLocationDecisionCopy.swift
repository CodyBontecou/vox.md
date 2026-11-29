import Foundation
import VoxboardShared

/// Wording for the in-app prompt about a queued Capture whose Route wants an
/// origin-time location that was not available.
///
/// The prompt shows inside Vox.md, often for a recording made on Apple Watch
/// a moment earlier, so it says where the Capture came from and why the
/// location is missing. It never tells the user to open Vox.md: they are in it.
extension CaptureInboxLocationDecision {
    var promptTitle: String {
        String(localized: "Location Needed for \(routeName)")
    }

    var promptMessage: String {
        [originSentence, reasonSentence, String(localized: "It’s saved and waiting: send it without location or discard it.")]
            .compactMap { $0 }
            .joined(separator: " ")
    }

    private var routeName: String {
        guard let presetName, !presetName.isEmpty else {
            return String(localized: "Unknown Route")
        }
        return presetName
    }

    private var originSentence: String {
        switch source {
        case .watch:
            return String(localized: "Your Apple Watch couldn’t get a location when this recording ended.")
        default:
            return String(localized: "Vox.md couldn’t get a location when this Capture was made.")
        }
    }

    private var reasonSentence: String? {
        switch reason {
        case .permissionDenied, .notDetermined:
            return String(localized: "Location access wasn’t allowed.")
        case .restricted:
            return String(localized: "Location access is restricted.")
        case .reducedAccuracy:
            return String(localized: "Precise Location is off.")
        case .timeout:
            return String(localized: "Finding the location took too long.")
        case .cancelled, .unavailable, nil:
            return nil
        }
    }
}
