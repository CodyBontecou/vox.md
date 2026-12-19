import AVFoundation
import XCTest
import VoxboardShared
@testable import Voxboard

/// Anonymous setup counts (docs/analytics/app-milestones.md).
@MainActor
final class AppMilestoneRecorderTests: XCTestCase {
    private final class SentBodies {
        var bodies: [Data] = []
        var statuses: [Int?] = []
        func next() -> Int? { statuses.isEmpty ? 204 : statuses.removeFirst() }
    }

    private func makeRecorder(
        delivery: AppMilestoneRecorder.Delivery = .production,
        version: String? = "3.2.1",
        platform: String = "ios",
        state: AppMilestoneState = AppMilestoneState(),
        region: AppMilestoneRegionRule? = .optOut,
        lookup: AppMilestoneRegionLookup? = nil,
        sent: SentBodies = SentBodies()
    ) -> (AppMilestoneRecorder, InMemoryAppMilestoneStateStore) {
        let store = InMemoryAppMilestoneStateStore(state)
        let recorder = AppMilestoneRecorder(
            delivery: delivery,
            version: version,
            platform: platform,
            store: store,
            sender: { body in
                sent.bodies.append(body)
                return sent.next()
            },
            regionLookup: lookup,
            regionOverride: lookup == nil ? region : nil
        )
        return (recorder, store)
    }

    // MARK: Consent

    func testConsentBasisForEveryRegionAndChoice() {
        let rules: [AppMilestoneRegionRule?] = [.optOut, .optIn, nil]
        for rule in rules {
            XCTAssertEqual(AppMilestoneConsent.basis(rule: rule, choice: .allowed), "explicit")
            XCTAssertNil(AppMilestoneConsent.basis(rule: rule, choice: .declined))
        }
        XCTAssertEqual(AppMilestoneConsent.basis(rule: .optOut, choice: .undecided), "default")
        XCTAssertNil(AppMilestoneConsent.basis(rule: .optIn, choice: .undecided))
        // An unknown region (failed lookup) is opt-in.
        XCTAssertNil(AppMilestoneConsent.basis(rule: nil, choice: .undecided))
    }

    func testWelcomePresentation() {
        XCTAssertEqual(AppMilestoneConsent.welcome(rule: .optOut, regionResolved: true, choice: .undecided), .notice)
        XCTAssertEqual(AppMilestoneConsent.welcome(rule: .optIn, regionResolved: true, choice: .undecided), .prompt)
        XCTAssertEqual(AppMilestoneConsent.welcome(rule: nil, regionResolved: true, choice: .undecided), .prompt)
        XCTAssertEqual(AppMilestoneConsent.welcome(rule: nil, regionResolved: false, choice: .undecided), .none)
        XCTAssertEqual(AppMilestoneConsent.welcome(rule: .optIn, regionResolved: true, choice: .allowed), .none)
        XCTAssertEqual(AppMilestoneConsent.welcome(rule: .optOut, regionResolved: true, choice: .declined), .none)
    }

    func testRegionResponseParsing() {
        XCTAssertEqual(AppMilestoneRegionRule.parse(Data(#"{"rule":"opt-in"}"#.utf8)), .optIn)
        XCTAssertEqual(AppMilestoneRegionRule.parse(Data(#"{"rule":"opt-out"}"#.utf8)), .optOut)
        XCTAssertNil(AppMilestoneRegionRule.parse(Data(#"{"rule":"maybe"}"#.utf8)))
        XCTAssertNil(AppMilestoneRegionRule.parse(Data("not json".utf8)))
    }

    func testOptInRegionRecordsNothingUntilAllow() async {
        let sent = SentBodies()
        let (recorder, _) = makeRecorder(region: .optIn, sent: sent)
        XCTAssertFalse(recorder.isSharing)
        XCTAssertEqual(recorder.welcomePresentation, .prompt)
        recorder.record(.onboardingStep, "welcome")
        XCTAssertTrue(recorder.pendingEvents.isEmpty)
        XCTAssertTrue(recorder.recordedKeys.isEmpty)

        recorder.allow()
        XCTAssertEqual(recorder.consentBasis, "explicit")
        XCTAssertEqual(recorder.welcomePresentation, .none)
        recorder.record(.onboardingStep, "welcome")
        XCTAssertEqual(recorder.pendingEvents, [AppMilestoneEvent(.onboardingStep, "welcome")])
        await recorder.flush()
        XCTAssertEqual(sent.bodies.count, 1)
    }

    func testOptOutRegionSharesByDefault() {
        let (recorder, _) = makeRecorder(region: .optOut)
        XCTAssertEqual(recorder.consentBasis, "default")
        XCTAssertEqual(recorder.welcomePresentation, .notice)
        recorder.record(.onboardingStep, "welcome")
        XCTAssertEqual(recorder.pendingEvents.count, 1)
    }

    func testDeclineClearsQueueAndStopsRecording() {
        let (recorder, store) = makeRecorder(region: .optOut)
        recorder.record(.onboardingStep, "welcome")
        XCTAssertEqual(recorder.pendingEvents.count, 1)
        recorder.decline()
        XCTAssertTrue(recorder.pendingEvents.isEmpty)
        XCTAssertEqual(store.state.choice, .declined)
        XCTAssertTrue(store.state.queue.isEmpty)
        recorder.record(.onboardingStep, "setup")
        XCTAssertTrue(recorder.pendingEvents.isEmpty)
        // Turning it back on in Settings is an explicit choice.
        recorder.setSharing(true)
        XCTAssertEqual(recorder.consentBasis, "explicit")
    }

    func testMilestonesReachedDuringRegionLookupFollowTheAnswer() async {
        let (optOut, _) = makeRecorder(lookup: { .optOut })
        optOut.record(.onboardingStep, "welcome")
        XCTAssertTrue(optOut.pendingEvents.isEmpty)
        await optOut.resolveRegionIfNeeded()
        XCTAssertEqual(optOut.pendingEvents, [AppMilestoneEvent(.onboardingStep, "welcome")])

        let (optIn, _) = makeRecorder(lookup: { .optIn })
        optIn.record(.onboardingStep, "welcome")
        await optIn.resolveRegionIfNeeded()
        XCTAssertTrue(optIn.pendingEvents.isEmpty)

        let (failed, store) = makeRecorder(lookup: { nil })
        failed.record(.onboardingStep, "welcome")
        await failed.resolveRegionIfNeeded()
        XCTAssertTrue(failed.pendingEvents.isEmpty)
        XCTAssertEqual(failed.welcomePresentation, .prompt)
        // A failed lookup is not cached, so the next launch asks again.
        XCTAssertNil(store.state.regionRule)
        var askedAgain = false
        let relaunched = AppMilestoneRecorder(delivery: .production, version: "3.2", store: store,
                                              regionLookup: { askedAgain = true; return .optOut })
        await relaunched.resolveRegionIfNeeded()
        XCTAssertTrue(askedAgain)
        XCTAssertEqual(relaunched.consentBasis, "default")
    }

    func testSuccessfulRegionLookupIsCached() async {
        let (recorder, store) = makeRecorder(lookup: { .optIn })
        await recorder.resolveRegionIfNeeded()
        XCTAssertEqual(store.state.regionRule, .optIn)
        let reloaded = AppMilestoneRecorder(delivery: .production, version: "3.2", store: store,
                                            regionLookup: { XCTFail("asked again"); return nil })
        await reloaded.resolveRegionIfNeeded()
        XCTAssertEqual(reloaded.regionRule, .optIn)
    }

    func testNoRegionAndNoLookupRecordsNothing() {
        // Debug builds without -VoxAnalyticsRegion: undecided, nothing shown, nothing kept.
        let store = InMemoryAppMilestoneStateStore()
        let recorder = AppMilestoneRecorder(delivery: .logOnly, version: "3.2", store: store)
        XCTAssertEqual(recorder.welcomePresentation, .none)
        recorder.record(.onboardingStep, "welcome")
        XCTAssertTrue(recorder.pendingEvents.isEmpty)
        recorder.allow()
        recorder.record(.onboardingStep, "welcome")
        XCTAssertEqual(recorder.pendingEvents.count, 1)
    }

    // MARK: Once per install and queue

    func testEachPairIsRecordedOncePerInstall() async {
        let sent = SentBodies()
        let (recorder, store) = makeRecorder(sent: sent)
        recorder.record(.paywallView, "onboarding")
        recorder.record(.paywallView, "onboarding")
        recorder.record(.paywallView, "settings")
        XCTAssertEqual(recorder.pendingEvents.count, 2)
        await recorder.flush()
        XCTAssertTrue(recorder.pendingEvents.isEmpty)

        recorder.record(.paywallView, "onboarding")
        XCTAssertTrue(recorder.pendingEvents.isEmpty)
        // A new launch reads the same install state.
        let relaunched = AppMilestoneRecorder(delivery: .production, version: "3.2.1", store: store, regionOverride: .optOut)
        relaunched.record(.paywallView, "onboarding")
        XCTAssertTrue(relaunched.pendingEvents.isEmpty)
        XCTAssertEqual(store.state.recorded, ["paywall_view|onboarding", "paywall_view|settings"])
    }

    func testQueueIsCappedAtFifty() {
        var state = AppMilestoneState()
        state.queue = (0..<AppMilestoneRecorder.queueLimit).map { AppMilestoneEvent(name: "synthetic", label: "\($0)") }
        let (recorder, _) = makeRecorder(state: state)
        recorder.record(.firstCapture)
        XCTAssertEqual(recorder.pendingEvents.count, 50)
        // Not marked as recorded, so it can still be counted once the queue drains.
        XCTAssertFalse(recorder.recordedKeys.contains("first_capture|"))
    }

    func testUnknownPairsAreNotAllowed() {
        XCTAssertTrue(AppMilestoneEvent(.firstCapture).isAllowed)
        XCTAssertTrue(AppMilestoneEvent(.microphoneAccess, "granted").isAllowed)
        XCTAssertTrue(AppMilestoneEvent(.purchaseDone, "restored").isAllowed)
        XCTAssertFalse(AppMilestoneEvent(.paywallTap, "restored").isAllowed)
        XCTAssertFalse(AppMilestoneEvent(.firstCapture, "x").isAllowed)
        XCTAssertFalse(AppMilestoneEvent(.onboardingStep, "plans").isAllowed)
        XCTAssertFalse(AppMilestoneEvent(name: "install", label: "").isAllowed)
    }

    func testEveryContractNameAndLabelMatchesTheWireFormat() {
        for name in AppMilestoneName.allCases {
            XCTAssertNotNil(name.rawValue.range(of: #"^[a-z][a-z0-9_]{0,39}$"#, options: .regularExpression), name.rawValue)
            XCTAssertFalse(name.allowedLabels.isEmpty, name.rawValue)
            for label in name.allowedLabels {
                XCTAssertNotNil(label.range(of: #"^[a-z0-9_]{0,40}$"#, options: .regularExpression), label)
            }
        }
    }

    // MARK: Delivery

    func testPayloadHasExactlyTheContractKeys() async throws {
        let sent = SentBodies()
        let (recorder, _) = makeRecorder(version: "3.2", sent: sent)
        recorder.record(.onboardingStep, "setup")
        recorder.record(.firstCapture)
        await recorder.flush()

        let body = try XCTUnwrap(sent.bodies.first)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: body) as? [String: Any])
        XCTAssertEqual(Set(json.keys), ["consent", "platform", "version", "events"])
        XCTAssertEqual(json["consent"] as? String, "default")
        XCTAssertEqual(json["platform"] as? String, "ios")
        XCTAssertEqual(json["version"] as? String, "3.2")
        let events = try XCTUnwrap(json["events"] as? [[String: Any]])
        XCTAssertEqual(events.count, 2)
        for event in events { XCTAssertEqual(Set(event.keys), ["name", "label"]) }
        XCTAssertEqual(events[0]["name"] as? String, "onboarding_step")
        XCTAssertEqual(events[0]["label"] as? String, "setup")
        XCTAssertEqual(events[1]["name"] as? String, "first_capture")
        XCTAssertEqual(events[1]["label"] as? String, "")
        XCTAssertLessThanOrEqual(body.count, 4000)
    }

    func testMacPlatformAndExplicitConsent() async throws {
        let sent = SentBodies()
        let (recorder, _) = makeRecorder(platform: "macos", region: .optIn, sent: sent)
        recorder.allow()
        recorder.record(.firstRunSetup, "finished")
        await recorder.flush()
        let payload = try JSONDecoder().decode(AppMilestonePayload.self, from: XCTUnwrap(sent.bodies.first))
        XCTAssertEqual(payload.platform, "macos")
        XCTAssertEqual(payload.consent, "explicit")
    }

    func testResponseHandling() async {
        let sent = SentBodies()
        let (recorder, _) = makeRecorder(sent: sent)
        recorder.record(.onboardingStep, "welcome")

        sent.statuses = [500]
        await recorder.flush()
        XCTAssertEqual(recorder.pendingEvents.count, 1, "server error keeps the queue")

        sent.statuses = [nil]
        await recorder.flush()
        XCTAssertEqual(recorder.pendingEvents.count, 1, "no response keeps the queue")

        sent.statuses = [400]
        await recorder.flush()
        XCTAssertTrue(recorder.pendingEvents.isEmpty, "400 drops the batch")

        recorder.record(.onboardingStep, "setup")
        sent.statuses = [204]
        await recorder.flush()
        XCTAssertTrue(recorder.pendingEvents.isEmpty, "204 clears the batch")
        XCTAssertEqual(sent.bodies.count, 4)
    }

    func testBatchesHoldAtMostTwentyEvents() async throws {
        var state = AppMilestoneState()
        state.queue = (0..<25).map { AppMilestoneEvent(name: "synthetic", label: "\($0)") }
        let sent = SentBodies()
        let (recorder, _) = makeRecorder(state: state, sent: sent)
        await recorder.flush()
        XCTAssertEqual(sent.bodies.count, 2)
        let first = try JSONDecoder().decode(AppMilestonePayload.self, from: sent.bodies[0])
        let second = try JSONDecoder().decode(AppMilestonePayload.self, from: sent.bodies[1])
        XCTAssertEqual(first.events.count, 20)
        XCTAssertEqual(second.events.count, 5)
        XCTAssertTrue(recorder.pendingEvents.isEmpty)
    }

    func testSuffixedVersionIsNeverSent() async {
        let sent = SentBodies()
        let (recorder, _) = makeRecorder(version: "3.2.1-e2e", sent: sent)
        recorder.record(.onboardingStep, "welcome")
        await recorder.flush()
        XCTAssertTrue(sent.bodies.isEmpty)
        XCTAssertTrue(recorder.pendingEvents.isEmpty)
    }

    func testLogOnlyDeliveryNeverCallsTheSender() async {
        let sent = SentBodies()
        let (recorder, _) = makeRecorder(delivery: .logOnly, sent: sent)
        recorder.record(.onboardingStep, "welcome")
        await recorder.flush()
        XCTAssertTrue(sent.bodies.isEmpty)
        XCTAssertEqual(recorder.lastLoggedPayload?.events, [AppMilestoneEvent(.onboardingStep, "welcome")])
        XCTAssertTrue(recorder.pendingEvents.isEmpty)
    }

    func testDisabledDeliveryRecordsNothing() async {
        let sent = SentBodies()
        let (recorder, store) = makeRecorder(delivery: .disabled, sent: sent)
        recorder.record(.onboardingStep, "welcome")
        recorder.allow()
        recorder.noteAppDidBecomeActive()
        await recorder.flush()
        XCTAssertTrue(sent.bodies.isEmpty)
        XCTAssertEqual(store.state, AppMilestoneState())
        XCTAssertEqual(recorder.welcomePresentation, .none)
    }

    func testUnitTestProcessIsDetectedAndTheSharedRecorderIsDisabled() {
        XCTAssertTrue(AppMilestoneRecorder.isUnitTestProcess)
        XCTAssertEqual(AppMilestoneRecorder.shared.delivery, .disabled)
    }

    func testVersionFilter() {
        XCTAssertEqual(AppMilestoneLabels.sendableVersion("3.2"), "3.2")
        XCTAssertEqual(AppMilestoneLabels.sendableVersion("3.2.1"), "3.2.1")
        XCTAssertEqual(AppMilestoneLabels.sendableVersion("100.200.300"), "100.200.300")
        for bad in ["3", "3.2.1.4", "3.2-e2e", "3.2.1-debug", "v3.2", "1000.1", "3.2 ", "", "3..2"] {
            XCTAssertNil(AppMilestoneLabels.sendableVersion(bad), bad)
        }
        XCTAssertNil(AppMilestoneLabels.sendableVersion(nil))
    }

    // MARK: Storage

    func testFileStoreRoundTripsAndIsExcludedFromBackup() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AppMilestoneTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = FileAppMilestoneStateStore(directory: directory)
        XCTAssertEqual(store.load(), AppMilestoneState())

        var state = AppMilestoneState()
        state.regionRule = .optOut
        state.choice = .allowed
        state.recorded = ["first_capture|"]
        state.queue = [AppMilestoneEvent(.firstCapture)]
        store.save(state)
        XCTAssertEqual(FileAppMilestoneStateStore(directory: directory).load(), state)

        let values = try directory.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        let fileValues = try store.fileURL.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(fileValues.isExcludedFromBackup, true)
    }

    // MARK: Label mappings

    func testPaywallContextLabels() {
        let expected: [PaywallContext: String] = [
            .onboarding: "onboarding",
            .usageMeter: "limit",
            .limit: "limit",
            .recording: "limit",
            .captureLimit: "limit",
            .settings: "settings",
            .keyboard: "other",
            .widget: "other",
            .restore: "other",
            .unknown: "other",
        ]
        XCTAssertEqual(Set(expected.keys), Set(PaywallContext.allCases))
        for (context, label) in expected {
            XCTAssertEqual(AppMilestoneLabels.paywallView(context), label, context.rawValue)
            XCTAssertTrue(AppMilestoneEvent(.paywallView, label).isAllowed)
        }
    }

    func testPlanLabels() {
        let expected: [VoxboardPurchaseProduct: String] = [
            .individualWeekly: "weekly",
            .individualYearly: "yearly",
            .individual: "lifetime",
            .familyWeekly: "family_weekly",
            .familyYearly: "family_yearly",
            .family: "family_lifetime",
            .familyUpgrade: "family_upgrade",
        ]
        XCTAssertEqual(Set(expected.keys), Set(VoxboardPurchaseProduct.allCases))
        for (product, label) in expected {
            XCTAssertEqual(AppMilestoneLabels.plan(product), label)
            XCTAssertTrue(AppMilestoneEvent(.paywallTap, label).isAllowed)
            XCTAssertTrue(AppMilestoneEvent(.purchaseDone, label).isAllowed)
        }
    }

    func testMicrophoneLabels() {
        XCTAssertEqual(AppMilestoneLabels.microphone(.authorized), "granted")
        XCTAssertEqual(AppMilestoneLabels.microphone(.denied), "denied")
        XCTAssertEqual(AppMilestoneLabels.microphone(.restricted), "denied")
        XCTAssertNil(AppMilestoneLabels.microphone(.notDetermined))
    }
}
