import AppIntents
import Combine
import SwiftUI
import VoxboardShared

@main
struct VoxboardApp: App {
    #if DEBUG
    private static let runtimeQueueValidationArgument = "--runtime-queue-validation"
    private static let storeKitTestHostArgument = "--storekit-test-host"
    #endif

    @UIApplicationDelegateAdaptor(VoxboardAppDelegate.self) private var appDelegate

    @State private var modelManager = ModelManager()
    @State private var transcriptStore = TranscriptStore()
    @State private var persistentRecorder: PersistentRecorder
    @State private var watchRecordingPipeline: WatchRecordingPipeline
    @State private var usageTracker = UsageTracker()
    @AppStorage(Thoughtful.introductionKey) private var introductionCompleted = false
    /// Decides the required plans and the one-time offer; views feed it inputs.
    @State private var freeNotes: FreeNotesCoordinator
    /// The composer holds a draft that was started while a free note was left.
    @State private var draftStartedWithFreeNote = false
    @State private var storeManager: StoreManager
    @State private var quickCaptureViewModel: QuickCaptureViewModel
    @State private var rootDestination: RootDestination = .capture
    @State private var defersCaptureInputFocusForReleaseNotes = VoxboardReleaseNotes.shouldPresentCurrentVersion

    /// Set to true when the app is opened via the keyboard's "Open" button.
    /// Capture's inline recording controls consume this launch request.
    @State private var pendingKeyboardLaunch = false

    /// Set to true when the app is opened via the lock screen widget.
    /// Capture's inline recording controls consume this one-shot request.
    @State private var pendingWidgetRecord = false
    /// A shared Route link waiting for confirmation (#300).
    @State private var routeImport: RouteImportRequest?
    @State private var routeImportError: String?

    init() {
        RetiredAnalyticsCleanup.run()
        if let defaults = AppConstants.sharedDefaults { RetiredAnalyticsCleanup.run(defaults: defaults) }
        #if DEBUG
        DebugSelfie.install()
        // Store screenshots: start every launch from a clean, unseeded state.
        ScreenshotReset.applyIfRequested()
        // QA: `--changelog-last-seen <version>` simulates an update for What's New.
        VoxboardReleaseNotes.applyDebugLaunchOverrides()
        _defersCaptureInputFocusForReleaseNotes = State(
            initialValue: VoxboardReleaseNotes.shouldPresentCurrentVersion
        )
        #endif

        // Reconcile AppleLanguages with any stored in-app language override
        // before the first view resolves localized strings. The system pins
        // the launch language at process spawn, so a new selection applies
        // on the next launch; this also repairs drift between the shared
        // override and the app's standard defaults (e.g. after an update).
        AppLanguagePreference.applyAtLaunch()
        SentCaptureUndo.discardAbandonedAudioCache(
            captureRootURL: AppConstants.captureDirectoryURL
        )

        // BGTaskScheduler registration must complete before launch finishes.
        CaptureInboxBackgroundDrain.register()

        if #available(iOS 18.0, *) {
            VoxboardShortcutsProvider.updateAppShortcutParameters()
        }

        let store = TranscriptStore()
        let usage = UsageTracker()
        let storeMan = StoreManager(usageTracker: usage)
        _transcriptStore = State(initialValue: store)
        _usageTracker = State(initialValue: usage)
        _storeManager = State(initialValue: storeMan)

        let shouldStartPendingWidgetRecord = AppConstants.sharedDefaults?.bool(forKey: AppConstants.pendingWidgetRecordKey) == true
            && AppConstants.lockScreenQuickRecordEnabled
        _pendingWidgetRecord = State(initialValue: shouldStartPendingWidgetRecord)
        if shouldStartPendingWidgetRecord {
            AppConstants.sharedDefaults?.set(false, forKey: AppConstants.pendingWidgetRecordKey)
        }

        // Inject on supported OS versions; the adapter checks device and model
        // readiness on every request, including after assets finish downloading.
        let enricher: TranscriptEnricher?
        if #available(iOS 26, *) {
            enricher = TranscriptEnricher(backend: FoundationModelsBackend())
        } else {
            enricher = nil
        }

        let speakerDiarizationService = SpeakerDiarizationService()
        let captureRequestProcessor = CapturePresetRequestProcessor(
            textProcessor: enricher.map { EnrichedCapturePresetTextProcessor(enricher: $0) },
            imageDescriber: OnDeviceImageSupport.makeDescriber()
        )
        let captureViewModel = QuickCaptureViewModel(requestProcessor: captureRequestProcessor)
        // Live Notes: the iOS composer saves into the preset's file and keeps editing it.
        // Starts in the mode the Autosave setting asks for, before any capture input
        // (Watch recordings, parked transcripts) can arrive. With Autosave off, load
        // closes a note still bound from an earlier run instead of restoring it.
        captureViewModel.liveNotesSupported = true
        captureViewModel.liveNotesEnabled =
            UserDefaults.standard.object(forKey: CapturePreferenceKeys.autosave) as? Bool ?? true
        _quickCaptureViewModel = State(initialValue: captureViewModel)
        let coordinator = FreeNotesCoordinator(
            offerShown: AppConstants.sharedDefaults?.bool(forKey: Self.freeNotesOfferShownKey) ?? false,
            markShown: { AppConstants.sharedDefaults?.set($0, forKey: Self.freeNotesOfferShownKey) }
        )
        // Decided from the first frame, so a relaunch never flashes Capture before the cover.
        coordinator.update {
            $0.applyApp(FreeNotesInputs.app(
                usage: usage,
                introductionCompleted: UserDefaults.standard.bool(forKey: Thoughtful.introductionKey),
                model: captureViewModel, draftStartedWithFreeNote: false,
                releaseNotesOpen: VoxboardReleaseNotes.shouldPresentCurrentVersion
            ))
        }
        _freeNotes = State(initialValue: coordinator)

        #if DEBUG
        ReviewPromptManager.shared.applyDebugSeedIfRequested()
        if let destination = RootDestination.localizationScreenshotDestination {
            _rootDestination = State(initialValue: destination)
        }
        if RootDestination.localizationScreenshotStory != nil {
            _defersCaptureInputFocusForReleaseNotes = State(initialValue: true)
        }
        #endif

        let recorder = PersistentRecorder(
            transcriptStore: store,
            usageTracker: usage,
            transcriptionService: AppTranscriptionServices.shared,
            speakerDiarizationService: speakerDiarizationService,
            captureDraftEventHandler: { [weak captureViewModel] event in
                guard let captureViewModel else { return false }
                return await CaptureDraftRecordingEventDelivery.deliver(event, to: captureViewModel)
            },
            transcriptEnricher: enricher
        )
        _persistentRecorder = State(initialValue: recorder)

        #if DEBUG
        recorder.configureLocalizationScreenshot(
            story: RootDestination.localizationScreenshotStory
        )
        #endif

        let watchPipeline = WatchRecordingPipeline(
            transcriptStore: store,
            usageTracker: usage,
            transcriptionService: AppTranscriptionServices.shared,
            speakerDiarizationService: speakerDiarizationService,
            transcriptEnricher: enricher
        )
        watchPipeline.configure(recorder: recorder)
        _watchRecordingPipeline = State(initialValue: watchPipeline)
        captureViewModel.configureCaptureRouteOwnership(
            { [weak recorder, weak watchPipeline] in
                recorder?.ownsCaptureRoute == true || watchPipeline?.isProcessing == true
            },
            presetSelectionIsBlocked: { [weak recorder] in
                recorder?.blocksCapturePresetSelection == true
            },
            draftRecordingIsBlocked: { [weak recorder, weak watchPipeline] in
                recorder?.canStartAppRecording != true || watchPipeline?.isProcessing == true
            }
        )
        recorder.recordingQueue.onDiscard = { [weak captureViewModel] job in
            guard let sessionID = job.liveSessionID else { return }
            captureViewModel?.forgetClosedNoteTake(sessionID: sessionID)
        }
        WatchRecordingController.shared.configure(
            recorder: recorder,
            usageTracker: usage,
            watchPipeline: watchPipeline
        )
    }

    @Environment(\.scenePhase) private var scenePhase
    #if DEBUG
    @State private var debugShowsPaywall = ProcessInfo.processInfo.arguments.contains("-VoxDebugShowPaywall")
    #endif

    /// Handles transcription requests from the keyboard extension (legacy IPC flow).
    private let transcriptionServer = TranscriptionServer(
        transcriptionService: AppTranscriptionServices.shared
    )

    @ViewBuilder
    private var rootContent: some View {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(Self.runtimeQueueValidationArgument) {
            NavigationStack {
                RecordingQueueView(
                    queue: persistentRecorder.recordingQueue,
                    recoveryPresets: CapturePresetStore.loadFlows()
                )
            }
        } else {
            standardRootContent
        }
        #else
        standardRootContent
        #endif
    }

    @ViewBuilder
    private var standardRootContent: some View {
        // First run (never had access): onboarding, then the app with its free
        // notes; the plans are offered after the first saved note, and gate
        // the app once the free notes are used. After a trial or subscription
        // ends, the app opens read-only instead: the Library stays readable,
        // Speak is locked, "See plans" opens the paywall (EmptyStates C).
        if gateIsDisabledForScreenshots {
            unlockedRootContent
        } else if freeNotes.replacesApp {
            // Unfinished onboarding, as on the default branch.
            PaywallView(context: .onboarding, isAccessGate: true, historyViewModel: quickCaptureViewModel, includesOnboarding: true)
        } else {
            // Capture stays mounted and owns its load; with no free notes left the
            // required plans are a layer over it, only once no note is being written.
            ZStack {
                unlockedRootContent
                    .allowsHitTesting(!freeNotes.coversCapture)
                    .accessibilityHidden(freeNotes.coversCapture)
                if freeNotes.showsNeutral {
                    // Relaunch with no free notes left: wait for Capture's load to restore an open note.
                    Color(uiColor: .systemBackground)
                        .ignoresSafeArea()
                        .task {
                            // A load that never reports must not leave this up for good.
                            try? await Task.sleep(for: .seconds(8))
                            freeNotes.update { $0.initialLoadFinished = true }
                        }
                } else if freeNotes.showsRequiredPlans {
                    PaywallView(context: .onboarding, isAccessGate: true, historyViewModel: quickCaptureViewModel, includesOnboarding: true)
                        .background(Color(uiColor: .systemBackground).ignoresSafeArea())
                }
            }
            .onChange(of: freeNotes.coversCapture) { _, covered in
                if covered {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            }
        }
    }

    private static let freeNotesOfferShownKey = "vox.freeNotesOfferShown.v1"

    private var gateIsDisabledForScreenshots: Bool {
        #if DEBUG
        // Screenshot launches render the workspace without granting or persisting
        // purchase access. Release builds always use the real entitlement gate.
        return RootDestination.localizationScreenshotStory != nil
        #else
        return false
        #endif
    }

    /// The app-owned inputs of the free-notes decisions, read fresh from their sources.
    private var freeNotesAppInputs: FreeNotesInputs {
        .app(
            usage: usageTracker, introductionCompleted: introductionCompleted,
            model: quickCaptureViewModel, draftStartedWithFreeNote: draftStartedWithFreeNote,
            releaseNotesOpen: defersCaptureInputFocusForReleaseNotes
        )
    }

    private var showsPurchaseGate: Bool {
        !gateIsDisabledForScreenshots && (freeNotes.replacesApp || freeNotes.showsRequiredPlans)
    }

    private var unlockedRootContent: some View {
        RootView(
            persistentRecorder: persistentRecorder,
            quickCaptureViewModel: quickCaptureViewModel,
            rootDestination: $rootDestination,
            pendingKeyboardLaunch: $pendingKeyboardLaunch,
            pendingWidgetRecord: $pendingWidgetRecord
        )
        .voxboardReleaseNotesSheet {
            defersCaptureInputFocusForReleaseNotes = false
        }
        .onReceive(NotificationCenter.default.publisher(for: PortableRouteImportStore.pendingPayloadDidChange)) { _ in
            // A described Route (Shortcuts, #501) arrives after the app is already in front.
            consumePendingRouteImportIfNeeded()
        }
        .sheet(item: $routeImport, onDismiss: {
            Task { await quickCaptureViewModel.handleImportSheetDismissed() }
        }) { request in
            RouteImportSheet(request: request) { presetID in
                await quickCaptureViewModel.selectImportedRoute(presetID)
            }
        }
        .alert("Route Link Can't Be Opened", isPresented: Binding(
            get: { routeImportError != nil },
            set: { if !$0 { routeImportError = nil } }
        )) {
            Button("OK", role: .cancel) { routeImportError = nil }
        } message: {
            Text(routeImportError ?? "")
        }
    }

    var body: some Scene {
        WindowGroup {
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains(Self.storeKitTestHostArgument) {
                // Let SKTestSession initialize before any StoreKit 2 calls.
                // Tests render the real paywall in their own host windows.
                Color.clear
            } else {
                // Debug only: ScrawlKit (Voxboard/DebugTools/ScrawlKit). Inert until the phone is
                // paired with `scrawl link --scheme voxboard`; then a three-finger long press
                // records the app with narration and ink and sends it to Scrawl on the Mac.
                applicationContent
                    .scrawl()
            }
            #else
            applicationContent
            #endif
        }
        .onChange(of: scenePhase) { _, phase in
            #if DEBUG
            guard !ProcessInfo.processInfo.arguments.contains(Self.storeKitTestHostArgument) else { return }
            #endif
            updateIdleTimer(for: phase)
            // Anonymous setup counts (docs/analytics/app-milestones.md): the first
            // activation resolves the region and sends what an earlier launch left;
            // going to the background sends the rest.
            switch phase {
            case .active:
                AppMilestoneRecorder.shared.noteAppDidBecomeActive()
                Task { await AppMilestoneRecorder.shared.start() }
            case .background:
                Task { await AppMilestoneRecorder.shared.flush() }
            default:
                break
            }
            if phase == .active {
                transcriptionServer.checkForPendingRequest()
                usageTracker.reload()
                // Pins may have changed in the keyboard or another process.
                CaptureToolbarPreferences.shared.reloadSharedPins()

                consumePendingWidgetRecordIfNeeded()
                consumePendingQuickCaptureOpenIfNeeded()
                consumePendingRouteImportIfNeeded()
                Task {
                    await storeManager.syncCurrentEntitlements()
                    usageTracker.reload()
                    watchRecordingPipeline.resume()
                    persistentRecorder.resumeRecordingQueue()
                    await quickCaptureViewModel.processPendingInbox()
                    watchRecordingPipeline.resume()
                    // Summaries that couldn't run at delivery (offline
                    // processing) are added under their notes once possible.
                    await persistentRecorder.processPendingRouteSummaries()
                }
                // Re-check listening state — if the user enabled auto-listen
                // but the engine stopped (e.g. audio interruption), restart it.
                if AppConstants.sharedDefaults?.bool(forKey: AppConstants.autoListenEnabledKey) == true,
                   !persistentRecorder.isListening {
                    persistentRecorder.startListening()
                }
            } else if phase == .background {
                // Queue a capture-inbox drain so undelivered captures retry
                // while the app is backgrounded instead of waiting for the
                // next foreground (#11).
                CaptureInboxBackgroundDrain.schedule()
            }
        }
    }

    private var applicationContent: some View {
        rootContent
        // `onboarding_done`: the first-run access gate opened (purchase, restore or beta access).
        // Finishing onboarding into the free notes also opens it, but isn't that milestone.
        .onAppear { freeNotes.update { $0.applyApp(freeNotesAppInputs) } }
        .onChange(of: freeNotesAppInputs) { _, inputs in freeNotes.update { $0.applyApp(inputs) } }
        .onChange(of: scenePhase) { _, phase in
            // Foregrounding re-checks a held offer.
            if phase == .active { freeNotes.reevaluateOffer() }
        }
        .environment(\.freeNotesCoordinator, freeNotes)
        .onChange(of: quickCaptureViewModel.hasDurableCaptureContent) { _, hasContent in
            // Started while a free note was left: keep the note open past the last one.
            draftStartedWithFreeNote = hasContent && usageTracker.hasFreeNotesRemaining
        }
        .onChange(of: showsPurchaseGate) { wasGated, isGated in
            guard wasGated && !isGated else { return }
            if usageTracker.hasUnlocked { AppMilestoneRecorder.shared.recordAndFlush(.onboardingDone) }
            // A Route link opened during onboarding is imported once the app opens (#300).
            consumePendingRouteImportIfNeeded()
        }
        .earlySupporterUnlockBanner(isPresented: Bindable(storeManager).showsEarlySupporterUnlock)
        .lifetimeCancelPrompt(storeManager: storeManager)
        .tint(Geist.tint)
        .toggleStyle(GeistSwitchToggleStyle())
        #if DEBUG
        // QA: `--force-appearance dark|light` pins the color scheme (e2e light/dark runs).
        .preferredColorScheme(VoxboardReleaseNotes.debugForcedColorScheme)
        #endif
        .environment(modelManager)
        .environment(transcriptStore)
        .environment(usageTracker)
        .environment(storeManager)
        .environment(watchRecordingPipeline)
        .environment(
            \.defersCaptureInputFocusForReleaseNotes,
            defersCaptureInputFocusForReleaseNotes
        )
        #if DEBUG
        // e2e: `-VoxDebugShowPaywall` opens the Settings paywall over the app at launch, for the
        // subscriber who has no in-app way to it (Settings' plan row opens Manage instead).
        .sheet(isPresented: $debugShowsPaywall) {
            PaywallView(context: .settings)
                .environment(usageTracker)
                .environment(storeManager)
        }
        #endif
        // Unlike the focus flag above, DEBUG screenshot arguments never force this one.
        .environment(\.releaseNotesArePresented, defersCaptureInputFocusForReleaseNotes)
        .onAppear {
            #if DEBUG
            AdaptiveLayout.requestDebugLandscapeIfNeeded()
            #endif
            updateIdleTimer()
            CaptureToolbarPreferences.observeSharedPinChanges()
            WatchRecordingController.shared.configure(
                recorder: persistentRecorder,
                usageTracker: usageTracker,
                watchPipeline: watchRecordingPipeline
            )
            watchRecordingPipeline.resume()
            persistentRecorder.resumeRecordingQueue()
            consumePendingWidgetRecordIfNeeded()
            consumePendingQuickCaptureOpenIfNeeded()
            consumePendingRouteImportIfNeeded()

            transcriptionServer.start()
            storeManager.start()
            Task {
                await storeManager.syncCurrentEntitlements()
                usageTracker.reload()
                await quickCaptureViewModel.processPendingInbox()
            }
            // Auto-start listening if user previously enabled it
            if AppConstants.sharedDefaults?.bool(forKey: AppConstants.autoListenEnabledKey) == true {
                persistentRecorder.startListening()
            }
        }
        .onReceive(NotificationCenter.default.publisher(
            for: PendingQuickRecordingRequest.didPersistNotification
        ).receive(on: RunLoop.main)) { _ in
            consumePendingWidgetRecordIfNeeded()
        }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
                await storeManager.syncCurrentEntitlements()
            }
        }
        .onOpenURL { url in
            handleURL(url)
        }
        #if DEBUG
        .task {
            // `-VoxDebugOpenURL <url>`: e2e tests deliver a link at launch, as if
            // it had been opened, without iOS's "Open in Vox.md?" alert.
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-VoxDebugOpenURL"),
                  arguments.indices.contains(index + 1),
                  let url = URL(string: arguments[index + 1]) else { return }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            handleURL(url)
        }
        .task {
            // `-VoxDebugLatePendingRoute <payload>`: stores a pending Route import
            // 8 seconds after launch, while the app is active, as the Create Route
            // shortcut does when the model finishes (#501 e2e).
            let arguments = ProcessInfo.processInfo.arguments
            guard let index = arguments.firstIndex(of: "-VoxDebugLatePendingRoute"),
                  arguments.indices.contains(index + 1) else { return }
            try? await Task.sleep(nanoseconds: 8_000_000_000)
            PortableRouteImportStore.setPendingPayload(arguments[index + 1])
        }
        #endif
        .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { activity in
            // Universal link: https://vox.isolated.tech/r#<payload> (#300).
            guard let url = activity.webpageURL else { return }
            handleURL(url)
        }
        .onContinueUserActivity(WatchSetupHandoffRouter.activityType) { _ in
            // Watch "Open on iPhone": land on Settings › Apple Watch.
            KeyboardDebugLog.shared.log("[App] Watch setup Handoff — opening Watch settings")
            WatchSetupHandoffRouter.shared.isPending = true
            rootDestination = .settings
        }
        .onChange(of: usageTracker.hasUnlocked) { _, hasUnlocked in
            guard hasUnlocked else { return }
            // A Route link opened during the first-run paywall is imported
            // right after a purchase or redeemed code grants access (#300).
            consumePendingRouteImportIfNeeded()
            watchRecordingPipeline.resume()
            persistentRecorder.resumeRecordingQueue()
            Task { await quickCaptureViewModel.processPendingInbox() }
        }
        .onChange(of: modelManager.hasActiveDownloads) { _, _ in
            updateIdleTimer()
        }
        .task(id: "\(modelManager.selectedModelId)|\(modelManager.selectedLanguage)") {
            let service = AppTranscriptionServices.shared
            let fallbackID = modelManager.preferredFallbackModelID
            if modelManager.isAutomaticSelection {
                AppConstants.sharedDefaults?.set(false, forKey: AppConstants.automaticBackendReadyKey)
            }
            do {
                try await service.prepare(
                    modelID: modelManager.selectedModelId,
                    fallbackModelID: fallbackID,
                    language: modelManager.selectedLanguage
                )
                AppConstants.sharedDefaults?.set(true, forKey: AppConstants.automaticBackendReadyKey)
            } catch {
                let ready = await service.canTranscribe(
                    modelID: modelManager.selectedModelId,
                    fallbackModelID: fallbackID,
                    language: modelManager.selectedLanguage
                )
                AppConstants.sharedDefaults?.set(ready, forKey: AppConstants.automaticBackendReadyKey)
            }
        }
    }

    // MARK: - Model Downloads

    @MainActor
    private func updateIdleTimer(for phase: ScenePhase? = nil) {
        let isDownloadingModel = modelManager.hasActiveDownloads
        UIApplication.shared.isIdleTimerDisabled = (phase ?? scenePhase) == .active && isDownloadingModel
    }

    // MARK: - Pending Quick Record

    private func consumePendingWidgetRecordIfNeeded() {
        guard AppConstants.sharedDefaults?.bool(forKey: AppConstants.pendingWidgetRecordKey) == true else { return }
        AppConstants.sharedDefaults?.set(false, forKey: AppConstants.pendingWidgetRecordKey)
        if AppConstants.lockScreenQuickRecordEnabled {
            // Only a control or widget press resets the screen; a Shortcut or
            // Siri Record / Stop just shows Capture, as before (#201).
            if PendingQuickRecordingRequest.isControlPressPending() {
                showFreshCaptureView()
            } else {
                rootDestination = .capture
            }
            pendingWidgetRecord = true
        }
    }

    private func consumePendingQuickCaptureOpenIfNeeded() {
        guard AppConstants.sharedDefaults?.bool(forKey: AppConstants.pendingQuickCaptureOpenKey) == true else { return }
        AppConstants.sharedDefaults?.set(false, forKey: AppConstants.pendingQuickCaptureOpenKey)
        let defaults = AppConstants.sharedDefaults
        let incoming = CaptureDeepLinkDraft(
            voxID: defaults?.string(forKey: AppConstants.pendingQuickCaptureVoxIdKey),
            requestedInput: defaults?.string(forKey: AppConstants.pendingQuickCaptureInputKey)
                .flatMap(CaptureRequestedInput.init(rawValue:)),
            source: defaults?.string(forKey: AppConstants.pendingQuickCaptureSourceKey)
                .flatMap(CaptureSource.init(rawValue:))
        )
        defaults?.removeObject(forKey: AppConstants.pendingQuickCaptureSourceKey)
        defaults?.removeObject(forKey: AppConstants.pendingQuickCaptureVoxIdKey)
        defaults?.removeObject(forKey: AppConstants.pendingQuickCaptureInputKey)
        if FreshCaptureLaunchRouter.quickCaptureResets(source: incoming.source) {
            showFreshCaptureView()
        } else {
            openCaptureComposer()
        }
        Task { await quickCaptureViewModel.handleDeepLink(.openComposer(incoming)) }
    }

    // MARK: - Route Links (#300)

    /// Imports a shared Route link, or keeps it in the App Group until the
    /// first-run paywall is passed. Only the host is logged: the payload holds
    /// the sender's route settings.
    private func handleRouteLink(_ url: URL) {
        let log = KeyboardDebugLog.shared
        guard let payload = PortableRouteLink.payload(from: url) else {
            log.log("[App] ❌ Route link without a route")
            routeImportError = PortableRouteError.malformed.localizedDescription
            return
        }
        let route: PortableRoute
        do {
            route = try PortableRouteCodec.decode(payload)
        } catch {
            log.log("[App] ❌ Invalid route link")
            routeImportError = error.localizedDescription
            return
        }
        if showsPurchaseGate {
            log.log("[App] Route link during access gate — importing after unlock")
            PortableRouteImportStore.setPendingPayload(payload)
            return
        }
        // A universal link can arrive through both the URL and the user
        // activity handler; one confirmation is enough.
        if let current = routeImport, current.route == route { return }
        log.log("[App] Route link — asking to import")
        presentRouteImport(route)
    }

    private func consumePendingRouteImportIfNeeded() {
        guard !showsPurchaseGate, let payload = PortableRouteImportStore.pendingPayload() else { return }
        PortableRouteImportStore.setPendingPayload(nil)
        guard let route = try? PortableRouteCodec.decode(payload) else { return }
        presentRouteImport(route, notes: PortableRouteImportStore.takePendingNotes(forPayload: payload))
    }

    /// The composer's keyboard would otherwise stay up over the sheet and
    /// cover Add Route.
    private func presentRouteImport(_ route: PortableRoute, notes: [String] = []) {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
        routeImport = RouteImportRequest(route: route, notes: notes)
    }

    // MARK: - Capture Navigation

    private func openCaptureComposer() {
        rootDestination = .capture
    }

    /// Quick Capture and the Lock Screen / Control Center controls land on
    /// the capture view (#201): pop Settings or History, select Capture in the
    /// iPad sidebar and close the composer's navigation and read-only sheets.
    /// An open editor with unsaved changes keeps everything where it is.
    /// Ordinary launches (the app icon, a deep link) keep whatever was open.
    private func showFreshCaptureView() {
        guard FreshCaptureLaunchRouter.shared.requestFreshCapture() else { return }
        rootDestination = .capture
    }

    // MARK: - URL Handling

    private func handleURL(_ url: URL) {
        let log = KeyboardDebugLog.shared
        // Never persist query values: capture deep links may contain private
        // note text or URLs. Host-level diagnostics are sufficient.
        log.log("[App] onOpenURL host=\(url.host ?? "nil")")

        if PortableRouteLink.isRouteLink(url) {
            handleRouteLink(url)
            return
        }

        // Schemes and hosts are case-insensitive (RFC 3986), and CaptureDeepLinkParser
        // already lowercases them; match the same way so VOXBOARD://Capture works.
        guard url.scheme?.lowercased() == AppConstants.urlScheme else {
            log.log("[App] ❌ Wrong scheme: \(url.scheme ?? "nil")")
            return
        }

        switch url.host?.lowercased() {
        #if DEBUG
        case "scrawl", "tether":
            // ScrawlKit setup links; `.scrawl()` registers its own `.onOpenURL` for them.
            log.log("[App] Scrawl setup link")
        case "debug-quick-capture":
            // A simulator can't press the Lock Screen / Control Center Quick
            // Capture control: run its intent here, then the same consumer a
            // control launch reaches when the scene becomes active (#201 e2e).
            if #available(iOS 18.0, *) {
                Task { @MainActor in
                    _ = try? await OpenVoxboardQuickCaptureIntent().perform()
                    consumePendingQuickCaptureOpenIfNeeded()
                }
            }
        #endif
        case "capture", "capture-request":
            do {
                let action = try CaptureDeepLinkParser().parse(url)
                log.log("[App] Quick capture request — opening capture composer")
                openCaptureComposer()
                Task { await quickCaptureViewModel.handleDeepLink(action) }
            } catch {
                log.log("[App] ❌ Invalid capture link: \(error)")
                openCaptureComposer()
                quickCaptureViewModel.errorMessage = error.localizedDescription
            }

        case "listen":
            // Keep the legacy URL contract, but route it inside Capture.
            log.log("[App] Listen request — opening inline Capture recording controls")
            rootDestination = .capture
            pendingKeyboardLaunch = true

        case "record":
            // Legacy keyboard URLs now use Capture's inline persistent-listening controls.
            log.log("[App] Legacy record request — opening inline Capture recording controls")
            rootDestination = .capture
            pendingKeyboardLaunch = true

        case "widget-record":
            // Widget tapped — immediately begin a one-shot in-app recording
            guard AppConstants.lockScreenQuickRecordEnabled else {
                log.log("[App] Widget record request ignored — Lock Screen Record Button disabled")
                return
            }
            WidgetRecordingFlowSelection.persistRequestedFlowID(from: url)
            WidgetRecordingActionSelection.persist(.start)
            log.log("[App] Widget record request — opening inline Capture recording controls")
            showFreshCaptureView()
            pendingWidgetRecord = true

        default:
            log.log("[App] ❌ Unknown host: \(url.host ?? "nil")")
        }
    }
}

/// Carries the Watch "Open on iPhone" Handoff to Settings, which pushes its
/// Apple Watch page and clears the flag.
@MainActor
@Observable
final class WatchSetupHandoffRouter {
    /// Matches `WatchSetupHandoff.activityType` (Watch target) and the
    /// `NSUserActivityTypes` entry in Info.plist.
    nonisolated static let activityType = "bontecou.Voxboard.watchSetup"
    static let shared = WatchSetupHandoffRouter()
    var isPending = false
}

