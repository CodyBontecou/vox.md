import Foundation

/// Why an enrichment pass did not change a capture. Information only: the
/// capture is always saved and delivered, with or without processing.
public enum EnrichmentSkipReason: String, Codable, Equatable, Sendable {
    case unavailable
    case unsupportedLanguage
    case inputTooLarge
    case refusal
    case busy
    case emptyInput
    case failed

    /// Short, user-facing reason shown beside the recording.
    public var displayText: String {
        switch self {
        case .unavailable:
            return String(localized: "Apple Intelligence unavailable — saved without processing")
        case .unsupportedLanguage:
            return String(localized: "Apple Intelligence doesn't support this language — saved without processing")
        case .inputTooLarge:
            return String(localized: "Too long for Apple Intelligence — saved without processing")
        case .refusal:
            return String(localized: "Apple Intelligence declined this text — saved without processing")
        case .busy:
            return String(localized: "Apple Intelligence was busy — saved without processing")
        case .emptyInput:
            return String(localized: "Nothing to process — saved as recorded")
        case .failed:
            return String(localized: "Apple Intelligence couldn't process this — saved without processing")
        }
    }
}

/// Errors that know which skip reason they represent (e.g. a backend's
/// failure type), so CaptureCore can classify them without importing it.
public protocol EnrichmentSkipReasonProviding {
    var enrichmentSkipReason: EnrichmentSkipReason { get }
}

/// The result of one enrichment pass.
public enum EnrichmentOutcome: Codable, Equatable, Sendable {
    case applied
    case skipped(EnrichmentSkipReason)
    case timedOut

    /// Classifies an error thrown by an enrichment pass.
    public init(error: Error) {
        if error is CaptureProcessingTimeout {
            self = .timedOut
        } else if let provider = error as? EnrichmentSkipReasonProviding {
            self = .skipped(provider.enrichmentSkipReason)
        } else {
            self = .skipped(.failed)
        }
    }

    public var isApplied: Bool { self == .applied }

    /// Stable, log-friendly name.
    public var logName: String {
        switch self {
        case .applied: "applied"
        case .skipped(let reason): "skipped(\(reason.rawValue))"
        case .timedOut: "timedOut"
        }
    }

    /// Nil when applied; otherwise the short note to show to the user.
    public var displayText: String? {
        switch self {
        case .applied: nil
        case .skipped(let reason): reason.displayText
        case .timedOut: String(localized: "Apple Intelligence took too long — saved without processing")
        }
    }
}
