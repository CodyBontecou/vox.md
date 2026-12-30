import AVFoundation
import Combine
import Foundation
import os
import VoxboardShared
#if os(iOS)
import UIKit
#endif

// Anonymous setup counts (docs/analytics/app-milestones.md).
//
// The iPhone/iPad app and the Mac app record at most one count per milestone
// name/label pair per install and send them, without any identifier, to
// vox.isolated.tech. This file is compiled only into the two app targets
// (`Voxboard App Shared`): the keyboard, share extension, widgets, watch app and
// the Mac agent CLI never record or send. Debug builds log the batch instead of
// posting it; unit-test processes record nothing.
//
// Never pass user content to `record`: no audio, transcripts, dictated or typed
// text, vault/folder/file names, Route names or model names. Labels are the
// fixed enums below.

// MARK: - Contract

/// A milestone name from the contract table. The raw value is the wire name.
nonisolated enum AppMilestoneName: String, CaseIterable, Codable, Sendable {
    case onboardingStep = "onboarding_step"
    case setupDone = "setup_done"
    case firstRunSetup = "first_run_setup"
    case paywallView = "paywall_view"
    case paywallTap = "paywall_tap"
    case purchaseDone = "purchase_done"
    case trialStart = "trial_start"
    case onboardingDone = "onboarding_done"
    case microphoneAccess = "microphone_access"
    case firstCapture = "first_capture"

    /// The labels the contract allows for this name. The server drops anything
    /// else, so the app never queues it.
    var allowedLabels: Set<String> {
        switch self {
        case .onboardingStep: return ["welcome", "setup"]
        case .setupDone: return ["folder", "no_folder"]
        case .firstRunSetup: return ["finished", "skipped"]
        case .paywallView: return ["onboarding", "limit", "settings", "other"]
        case .paywallTap: return AppMilestoneLabels.planLabels
        case .purchaseDone: return AppMilestoneLabels.planLabels.union(["restored"])
        case .trialStart, .onboardingDone, .firstCapture: return [""]
        case .microphoneAccess: return ["granted", "denied"]
        }
    }
}

/// One milestone on the wire: exactly `name` and `label`.
nonisolated struct AppMilestoneEvent: Codable, Hashable, Sendable {
    let name: String
    let label: String

    init(_ name: AppMilestoneName, _ label: String = "") {
        self.name = name.rawValue
        self.label = label
    }

    init(name: String, label: String) {
        self.name = name
        self.label = label
    }

    /// The once-per-install key.
    var key: String { "\(name)|\(label)" }

    var isAllowed: Bool {
        guard let known = AppMilestoneName(rawValue: name) else { return false }
        return known.allowedLabels.contains(label)
    }
}

/// The POST body. Only these four keys are ever sent.
nonisolated struct AppMilestonePayload: Codable, Equatable, Sendable {
    let consent: String
    let platform: String
    let version: String
    let events: [AppMilestoneEvent]
}

/// Label mappings shared by the call sites.
nonisolated enum AppMilestoneLabels {
    static let planLabels: Set<String> = [
        "weekly", "yearly", "lifetime", "family_weekly", "family_yearly", "family_lifetime", "family_upgrade",
    ]

    static func plan(_ product: VoxboardPurchaseProduct) -> String {
        switch product {
        case .individualWeekly: return "weekly"
        case .individualYearly: return "yearly"
        case .individual: return "lifetime"
        case .familyWeekly: return "family_weekly"
        case .familyYearly: return "family_yearly"
        case .family: return "family_lifetime"
        case .familyUpgrade: return "family_upgrade"
        }
    }

    /// What opened the paywall. The first-run access gate is `onboarding`.
    static func paywallView(_ context: PaywallContext) -> String {
        switch context {
        case .onboarding: return "onboarding"
        case .usageMeter, .limit, .recording, .captureLimit: return "limit"
        case .settings: return "settings"
        case .keyboard, .widget, .restore, .unknown: return "other"
        }
    }

    /// `granted` / `denied` once the person has answered the microphone prompt;
    /// nil while it was never asked.
    static func microphone(_ status: AVAuthorizationStatus) -> String? {
        switch status {
        case .authorized: return "granted"
        case .denied, .restricted: return "denied"
        case .notDetermined: return nil
        @unknown default: return nil
        }
    }

    /// The marketing version, or nil when it has any suffix (`-e2e`, `-debug`, …).
    static func sendableVersion(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let pattern = #"^\d{1,3}\.\d{1,3}(\.\d{1,3})?$"#
        return raw.range(of: pattern, options: .regularExpression) != nil ? raw : nil
    }
}

// MARK: - Consent

/// The website's region rule from `GET https://vox.isolated.tech/_i/region`.
nonisolated enum AppMilestoneRegionRule: String, Codable, Sendable {
    case optIn = "opt-in"
    case optOut = "opt-out"

    /// Parses `{ "rule": "opt-in" | "opt-out" }`.
    static func parse(_ data: Data) -> AppMilestoneRegionRule? {
        struct Body: Decodable { let rule: String }
        guard let body = try? JSONDecoder().decode(Body.self, from: data) else { return nil }
        return AppMilestoneRegionRule(rawValue: body.rule)
    }
}

/// The person's own choice. `undecided` follows the region rule.
nonisolated enum AppMilestoneChoice: String, Codable, Sendable {
    case undecided
    case allowed
    case declined
}

/// What the Welcome page shows about sharing.
nonisolated enum AppMilestoneWelcomePresentation: Equatable, Sendable {
    /// Region unknown yet (lookup in flight or not asked) or the person already decided.
    case none
    /// Opt-out region, on by default: one muted line.
    case notice
    /// Opt-in region, no decision yet: No thanks / Allow.
    case prompt
}

nonisolated enum AppMilestoneConsent {
    /// The `consent` value to send, or nil when sharing is off. An unknown region
    /// (`rule == nil`) is treated as opt-in.
    static func basis(rule: AppMilestoneRegionRule?, choice: AppMilestoneChoice) -> String? {
        switch choice {
        case .allowed: return "explicit"
        case .declined: return nil
        case .undecided: return rule == .optOut ? "default" : nil
        }
    }

    static func welcome(
        rule: AppMilestoneRegionRule?,
        regionResolved: Bool,
        choice: AppMilestoneChoice
    ) -> AppMilestoneWelcomePresentation {
        guard regionResolved, choice == .undecided else { return .none }
        return rule == .optOut ? .notice : .prompt
    }
}

// MARK: - Persistence

/// Install-local state. Stored in a file excluded from backups, never in
/// UserDefaults, the App Group or iCloud key-value storage.
nonisolated struct AppMilestoneState: Codable, Equatable, Sendable {
    var regionRule: AppMilestoneRegionRule?
    var choice: AppMilestoneChoice = .undecided
    var recorded: Set<String> = []
    var queue: [AppMilestoneEvent] = []
}

protocol AppMilestoneStateStore {
    func load() -> AppMilestoneState
    func save(_ state: AppMilestoneState)
}

/// `Application Support/AppMilestones/state.json` in the app's own container,
/// excluded from iCloud/Finder backups (and therefore from device transfer).
final class FileAppMilestoneStateStore: AppMilestoneStateStore {
    let fileURL: URL

    init(directory: URL) {
        self.fileURL = directory.appendingPathComponent("state.json")
    }

    static func live() -> FileAppMilestoneStateStore {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return FileAppMilestoneStateStore(directory: base.appendingPathComponent("AppMilestones", isDirectory: true))
    }

    func load() -> AppMilestoneState {
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(AppMilestoneState.self, from: data) else {
            return AppMilestoneState()
        }
        return state
    }

    func save(_ state: AppMilestoneState) {
        let directory = fileURL.deletingLastPathComponent()
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var dir = directory
            try? dir.setResourceValues(values)
            let data = try JSONEncoder().encode(state)
            try data.write(to: fileURL, options: .atomic)
            var file = fileURL
            try? file.setResourceValues(values)
        } catch {
            AppMilestoneRecorder.logger.error("Could not save milestone state")
        }
    }
}

final class InMemoryAppMilestoneStateStore: AppMilestoneStateStore {
    var state: AppMilestoneState
    init(_ state: AppMilestoneState = AppMilestoneState()) { self.state = state }
    func load() -> AppMilestoneState { state }
    func save(_ state: AppMilestoneState) { self.state = state }
}

// MARK: - Network

/// Sends one batch and returns the HTTP status, or nil when no response arrived.
typealias AppMilestoneSender = (Data) async -> Int?
/// Returns the region rule, or nil when the lookup failed.
typealias AppMilestoneRegionLookup = () async -> AppMilestoneRegionRule?

nonisolated enum AppMilestoneNetwork {
    static let eventsURL = URL(string: "https://vox.isolated.tech/_i/v1/app-events")!
    static let regionURL = URL(string: "https://vox.isolated.tech/_i/region")!

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 15
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    static func send(_ body: Data) async -> Int? {
        var request = URLRequest(url: eventsURL)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = body
        guard let (_, response) = try? await session.data(for: request) else { return nil }
        return (response as? HTTPURLResponse)?.statusCode
    }

    static func region() async -> AppMilestoneRegionRule? {
        guard let (data, response) = try? await session.data(from: regionURL),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return AppMilestoneRegionRule.parse(data)
    }
}

// MARK: - Recorder

@MainActor
final class AppMilestoneRecorder: ObservableObject {
    nonisolated static let logger = Logger(subsystem: "bontecou.Voxboard", category: "AppMilestones")
    static let queueLimit = 50
    static let batchLimit = 20
    /// DEBUG only: `-VoxAnalyticsRegion opt-in|opt-out` forces the region rule
    /// (no lookup) and keeps the state in memory, so every launch starts undecided.
    static let debugRegionArgument = "VoxAnalyticsRegion"

    enum Delivery: Equatable {
        /// POST to vox.isolated.tech.
        case production
        /// Log the batch (os.Logger, category AppMilestones) and clear it; never touches the network.
        case logOnly
        /// Unit-test process: record and send nothing.
        case disabled
    }

    static let shared = AppMilestoneRecorder.live()

    @Published private(set) var regionRule: AppMilestoneRegionRule?
    @Published private(set) var regionResolved = false
    @Published private(set) var choice: AppMilestoneChoice = .undecided

    let delivery: Delivery
    let platform: String
    private let version: String?
    private let store: AppMilestoneStateStore
    private let sender: AppMilestoneSender
    private let regionLookup: AppMilestoneRegionLookup?
    private var state: AppMilestoneState
    /// Milestones reached while the region lookup is in flight. Kept in memory
    /// only; queued if the region turns out to be opt-out, otherwise dropped.
    private var awaitingRegion: [AppMilestoneEvent] = []
    private var started = false
    private var isFlushing = false
    /// Last batch handed to the log in `.logOnly` delivery (QA/test inspection).
    private(set) var lastLoggedPayload: AppMilestonePayload?

    init(
        delivery: Delivery,
        version: String?,
        platform: String = AppMilestoneRecorder.currentPlatform,
        store: AppMilestoneStateStore,
        sender: @escaping AppMilestoneSender = { _ in nil },
        regionLookup: AppMilestoneRegionLookup? = nil,
        regionOverride: AppMilestoneRegionRule? = nil
    ) {
        self.delivery = delivery
        self.version = AppMilestoneLabels.sendableVersion(version)
        self.platform = platform
        self.store = store
        self.sender = sender
        self.regionLookup = regionLookup
        self.state = delivery == .disabled ? AppMilestoneState() : store.load()
        self.choice = state.choice
        if let regionOverride {
            regionRule = regionOverride
            regionResolved = true
        } else if let cached = state.regionRule {
            regionRule = cached
            regionResolved = true
        }
    }

    nonisolated static var currentPlatform: String {
        #if os(macOS)
        return "macos"
        #else
        return "ios"
        #endif
    }

    /// True inside an XCTest process (the hosted unit tests and the StoreKit test host).
    nonisolated static var isUnitTestProcess: Bool {
        NSClassFromString("XCTestCase") != nil
            || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    }

    private static func live() -> AppMilestoneRecorder {
        let rawVersion = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String
        if isUnitTestProcess {
            return AppMilestoneRecorder(delivery: .disabled, version: rawVersion, store: InMemoryAppMilestoneStateStore())
        }
        #if DEBUG
        // Debug builds (simulator, e2e, screenshots, local runs) never POST. They do
        // not look up the region either: without `-VoxAnalyticsRegion` sharing stays
        // undecided and Welcome shows nothing, so other journeys and screenshots are
        // unchanged. The Settings switch still works and logs what would be sent.
        let override = UserDefaults.standard.string(forKey: debugRegionArgument).flatMap(AppMilestoneRegionRule.init(rawValue:))
        return AppMilestoneRecorder(
            delivery: .logOnly,
            version: rawVersion,
            store: override == nil ? FileAppMilestoneStateStore.live() : InMemoryAppMilestoneStateStore(),
            regionLookup: nil,
            regionOverride: override
        )
        #else
        return AppMilestoneRecorder(
            delivery: .production,
            version: rawVersion,
            store: FileAppMilestoneStateStore.live(),
            sender: { await AppMilestoneNetwork.send($0) },
            regionLookup: { await AppMilestoneNetwork.region() }
        )
        #endif
    }

    // MARK: State

    /// The `consent` value for the next batch; nil when sharing is off.
    var consentBasis: String? {
        AppMilestoneConsent.basis(rule: regionRule, choice: choice)
    }

    var isSharing: Bool { consentBasis != nil }

    var welcomePresentation: AppMilestoneWelcomePresentation {
        guard delivery != .disabled else { return .none }
        return AppMilestoneConsent.welcome(rule: regionRule, regionResolved: regionResolved, choice: choice)
    }

    var pendingEvents: [AppMilestoneEvent] { state.queue }
    var recordedKeys: Set<String> { state.recorded }

    // MARK: Lifecycle

    /// Once per launch, from the first active scene: resolves the region, then
    /// sends what an earlier session left queued.
    func start() async {
        guard delivery != .disabled, !started else { return }
        started = true
        await resolveRegionIfNeeded()
        await flush()
    }

    func resolveRegionIfNeeded() async {
        // Without a lookup (Debug) the region stays unknown: Welcome shows nothing
        // and an undecided person records nothing.
        guard !regionResolved, let regionLookup else { return }
        let rule = await regionLookup()
        if let rule {
            state.regionRule = rule
            persist()
        }
        // A failed lookup is not cached (asked again next launch) and counts as opt-in.
        regionRule = rule
        regionResolved = true
        let held = awaitingRegion
        awaitingRegion = []
        if isSharing { held.forEach(enqueue) }
    }

    /// The app became active: records the microphone answer once it exists.
    /// The system prompt deactivates the app, so its answer is seen here too.
    func noteAppDidBecomeActive() {
        guard delivery != .disabled else { return }
        if let label = AppMilestoneLabels.microphone(AVCaptureDevice.authorizationStatus(for: .audio)) {
            record(.microphoneAccess, label)
        }
    }

    // MARK: Consent

    /// Welcome's Allow, or the Settings switch turned on.
    func allow() { setChoice(.allowed) }

    /// Welcome's No thanks, or the Settings switch turned off. Deletes the queue.
    func decline() { setChoice(.declined) }

    func setSharing(_ on: Bool) { on ? allow() : decline() }

    private func setChoice(_ newChoice: AppMilestoneChoice) {
        guard delivery != .disabled else { return }
        choice = newChoice
        state.choice = newChoice
        if newChoice == .declined {
            state.queue = []
            awaitingRegion = []
        }
        persist()
    }

    // MARK: Recording

    func record(_ name: AppMilestoneName, _ label: String = "") {
        let event = AppMilestoneEvent(name, label)
        guard delivery != .disabled else { return }
        guard event.isAllowed else {
            Self.logger.fault("Unknown milestone \(event.key, privacy: .public)")
            assertionFailure("Unknown milestone \(event.key)")
            return
        }
        if !regionResolved && choice == .undecided {
            // Decide once the region is known (opt-out queues it, opt-in drops it).
            if regionLookup != nil, !awaitingRegion.contains(event), !state.recorded.contains(event.key) {
                awaitingRegion.append(event)
            }
            return
        }
        guard isSharing else { return }
        enqueue(event)
    }

    /// Records a milestone and sends the queue right away (step changes).
    func recordAndFlush(_ name: AppMilestoneName, _ label: String = "") {
        record(name, label)
        Task { await flush() }
    }

    private func enqueue(_ event: AppMilestoneEvent) {
        guard !state.recorded.contains(event.key), state.queue.count < Self.queueLimit else { return }
        state.recorded.insert(event.key)
        state.queue.append(event)
        persist()
    }

    // MARK: Delivery

    /// Sends the queue in batches of at most 20. 204 clears a batch, 400 drops
    /// it, any other result keeps the rest for the next trigger. No retry loop.
    func flush() async {
        guard delivery != .disabled, !isFlushing, consentBasis != nil else { return }
        isFlushing = true
        defer { isFlushing = false }
        while !state.queue.isEmpty, let consent = consentBasis {
            let batch = Array(state.queue.prefix(Self.batchLimit))
            guard let version else {
                // A suffixed version is never sent; drop the batch.
                Self.logger.info("Milestones not sent: version is not MAJOR.MINOR[.PATCH]")
                if delivery == .logOnly { log(batch, consent: consent, version: "unsendable") }
                remove(batch)
                continue
            }
            if delivery == .logOnly {
                log(batch, consent: consent, version: version)
                remove(batch)
                continue
            }
            let payload = AppMilestonePayload(consent: consent, platform: platform, version: version, events: batch)
            guard let body = try? JSONEncoder().encode(payload) else { return }
            #if os(iOS)
            let backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "AppMilestones")
            #endif
            let status = await sender(body)
            #if os(iOS)
            if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask) }
            #endif
            switch status {
            case 204, 400: remove(batch)
            default: return
            }
        }
    }

    private func remove(_ batch: [AppMilestoneEvent]) {
        state.queue.removeFirst(min(batch.count, state.queue.count))
        persist()
    }

    private func log(_ batch: [AppMilestoneEvent], consent: String, version: String) {
        let payload = AppMilestonePayload(consent: consent, platform: platform, version: version, events: batch)
        lastLoggedPayload = payload
        let json = (try? JSONEncoder().encode(payload)).flatMap { String(data: $0, encoding: .utf8) } ?? ""
        Self.logger.notice("App milestones (not sent, log-only): \(json, privacy: .public)")
    }

    private func persist() {
        guard delivery != .disabled else { return }
        store.save(state)
    }
}
