import AVFoundation
import StoreKit
import StoreKitTest
import SwiftUI
import UIKit
import XCTest
import VoxboardShared
@testable import Voxboard

@MainActor
final class HardPaywallStoreKitTests: XCTestCase {
    private static var verifiedXcodeEnvironment = false

    private func makeSession() async throws -> SKTestSession {
        // The checked-in catalog carries the live US prices, so visual previews
        // use it directly instead of overriding lifetime prices.
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Voxboard", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.timeRate = .realTime
        session.clearTransactions()
        addTeardownBlock { session.clearTransactions() }
        // Fail fast if app startup bound StoreKit to Sandbox before the fixture.
        // Matching live prices alone cannot prove this is a local test session.
        // The environment cannot change within a process, so verify it once:
        // fetching `AppTransaction.shared` per test trips StoreKit's throttle.
        if !Self.verifiedXcodeEnvironment {
            switch try await appTransactionRetryingThrottle() {
            case .verified(let transaction):
                _ = try XCTUnwrap(transaction.environment == .xcode ? transaction : nil,
                    "Run the StoreKit suite with the isolated VoxboardStoreKit test plan.")
                Self.verifiedXcodeEnvironment = true
            case .unverified(_, let error):
                throw error
            }
        }
        return session
    }

    /// Every test fetches `AppTransaction.shared` once, and StoreKit throttles
    /// that fetch after many in one process ("AppTransaction throttled for error:
    /// unknown", thrown as `unknown`). The throttle is time-based, so wait it out
    /// instead of failing setup; the verification itself is unchanged.
    ///
    /// The result is fetched once per test process and reused: the Xcode
    /// environment check below never changes between tests, and every extra fetch
    /// (each test, plus each of its retries) keeps the throttle engaged.
    private static var cachedAppTransaction: VerificationResult<AppTransaction>?

    private func appTransactionRetryingThrottle() async throws -> VerificationResult<AppTransaction> {
        if let cached = Self.cachedAppTransaction { return cached }
        var attempt = 0
        while true {
            do {
                let result = try await AppTransaction.shared
                Self.cachedAppTransaction = result
                return result
            } catch {
                attempt += 1
                guard attempt < 6 else { throw error }
                try await Task.sleep(for: .seconds(Double(attempt) * 3))
            }
        }
    }

    /// The CLI installs the local catalog/trust material for a fresh simulator
    /// during this separate setup invocation. Purchase tests then run in a new
    /// host process and still require verified Xcode transactions.
    func testStoreKitFixtureActivation() async throws {
        let url = try XCTUnwrap(Bundle.main.url(forResource: "Voxboard", withExtension: "storekit"))
        let session = try SKTestSession(contentsOf: url)
        session.resetToDefaultState()
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }
        let products = try await Product.products(for: [VoxboardPurchaseProduct.individualWeekly.rawValue])
        let product = try XCTUnwrap(products.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: product.jsonRepresentation) as? [String: Any])
        // This is the local fixture ID, not Apple's numeric storefront ID.
        XCTAssertEqual(json["id"] as? String, "individual-weekly")
    }

    private func makeTracker() -> UsageTracker {
        let suite = "HardPaywallStoreKitTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return UsageTracker(defaults: defaults)
    }

    func testCatalogPricesTrialsAndFamilyOptions() async throws {
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.loadProducts()
        // Parse exact decimal prices rather than round-tripping binary floats.
        let prices: [VoxboardPurchaseProduct: String] = [
            .individualWeekly: "2.99", .individualYearly: "29.99", .individual: "49.99",
            .familyWeekly: "4.99", .familyYearly: "49.99", .family: "99.99",
            .familyUpgrade: "49.99",
        ]
        for (id, price) in prices {
            let product = try XCTUnwrap(store.product(for: id))
            XCTAssertEqual(product.price, try XCTUnwrap(Decimal(string: price, locale: Locale(identifier: "en_US_POSIX"))))
            XCTAssertEqual(product.isFamilyShareable, id.grantedAccessLevel == .family)
            XCTAssertEqual(store.offersFreeTrial(id), id.isSubscription)
        }
        XCTAssertFalse(tracker.hasUnlocked)
        XCTAssertEqual(tracker.freeNotesRemaining, UsageTracker.freeCaptureLimit)
    }

    func testCancelPendingAndOfflineRestoreKeepFreshUserLocked() async throws {
        let session = try await makeSession()
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        XCTAssertTrue(store.isEntitlementStateReady)
        XCTAssertFalse(tracker.hasUnlocked)
        try await session.setSimulatedError(SKTestFailures.Purchase.generic(.userCancelled), forAPI: .purchase)
        await store.purchase(.individualWeekly)
        XCTAssertFalse(tracker.hasUnlocked)
        try await session.setSimulatedError(nil, forAPI: .purchase)
        session.askToBuyEnabled = true
        await store.purchase(.individualWeekly)
        XCTAssertFalse(tracker.hasUnlocked)
        session.askToBuyEnabled = false
        try await session.setSimulatedError(SKTestFailures.AppStoreSync.generic(.networkError(URLError(.notConnectedToInternet))), forAPI: .appStoreSync)
        await store.restorePurchases()
        XCTAssertFalse(tracker.hasUnlocked)
        XCTAssertNotNil(store.errorMessage)
        if case .failed = store.restoreOutcome {} else {
            XCTFail("A failed restore must report its failure, got \(String(describing: store.restoreOutcome))")
        }
        XCTAssertEqual(store.lastRestoreDiagnostics?.syncSucceeded, false)
    }

    func testRestoreRecoversFamilyLifetimeIntoFreshLocalState() async throws {
        let session = try await makeSession()
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.family.rawValue)
        let tracker = makeTracker()
        XCTAssertFalse(tracker.hasUnlocked)
        let store = StoreManager(usageTracker: tracker)
        await store.restorePurchases()
        XCTAssertTrue(tracker.hasFamilyAccess, store.errorMessage ?? "Family Lifetime must restore")
        XCTAssertEqual(store.lastRestoreDiagnostics?.syncSucceeded, true)
    }

    /// Support report 2026-12-01: a 2.x customer who bought the original
    /// €9.99 individual lifetime unlock still saw the paywall after Restore.
    func testRestoreRecoversIndividualLifetimeIntoFreshLocalState() async throws {
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individual.rawValue)
        let tracker = makeTracker()
        XCTAssertFalse(tracker.hasUnlocked)
        let store = StoreManager(usageTracker: tracker)
        await store.restorePurchases()
        XCTAssertTrue(tracker.hasUnlocked, store.errorMessage ?? "Individual Lifetime must restore")
        XCTAssertNil(store.errorMessage)
        XCTAssertEqual(store.lastRestoreDiagnostics?.syncSucceeded, true)
        // The support email footer carries what StoreKit returned.
        let footer = FeedbackHelper.diagnosticsBlock()
        XCTAssertTrue(footer.contains("Last restore:"), footer)
        XCTAssertTrue(footer.contains("bontecou.Voxboard.unlock,verified,recognized,active"), footer)
    }

    /// Same customer, upgrading in place: 2.x only wrote the `hasUnlocked`
    /// Boolean, so 3.x starts with legacy classification pending.
    func testUpgradeFrom2xKeepsIndividualLifetimeAndRestoreSucceeds() async throws {
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individual.rawValue)
        let suite = "HardPaywallStoreKitTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "hasUnlocked") // the only key 2.x wrote
        let tracker = UsageTracker(defaults: defaults)
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        XCTAssertTrue(tracker.hasUnlocked, store.errorMessage ?? "2.x owner must keep access on launch")
        await store.restorePurchases()
        XCTAssertTrue(tracker.hasUnlocked, store.errorMessage ?? "2.x owner must keep access after Restore")
        XCTAssertNil(store.errorMessage)
    }

    /// #307: only sandbox (TestFlight) installs skip the paywall. A non-sandbox
    /// install, here local StoreKit, keeps it for non-purchasers, and Restore
    /// reports that nothing was found instead of ending silently.
    func testNonSandboxBuildKeepsPaywallAndRestoreReportsNothingFound() async throws {
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        XCTAssertFalse(tracker.hasBetaBuildAccess)
        XCTAssertFalse(tracker.hasUnlocked)
        XCTAssertFalse(tracker.hasUnlocked)
        await store.restorePurchases()
        XCTAssertEqual(store.restoreOutcome, .nothingFound)
        XCTAssertFalse(tracker.hasUnlocked)
        // The paywall hides errorMessage while a restore result is shown, so
        // a new purchase must clear it for its own errors to appear.
        try await session.setSimulatedError(SKTestFailures.Purchase.generic(.userCancelled), forAPI: .purchase)
        await store.purchase(.individualWeekly)
        XCTAssertNil(store.restoreOutcome)
        try await session.setSimulatedError(nil, forAPI: .purchase)
    }

    func testRestoreReportsRestoredLifetime() async throws {
        let session = try await makeSession()
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individual.rawValue)
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.restorePurchases()
        XCTAssertEqual(store.restoreOutcome, .restored, store.errorMessage ?? "")
        XCTAssertTrue(tracker.hasUnlocked)
        // The paywall's unlocked status card keys off this after a restore.
        XCTAssertTrue(tracker.showsUnlockedStatus)
    }

    func testTrialPurchaseAndRefundThroughStoreManager() async throws {
        let session = try await makeSession()
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        XCTAssertFalse(tracker.hasUnlocked)
        await store.purchase(.familyYearly)
        XCTAssertTrue(tracker.hasFamilyAccess, store.errorMessage ?? "Family trial must unlock access")
        let transaction = try XCTUnwrap(session.allTransactions().last)
        try session.refundTransaction(identifier: transaction.identifier)
        for _ in 0..<50 {
            await store.syncCurrentEntitlements()
            if !tracker.hasUnlocked { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTAssertFalse(tracker.hasUnlocked)
    }

    func testPaywallLayoutLightDarkAndLargeType() async throws {
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        XCTAssertTrue(store.isEntitlementStateReady)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let model = QuickCaptureViewModel(captureRootURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let controller = UIHostingController(rootView: AnyView(PaywallView(isAccessGate: true, historyViewModel: model)
            .environment(tracker).environment(store)))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for (name, style, category, family, page) in [
            ("paywall-benefit", UIUserInterfaceStyle.light, UIContentSizeCategory.large, false, 0),
            ("paywall-trial", .light, .large, false, 1),
            ("paywall-individual-review", .light, .large, false, 2),
            ("paywall-family-review", .light, .large, true, 2),
            ("paywall-dark", .dark, .large, false, 0),
            ("paywall-dark-plans", .dark, .large, false, 2),
            ("paywall-large-type", .light, .accessibilityExtraExtraExtraLarge, false, 0),
        ] {
            controller.rootView = AnyView(PaywallView(isAccessGate: true, historyViewModel: model, initialFamily: family, initialPage: page)
                .environment(tracker).environment(store).id(name))
            window.overrideUserInterfaceStyle = style
            controller.traitOverrides.preferredContentSizeCategory = category
            controller.view.setNeedsLayout()
            controller.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(300))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testUnpaidHistoryCanExportExistingTranscriptWithoutUnlocking() async throws {
        let tracker = makeTracker()
        let transcript = Transcript(text: "Existing history remains available without a subscription.", duration: 12, modelUsed: "fixture", language: "en")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = try TranscriptFileExporter.export(transcript, format: .md, mode: .newFile, folderURL: root)
        XCTAssertTrue(try String(contentsOf: url, encoding: .utf8).contains(transcript.text))
        XCTAssertFalse(tracker.hasUnlocked)
        XCTAssertTrue(tracker.isEligibleForFreeNotes)
        let model = QuickCaptureViewModel(captureRootURL: root)
        let view = HistoryView(viewModel: model, isReadOnly: true)
        XCTAssertTrue(view.isReadOnly)
        let historyStore = TranscriptStore()
        historyStore.add(transcript)
        defer { historyStore.delete(ids: [transcript.id]) }
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        // The Signal Library reads UsageTracker and StoreManager from the environment.
        let storeManager = StoreManager(usageTracker: tracker)
        window.rootViewController = UIHostingController(
            rootView: view
                .environment(historyStore)
                .environment(tracker)
                .environment(storeManager)
        )
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(historyStore.transcripts.contains { $0.id == transcript.id })
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "unpaid-existing-history"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTAssertFalse(tracker.hasUnlocked)
    }

    func testOnboardingPresentationLightDarkAndLargeType() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        let controller = UIHostingController(rootView: ThoughtfulOnboarding(onFinish: {}))
        window.rootViewController = controller
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        for (name, page, style, size) in [
            ("welcome-light", 0, UIUserInterfaceStyle.light, UIContentSizeCategory.large),
            ("privacy-light", 2, .light, .large),
            ("voice-light", 1, .light, .large),
            ("voice-large-type", 1, .light, .accessibilityExtraExtraExtraLarge),
            ("welcome-dark", 0, .dark, .large),
            ("privacy-dark", 2, .dark, .large),
            ("welcome-large-type", 0, .light, .accessibilityExtraExtraExtraLarge),
            ("privacy-large-type", 2, .light, .accessibilityExtraExtraExtraLarge),
            ("welcome-dark-large-type", 0, .dark, .accessibilityExtraExtraExtraLarge),
        ] {
            controller.rootView = ThoughtfulOnboarding(onFinish: {}, initialPage: page)
            window.overrideUserInterfaceStyle = style
            controller.traitOverrides.preferredContentSizeCategory = size
            try await Task.sleep(for: .milliseconds(400))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testOnboardingTransparentFooterOverScrolledContent() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        defer { window.isHidden = true }
        for (name, style, highContrast) in [
            ("transparent-footer-light", UIUserInterfaceStyle.light, false),
            ("transparent-footer-dark", .dark, false),
            ("transparent-footer-increased-contrast", .light, true),
        ] {
            let controller = UIHostingController(rootView: ThoughtfulOnboarding(onFinish: {}))
            controller.traitOverrides.accessibilityContrast = highContrast ? .high : .normal
            window.rootViewController = controller
            window.overrideUserInterfaceStyle = style
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(400))
            let scroll = try XCTUnwrap(firstScrollView(in: try XCTUnwrap(window.rootViewController).view))
            XCTAssertGreaterThan(scroll.bounds.height, window.bounds.height * 0.7,
                                 "The transparent footer must preserve the scrolling canvas")
            scroll.setContentOffset(CGPoint(x: 0, y: 180), animated: false)
            try await Task.sleep(for: .milliseconds(200))
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }

    func testOnboardingOnSmallPhoneAtLargestTextSize() async throws {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 320, height: 568)
        defer { window.isHidden = true }
        for page in [0, 1, 2] {
            window.rootViewController = UIHostingController(rootView:
                ThoughtfulOnboarding(onFinish: {}, initialPage: page)
                    .environment(\.dynamicTypeSize, .accessibility5))
            window.makeKeyAndVisible()
            try await Task.sleep(for: .milliseconds(400))
            let scroll = try XCTUnwrap(firstScrollView(in: try XCTUnwrap(window.rootViewController).view))
            XCTAssertGreaterThan(scroll.bounds.height, window.bounds.height * 0.6,
                                 "Large-text footer must not consume the reading area")
            let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let attachment = XCTAttachment(image: image)
            attachment.name = "onboarding-small-largest-page-\(page)"
            attachment.lifetime = .keepAlways
            add(attachment)
            scroll.setContentOffset(CGPoint(x: 0, y: max(0, scroll.contentSize.height - scroll.bounds.height)), animated: false)
            try await Task.sleep(for: .milliseconds(200))
            let bottom = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
                window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            let bottomAttachment = XCTAttachment(image: bottom)
            bottomAttachment.name = "onboarding-small-largest-actions-page-\(page)"
            bottomAttachment.lifetime = .keepAlways
            add(bottomAttachment)
        }
    }

    private func firstScrollView(in view: UIView) -> UIScrollView? {
        if let scroll = view as? UIScrollView { return scroll }
        return view.subviews.lazy.compactMap { self.firstScrollView(in: $0) }.first
    }

    /// Opt-in, simulator-only manual motion pass. The sentinel is outside the
    /// repository; ordinary test runs skip instead of pausing for interaction.
    func testInteractiveDesignPreview() async throws {
        #if targetEnvironment(simulator)
        try XCTSkipUnless(FileManager.default.fileExists(atPath: "/tmp/vox-thoughtful-design-preview"))
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let defaults = UserDefaults.standard
        let previous = defaults.object(forKey: Thoughtful.introductionKey)
        defaults.set(false, forKey: Thoughtful.introductionKey)
        defer {
            if let previous { defaults.set(previous, forKey: Thoughtful.introductionKey) }
            else { defaults.removeObject(forKey: Thoughtful.introductionKey) }
        }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        let model = QuickCaptureViewModel(captureRootURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.overrideUserInterfaceStyle = .light
        let previewMode = (try? String(contentsOfFile: "/tmp/vox-thoughtful-design-preview", encoding: .utf8)) ?? ""
        window.rootViewController = UIHostingController(rootView: PaywallView(isAccessGate: true, historyViewModel: model, includesOnboarding: true)
            .environment(tracker).environment(store).environment(TranscriptStore())
            .environment(\.dynamicTypeSize, previewMode.contains("large-type") ? .accessibility5 : .large))
        window.rootViewController?.view.accessibilityViewIsModal = true
        window.accessibilityViewIsModal = true
        window.windowLevel = .normal + 1
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        print("[ThoughtfulPreview] READY FOR NATIVE INTERACTION")
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline && FileManager.default.fileExists(atPath: "/tmp/vox-thoughtful-design-preview") {
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertFalse(tracker.hasUnlocked, "Preview must not buy anything")
        #else
        throw XCTSkip("Simulator-only preview")
        #endif
    }

    /// Opt-in local UI exercise. No production purchase, notes, or account is
    /// used. The writer is isolated/unmetered; paid access is supplied by StoreKitTest.
    func testInteractiveFirstNotePreview() async throws {
        #if targetEnvironment(simulator)
        let sentinel = "/tmp/vox-first-note-preview"
        try XCTSkipUnless(FileManager.default.fileExists(atPath: sentinel))
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individual.rawValue)
        await store.prepareForPurchases()
        XCTAssertTrue(tracker.hasUnlocked)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FirstNotePreview-\(UUID().uuidString)")
        let suite = "FirstNotePreview-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let sharedDefaults = try XCTUnwrap(AppConstants.sharedDefaults)
        let previous = sharedDefaults.object(forKey: CapturePreferenceKeys.firstNoteSaved)
        sharedDefaults.set(false, forKey: CapturePreferenceKeys.firstNoteSaved)
        defer {
            if let previous { sharedDefaults.set(previous, forKey: CapturePreferenceKeys.firstNoteSaved) }
            else { sharedDefaults.removeObject(forKey: CapturePreferenceKeys.firstNoteSaved) }
        }
        let initialPermission = AVAudioApplication.shared.recordPermission
        let model = QuickCaptureViewModel(captureRootURL: root, defaults: defaults, pipeline: CapturePipeline())
        let previewMode = (try? String(contentsOfFile: sentinel, encoding: .utf8)) ?? ""
        if previewMode.contains("ready-to-send") {
            let folder = root.appendingPathComponent("Preview Notes")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            await model.load()
            try await model.setUpFirstNoteFolder(folder)
            model.draft.text = "My first onboarding note"
        }
        let transcripts = TranscriptStore()
        let recorder = PersistentRecorder(transcriptStore: transcripts, usageTracker: tracker,
            transcriptionService: AppTranscriptionServices.shared,
            recordingJobStore: RecordingJobStore(rootDirectoryURL: root.appendingPathComponent("jobs")))
        let watch = WatchRecordingPipeline(transcriptStore: transcripts, usageTracker: tracker,
            transcriptionService: AppTranscriptionServices.shared, transcriptEnricher: nil)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.windowLevel = .normal + 1
        window.rootViewController = UIHostingController(rootView: NavigationStack {
            QuickCaptureView(viewModel: model, persistentRecorder: recorder,
                pendingKeyboardLaunch: .constant(false), pendingWidgetRecord: .constant(false),
                captureToolbarPreferences: CaptureToolbarPreferences(defaults: defaults), openSettings: {})
        }.environment(tracker).environment(store).environment(transcripts)
            .environment(watch).environment(ModelManager()))
        window.rootViewController?.view.accessibilityViewIsModal = true
        window.accessibilityViewIsModal = true
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        print("[FirstNotePreview] READY FOR NATIVE INTERACTION")
        let deadline = Date().addingTimeInterval(300)
        while Date() < deadline && FileManager.default.fileExists(atPath: sentinel) {
            try await Task.sleep(for: .seconds(1))
        }
        let receipt = try XCTUnwrap(model.lastReceipt, "Exercise folder selection, typing and Send before ending the preview")
        XCTAssertTrue(FileManager.default.fileExists(atPath: receipt.noteURL.path))
        XCTAssertTrue(try String(contentsOf: receipt.noteURL, encoding: .utf8).contains("My first onboarding note"))
        XCTAssertEqual(AVAudioApplication.shared.recordPermission, initialPermission, "Typing must not request microphone access")
        let attachment = XCTAttachment(contentsOfFile: receipt.noteURL)
        attachment.name = "first-note-written-by-real-capture-ui.md"
        attachment.lifetime = .keepAlways
        add(attachment)
        try? FileManager.default.removeItem(at: receipt.noteURL)
        #else
        throw XCTSkip("Simulator-only preview")
        #endif
    }

    func testSubscriptionExpirationRelocksButLifetimeSurvives() async throws {
        let session = try await makeSession()
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        // Buy the way people do. Product.purchase() starts its own StoreKit
        // refresh once the transaction exists. SKTestSession.buyProduct only
        // sends a signal, and StoreKit drops it when a refresh (here, the one
        // for the expiry below) is already running: the purchase then never
        // reaches currentEntitlements, however long the test waits.
        await store.purchase(.individualWeekly)
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(tracker.hasUnlocked, "A subscription must unlock as soon as its purchase returns")
        XCTAssertFalse(tracker.isEligibleForFamilyUpgrade)

        for transaction in session.allTransactions() {
            try session.disableAutoRenewForTransaction(identifier: transaction.identifier)
        }
        try session.expireSubscription(productIdentifier: VoxboardPurchaseProduct.individualWeekly.rawValue)
        // StoreKit publishes subscription expiration asynchronously, and more
        // slowly while the full suite runs; allow up to 15 s.
        for _ in 0..<150 {
            await store.syncCurrentEntitlements()
            if !tracker.hasUnlocked { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        if tracker.hasUnlocked {
            for await result in Transaction.currentEntitlements {
                if case .verified(let transaction) = result {
                    print("[HardPaywallTest] current=\(transaction.productID) expiration=\(String(describing: transaction.expirationDate)) now=\(Date())")
                }
            }
        }
        XCTAssertFalse(tracker.hasUnlocked)
        XCTAssertTrue(tracker.isCaptureAtLimit)

        await store.purchase(.individual)
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(tracker.hasUnlocked)
        XCTAssertTrue(tracker.isEligibleForFamilyUpgrade)

        // The purchase grants lifetime access itself. A new tracker knows only
        // what StoreKit reports, so this proves the entitlement is really there.
        let relaunchedTracker = makeTracker()
        await StoreManager(usageTracker: relaunchedTracker).syncCurrentEntitlements()
        XCTAssertTrue(relaunchedTracker.hasUnlocked)
        XCTAssertTrue(relaunchedTracker.isEligibleForFamilyUpgrade)
    }

    func testPaywallPlanRowsOnScreen() async throws {
        #if targetEnvironment(simulator)
        let hold = ProcessInfo.processInfo.environment["VOX_PAYWALL_PLANS_HOLD"].flatMap(Double.init)
        try XCTSkipUnless(hold != nil, "Set TEST_RUNNER_VOX_PAYWALL_PLANS_HOLD to run")
        // Outside Xcode, SKTestSession has no account, so AppTransaction fails
        // with noAccount and the gate stays on "Checking Purchases…". Mark the
        // legacy classification done for this preview only, then restore it.
        let sharedDefaults = AppConstants.sharedDefaults ?? .standard
        let migrationKey = "v3_verifiedLegacyPaidAccessMigrationDone"
        let previousMigration = sharedDefaults.object(forKey: migrationKey)
        sharedDefaults.set(true, forKey: migrationKey)
        defer {
            if let previousMigration { sharedDefaults.set(previousMigration, forKey: migrationKey) }
            else { sharedDefaults.removeObject(forKey: migrationKey) }
        }
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        XCTAssertTrue(store.isEntitlementStateReady)
        for product in [VoxboardPurchaseProduct.individualYearly, .individualWeekly, .individual] {
            XCTAssertNotNil(store.displayPrice(for: product), "\(product.rawValue) did not load")
        }
        let model = QuickCaptureViewModel(captureRootURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: PaywallView(isAccessGate: true, historyViewModel: model)
            .environment(tracker).environment(store).environment(TranscriptStore()))
        window.windowLevel = .normal + 1
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(600))
        let image = UIGraphicsImageRenderer(bounds: window.bounds).image { _ in
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = "paywall-plans"
        attachment.lifetime = .keepAlways
        add(attachment)
        print("[PaywallPlans] READY")
        try await Task.sleep(for: .seconds(hold ?? 0))
        XCTAssertFalse(tracker.hasUnlocked, "Preview must not buy anything")
        #else
        throw XCTSkip("Simulator-only preview")
        #endif
    }

    // MARK: - Switch to Lifetime (#523)

    /// StoreKit publishes a new entitlement asynchronously, and more slowly on
    /// a busy CI runner: sync until the store reports `expected` (up to 15 s).
    private func syncUntilEntitled(
        _ store: StoreManager,
        to expected: VoxboardPurchaseProduct,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async throws {
        for _ in 0..<150 {
            await store.syncCurrentEntitlements()
            if store.currentEntitlementProducts.contains(expected),
               !expected.isSubscription || store.subscriptionWillAutoRenew != nil { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        XCTFail("\(expected.rawValue) never became an entitlement", file: file, line: line)
    }

    /// A real StoreKit session: a Yearly subscriber is offered Lifetime, and the
    /// renewal state read from `RenewalInfo.willAutoRenew` drives the "Ends"
    /// wording and the post-purchase cancel prompt.
    func testYearlySubscriberSwitchesToLifetimeAndCancelPromptFollowsAutoRenew() async throws {
        let session = try await makeSession()
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individualYearly.rawValue)
        try await syncUntilEntitled(store, to: .individualYearly)
        XCTAssertEqual(store.currentEntitlementProducts, [.individualYearly])
        XCTAssertEqual(store.subscriptionWillAutoRenew, true)
        XCTAssertEqual(SubscriptionDateKind(willAutoRenew: store.subscriptionWillAutoRenew), .renews)
        XCTAssertEqual(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: store.currentEntitlementProducts), .individual)
        XCTAssertTrue(LifetimeCancelPrompt.shouldPrompt(hadSubscription: true, willAutoRenew: store.subscriptionWillAutoRenew))

        let renewalBefore = store.subscriptionWillAutoRenew
        await store.purchase(.individual, context: .settings)
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.currentEntitlementProducts.contains(.individual))
        XCTAssertTrue(tracker.hasUnlocked)
        XCTAssertTrue(LifetimeCancelPrompt.shouldPrompt(hadSubscription: true, willAutoRenew: renewalBefore))
        // A Lifetime owner is not offered another switch.
        XCTAssertNil(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: store.currentEntitlementProducts))
    }

    func testAutoRenewOffShowsEndsAndSkipsTheCancelPromptForTrialAndPaid() async throws {
        let session = try await makeSession()
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        // Trial (the catalog's Yearly has a 7-day trial) and a paid-period
        // product (Weekly) both report the turned-off renewal.
        for product in [VoxboardPurchaseProduct.individualYearly, .individualWeekly] {
            session.clearTransactions()
            try await session.buyProduct(identifier: product.rawValue)
            for transaction in session.allTransactions() {
                try session.disableAutoRenewForTransaction(identifier: transaction.identifier)
            }
            var renews: Bool? = true
            for _ in 0..<50 {
                await store.syncCurrentEntitlements()
                renews = store.subscriptionWillAutoRenew
                if renews == false { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            XCTAssertEqual(renews, false, "\(product.rawValue) should report auto-renew off")
            XCTAssertEqual(SubscriptionDateKind(willAutoRenew: renews), .ends)
            XCTAssertFalse(LifetimeCancelPrompt.shouldPrompt(hadSubscription: true, willAutoRenew: renews))
            XCTAssertEqual(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: store.currentEntitlementProducts), .individual)
        }
    }

    func testFamilySubscriberCanBuyFamilyLifetime() async throws {
        let session = try await makeSession()
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.familyYearly.rawValue)
        try await syncUntilEntitled(store, to: .familyYearly)
        XCTAssertEqual(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: store.currentEntitlementProducts), .family)
        await store.purchase(.family, context: .settings)
        XCTAssertNil(store.errorMessage)
        XCTAssertTrue(store.currentEntitlementProducts.contains(.family))
        XCTAssertNil(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: store.currentEntitlementProducts))
    }

    /// Holds the real Settings screen on screen for the argent test
    /// `ios-storekit-switch-to-lifetime`, with an active Yearly subscription in
    /// a local StoreKit session. Without `TEST_RUNNER_VOX_SWITCH_LIFETIME_HOLD`
    /// it only checks that the offer exists and returns at once.
    func testSwitchToLifetimeSettingsOnScreen() async throws {
        #if targetEnvironment(simulator)
        let hold = ProcessInfo.processInfo.environment["VOX_SWITCH_LIFETIME_HOLD"].flatMap(Double.init) ?? 0
        // Simulators outside Xcode have no account, so mark the legacy
        // classification done for this preview only, then restore it.
        let sharedDefaults = AppConstants.sharedDefaults ?? .standard
        let migrationKey = "v3_verifiedLegacyPaidAccessMigrationDone"
        let previousMigration = sharedDefaults.object(forKey: migrationKey)
        sharedDefaults.set(true, forKey: migrationKey)
        defer {
            if let previousMigration { sharedDefaults.set(previousMigration, forKey: migrationKey) }
            else { sharedDefaults.removeObject(forKey: migrationKey) }
        }
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.prepareForPurchases()
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individualYearly.rawValue)
        try await syncUntilEntitled(store, to: .individualYearly)
        XCTAssertEqual(VoxboardPurchaseProduct.lifetimeSwitchOffer(for: store.currentEntitlementProducts), .individual)
        XCTAssertNotNil(store.displayPrice(for: .individual))
        guard hold > 0 else { return }

        let transcripts = TranscriptStore()
        let viewModel = QuickCaptureViewModel(requestProcessor: CapturePresetRequestProcessor())
        let recorder = PersistentRecorder(
            transcriptStore: transcripts,
            usageTracker: tracker,
            transcriptionService: AppTranscriptionServices.shared,
            captureDraftEventHandler: { _ in false }
        )
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "HardPaywallStoreKitTests.settings.\(UUID().uuidString)"))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: NavigationStack {
            MetaSettingsView(persistentRecorder: recorder, captureToolbarPreferences: CaptureToolbarPreferences(defaults: defaults))
        }
        .environment(tracker).environment(store).environment(ModelManager()).environment(transcripts)
        .environment(viewModel))
        window.windowLevel = .normal + 1
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        print("[SwitchLifetime] READY")
        try await Task.sleep(for: .seconds(hold))
        // The argent test taps the row: the purchase went through the real session.
        XCTAssertTrue(store.currentEntitlementProducts.contains(.individual), "Switch to Lifetime did not buy Lifetime")
        #endif
    }

    /// StoreKit publishes new entitlements asynchronously, so one sync right after a
    /// purchase can miss them; sync until the condition holds (as above for expiry).
    private func syncUntil(_ store: StoreManager, _ condition: () -> Bool) async throws {
        for _ in 0..<50 {
            await store.syncCurrentEntitlements()
            if condition() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func syncUntilOwnsLifetime(_ store: StoreManager) async throws {
        try await syncUntil(store) { store.ownsLifetime }
    }

    /// Both the subscription and Lifetime are visible: the state the cancel flow is due in.
    private func syncUntilLifetimeAndRenewing(_ store: StoreManager) async throws {
        try await syncUntil(store) { store.ownsLifetime && store.renewingSubscription != nil }
    }

    // MARK: - Lifetime buyers must cancel their subscription (#519)

    func testSubscriberBuyingLifetimeIsOfferedTheCancelFlow() async throws {
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        await store.loadProducts()
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individualYearly.rawValue)
        try await syncUntil(store) { store.renewingSubscription != nil }
        XCTAssertNotNil(store.renewingSubscription)
        XCTAssertFalse(store.ownsLifetime)
        XCTAssertTrue(store.warnsAboutSubscription(buying: .individual))
        XCTAssertFalse(store.warnsAboutSubscription(buying: .individualWeekly))
        XCTAssertFalse(store.requestsSubscriptionCancelFlow)

        // Purchase confirmation needs UI that the host can't answer here, so
        // buy through the session, then sync as the purchase flow does.
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individual.rawValue)
        try await syncUntilLifetimeAndRenewing(store)
        XCTAssertTrue(store.ownsLifetime)
        XCTAssertNotNil(store.renewingSubscription, "The subscription keeps renewing, so the cancel flow is due")
        XCTAssertFalse(store.warnsAboutSubscription(buying: .individualWeekly))
        // The purchase path ends in the same `offerCancelFlowIfNeeded()` that Restore calls.
        await store.restorePurchases()
        XCTAssertTrue(store.requestsSubscriptionCancelFlow, "Lifetime with a renewing subscription must request Apple's cancel flow")
    }

    func testRestoreWithLifetimeAndRenewingSubscriptionOffersCancelFlow() async throws {
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let store = StoreManager(usageTracker: makeTracker())
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individualWeekly.rawValue)
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individual.rawValue)
        try await syncUntilLifetimeAndRenewing(store)
        await store.restorePurchases()
        XCTAssertTrue(store.requestsSubscriptionCancelFlow)
    }

    func testLaunchNoticeShowsOnceForLifetimeWithRenewingSubscription() async throws {
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let suite = "LifetimeCancelNotice.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let store = StoreManager(usageTracker: makeTracker())
        store.lifetimeCancelNoticeStore = LifetimeCancelNoticeStore(defaults: defaults)
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individualYearly.rawValue)
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individual.rawValue)
        try await syncUntilLifetimeAndRenewing(store)
        store.evaluateLifetimeCancelNotice()
        XCTAssertTrue(store.showsLifetimeCancelNotice)
        store.dismissLifetimeCancelNotice()
        store.evaluateLifetimeCancelNotice()
        XCTAssertFalse(store.showsLifetimeCancelNotice, "Dismissed notices stay dismissed")
    }

    func testLifetimeOwnerSeesNoSubscriptionOffers() async throws {
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individual.rawValue)
        try await syncUntilOwnsLifetime(store)
        XCTAssertTrue(tracker.purchaseOptions.allSatisfy { !$0.isSubscription })
        XCTAssertEqual(tracker.purchaseOptions, [.familyUpgrade])
        XCTAssertNil(store.renewingSubscription)
    }

    /// Shows the real paywall for a subscriber (Yearly bought). With
    /// TEST_RUNNER_VOX_LIFETIME_CANCEL_HOLD=<seconds> it stays up so the Argent e2e
    /// `ios-lifetime-cancels-subscription-prompt` can buy Lifetime on it; otherwise it just asserts.
    func testSubscriberPaywallOnScreen() async throws {
        let hold = ProcessInfo.processInfo.environment["VOX_LIFETIME_CANCEL_HOLD"].flatMap(Double.init)
        let sharedDefaults = AppConstants.sharedDefaults ?? .standard
        let migrationKey = "v3_verifiedLegacyPaidAccessMigrationDone"
        let previousMigration = sharedDefaults.object(forKey: migrationKey)
        sharedDefaults.set(true, forKey: migrationKey)
        defer {
            if let previousMigration { sharedDefaults.set(previousMigration, forKey: migrationKey) }
            else { sharedDefaults.removeObject(forKey: migrationKey) }
        }
        let session = try await makeSession()
        defer { withExtendedLifetime(session) {} }
        let tracker = makeTracker()
        let store = StoreManager(usageTracker: tracker)
        try await session.buyProduct(identifier: VoxboardPurchaseProduct.individualYearly.rawValue)
        await store.prepareForPurchases()
        let model = QuickCaptureViewModel(captureRootURL: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        let window = UIWindow(windowScene: scene)
        window.frame = scene.coordinateSpace.bounds
        window.rootViewController = UIHostingController(rootView: PaywallView(context: .settings, historyViewModel: model)
            .lifetimeCancelPrompt(storeManager: store)
            .environment(tracker).environment(store).environment(TranscriptStore()))
        window.windowLevel = .normal + 1
        window.makeKeyAndVisible()
        defer { window.isHidden = true }
        XCTAssertTrue(store.warnsAboutSubscription(buying: .individual), "A renewing Yearly subscriber is warned before buying Lifetime")
        print("[LifetimeCancel] READY")
        try await Task.sleep(for: .seconds(hold ?? 0))
    }

    // MARK: - Free notes gate and one-time offer

    private func gate(_ edit: (inout FreeNotesGate) -> Void = { _ in }) -> FreeNotesGate {
        var gate = FreeNotesGate(hasFreeNotesRemaining: false)
        edit(&gate)
        return gate
    }

    func testGateShowsWhenNoFreeNotesAndEmptyComposer() {
        XCTAssertTrue(gate().showsGate)
    }

    func testGateWaitsForOpenNoteFirstSaveRecordingAttachmentAndDraft() {
        XCTAssertFalse(gate { $0.liveNoteIsOpen = true }.showsGate)
        XCTAssertFalse(gate { $0.firstSaveInFlight = true }.showsGate)
        XCTAssertFalse(gate { $0.recordingOrTranscriptPending = true }.showsGate)
        XCTAssertFalse(gate { $0.attachmentFlowOpen = true }.showsGate)
        XCTAssertFalse(gate { $0.draftStartedWithFreeNote = true }.showsGate)
    }

    func testGateAppearsAfterTheNoteClosesAndFreeNotesRemainOpenApp() {
        var held = gate { $0.liveNoteIsOpen = true }
        XCTAssertFalse(held.showsGate)
        held.liveNoteIsOpen = false
        XCTAssertTrue(held.showsGate)
        XCTAssertFalse(gate { $0.hasFreeNotesRemaining = true }.showsGate)
    }

    func testGateKeepsUnfinishedOnboardingEndedAccessAndPaidAsBefore() {
        XCTAssertTrue(gate { $0.introductionCompleted = false; $0.liveNoteIsOpen = true }.showsGate)
        XCTAssertTrue(gate { $0.introductionCompleted = false; $0.hasFreeNotesRemaining = true }.showsGate)
        XCTAssertFalse(gate { $0.hasAccessEnded = true }.showsGate)
        XCTAssertFalse(gate { $0.hasUnlocked = true }.showsGate)
    }

    func testRelaunchShowsNeutralUntilRestoreThenDecides() {
        XCTAssertTrue(gate().showsNeutralWhileRestoring(restoreFinished: false))
        XCTAssertFalse(gate().showsNeutralWhileRestoring(restoreFinished: true))
        XCTAssertFalse(gate { $0.hasFreeNotesRemaining = true }.showsNeutralWhileRestoring(restoreFinished: false))
        XCTAssertFalse(gate { $0.introductionCompleted = false }.showsNeutralWhileRestoring(restoreFinished: false))
        XCTAssertFalse(gate { $0.hasUnlocked = true }.showsNeutralWhileRestoring(restoreFinished: false))
        // Restored note holds the app open; nothing restored shows the gate.
        XCTAssertFalse(gate { $0.liveNoteIsOpen = true }.showsGate)
        XCTAssertTrue(gate().showsGate)
    }

    func testOfferHeldWhileTypingThenPresentedAfterKeyboardHidesAndNeverMarkedWhileHeld() {
        var rules = FreeNoteOfferRules(keyboardUp: true, hasText: true)
        XCTAssertFalse(rules.shouldPresent(pending: true, alreadyShown: false))
        rules.keyboardUp = false
        XCTAssertTrue(rules.shouldPresent(pending: true, alreadyShown: false))
        XCTAssertFalse(rules.shouldPresent(pending: true, alreadyShown: true))
        XCTAssertFalse(rules.shouldPresent(pending: false, alreadyShown: false))
    }

    func testOfferWaitsForAnotherSheetToCloseThenPresentsOnce() {
        var rules = FreeNoteOfferRules()
        var pending = true
        var shown = false
        func tick() -> Bool {
            guard rules.shouldPresent(pending: pending, alreadyShown: shown) else { return false }
            pending = false
            shown = true
            return true
        }
        rules.sheetOpen = true
        XCTAssertFalse(tick())
        XCTAssertTrue(pending && !shown)
        rules.sheetOpen = false
        XCTAssertTrue(tick())
        XCTAssertFalse(tick())
        for held in [FreeNoteOfferRules(recording: true), FreeNoteOfferRules(transcribing: true), FreeNoteOfferRules(saving: true)] {
            XCTAssertFalse(held.isQuiet)
        }
    }

    func testOnboardedNoFreeNotesCoversCaptureInsteadOfReplacingIt() {
        let covered = gate()
        XCTAssertTrue(covered.coversCapture)
        XCTAssertFalse(covered.replacesApp)
        XCTAssertFalse(gate { $0.liveNoteIsOpen = true }.coversCapture)
        let onboarding = gate { $0.introductionCompleted = false }
        XCTAssertTrue(onboarding.replacesApp)
        XCTAssertFalse(onboarding.coversCapture)
        XCTAssertFalse(gate { $0.hasAccessEnded = true }.replacesApp)
        XCTAssertFalse(gate { $0.hasUnlocked = true }.coversCapture)
    }

    func testGateStaysOffBetweenReceiptAndNoteBinding() {
        // Receipt published (free note used), note not yet bound: the first save is still in flight.
        XCTAssertFalse(gate { $0.firstSaveInFlight = true; $0.liveNoteIsOpen = false }.coversCapture)
        XCTAssertFalse(gate { $0.firstSaveInFlight = false; $0.liveNoteIsOpen = true }.coversCapture)
        XCTAssertTrue(gate { $0.firstSaveInFlight = false; $0.liveNoteIsOpen = false }.coversCapture)
    }

    func testOfferBecomesPendingBehindChangelogAndIsPresentedAfterItCloses() {
        var rules = FreeNoteOfferRules(sheetOpen: true) // What's New is up
        XCTAssertFalse(rules.shouldPresent(pending: true, alreadyShown: false))
        rules.sheetOpen = false
        XCTAssertTrue(rules.shouldPresent(pending: true, alreadyShown: false))
    }

    func testFailedInitialLoadStillFinishesTheRestoreState() async {
        let failing = QuickCaptureViewModel(captureRootURL: nil)
        XCTAssertFalse(failing.initialLoadFinished)
        await failing.load()
        XCTAssertTrue(failing.initialLoadFinished)
        // With no free notes and nothing restored, the gate decides once the load ended.
        XCTAssertFalse(gate().showsNeutralWhileRestoring(restoreFinished: failing.initialLoadFinished))
        XCTAssertTrue(gate().coversCapture)
    }
}
