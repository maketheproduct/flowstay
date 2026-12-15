import AppKit
import Combine
import FlowstayCore
import FlowstayPermissions
import FlowstayUI
import KeyboardShortcuts
import os
import SwiftUI

// MARK: - Pure AppKit Entry Point

// Using NSApplicationMain instead of SwiftUI @main to avoid Swift 6 actor isolation crashes
// The crash occurs when SwiftUI Scene body closures capture @MainActor isolated objects

// swiftlint:disable type_body_length
/// App delegate that manages the status bar item, popover, and all windows
/// This is the main controller for the entire app - no SwiftUI App struct is used
class FlowstayAppDelegate: NSObject, NSApplicationDelegate, MenuBarPopoverController, @unchecked Sendable {
    // MARK: - Logging

    private let logger = Logger(subsystem: "com.flowstay.app", category: "AppDelegate")

    // MARK: - Status Bar

    private var statusItem: NSStatusItem!
    private var statusItemActionBridge: StatusItemActionBridge?
    private var popover: NSPopover!
    private var popoverOutsideClickMonitor: Any?
    private var cancellables = Set<AnyCancellable>()
    private var holdInputSourceTask: Task<Void, Never>?
    private let menuBarStatus = MenuBarStatus()

    // MARK: - Windows

    private var settingsWindow: NSWindow?
    private var settingsBridge: SettingsLiveBridge?
    private var onboardingWindow: NSWindow?
    private var recoveryWindow: NSWindow?
    private var onboardingWindowDelegate: OnboardingWindowDelegate?
    private var recoveryWindowDelegate: RecoveryWindowDelegate?
    private var onboardingOverlayMode: OnboardingOverlayMode = .suppressed
    private var shouldRestoreOnboardingWindowAfterAccessibilityPrompt = false
    private var onboardingWindowLevelBeforeAccessibilityPrompt: NSWindow.Level?

    // MARK: - State (owned by delegate, not SwiftUI)

    private var appState: AppState!
    private var engineCoordinator: EngineCoordinatorViewModel!
    private var permissionManager: PermissionManager!
    private var initService: AppInitializationService!
    private var personasEngine: PersonasEngine!
    private var overlayWindowController: OverlayWindowController?
    private var recordingTargetApp: DetectedApp?
    private var previousRecordingState = false
    private var isAwaitingTranscriptionCompletion = false
    private var overlayProcessingTimeoutTask: DispatchWorkItem?
    private var isHotkeyStartPending = false
    private var queuedStartRequest = false
    private var queuedStartRequestedAt: Date?
    private var isHoldToTalkHotkeyPressed = false
    private var holdToTalkSessionActive = false
    private var stopHoldToTalkAfterTransition = false
    private var hotkeyWarmupTask: DispatchWorkItem?
    private var hotkeyStartupFeedbackTask: Task<Void, Never>?
    private var overlayOutcomeVisibleUntil: Date?
    private var overlayOutcomeState: OverlayOutcomeState?
    private var lastResolvedOverlayPhase: OverlayVisibilityPhase = .hidden
    private let launchTimestamp = Date()
    private var firstHotkeyKeydownAt: Date?
    private var firstHotkeyFeedbackAt: Date?
    private var firstRecordingStartAt: Date?
    private var hotkeyListenerReadyAt: Date?

    private struct PersonaProcessingOutcome {
        let processedText: String
        let usedPersonaId: String?
        let overlayOutcomeSuccess: Bool
    }

    /// Bridges AppKit's target-action callback into regular Swift code without
    /// exposing an actor-sensitive selector on the app delegate itself.
    private final class StatusItemActionBridge: NSObject {
        weak var owner: FlowstayAppDelegate?

        init(owner: FlowstayAppDelegate) {
            self.owner = owner
        }

        @objc func handleClick(_ sender: Any?) {
            _ = sender
            owner?.handleStatusItemButtonActionFromBridge()
        }
    }

    private nonisolated func scheduleOnMain(
        _ action: @escaping @MainActor (FlowstayAppDelegate) -> Void
    ) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            action(self)
        }
    }

    // MARK: - NSApplicationDelegate

    nonisolated func applicationDidFinishLaunching(_ notification: Notification) {
        _ = notification

        Task { @MainActor [weak self] in
            self?.handleApplicationDidFinishLaunching()
        }
    }

    nonisolated func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        _ = sender
        return false
    }

    nonisolated func applicationDidBecomeActive(_ notification: Notification) {
        _ = notification

        Task { @MainActor [weak self] in
            self?.restoreOnboardingWindowAfterAccessibilityPromptIfNeeded(reason: "app-became-active")
        }
    }

    nonisolated func applicationWillTerminate(_ notification: Notification) {
        _ = notification
        // AppKit delivers NSApplicationDelegate termination callbacks on the main thread.
        // `applicationWillTerminate(_:)` is not formally annotated `@MainActor`, so we
        // rely on that runtime contract before touching main-actor state here.
        MainActor.assumeIsolated { [weak self] in
            self?.handleApplicationWillTerminate()
        }
    }

    @MainActor
    private func handleApplicationDidFinishLaunching() {
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
        if let running = others.first(where: { $0 != .current }) {
            running.activate()
            exit(0)
        }
        logger.info("[AppDelegate] applicationDidFinishLaunching - initializing app")
        logStartupMetric("app launch", at: launchTimestamp)
        activateRecordingStartupRecoveryIfNeeded()
        let buildVersion = Bundle.main.infoDictionary?["CFBundleVersion"] as? String
        let shortVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String
        let startupContext = StartupRecoveryManager.shared.beginLaunch(version: shortVersion, build: buildVersion)
        if startupContext.recoveryMode {
            let stage = startupContext.previousIncompleteStage?.rawValue ?? "unknown"
            let build = startupContext.buildIdentifier
            logger.fault(
                "[AppDelegate] Startup recovery enabled for build \(build, privacy: .public) after incomplete stage \(stage, privacy: .public)"
            )
        }

        // Register custom fonts
        FontLoader.registerFonts()
        StartupRecoveryManager.shared.markStage(.fontsRegistered)

        // Initialize all state objects (previously in SwiftUI App.init)
        initializeState()
        StartupRecoveryManager.shared.markStage(.stateInitialized)

        // Setup UI
        setupStatusItem()
        setupRecordingObserver()
        setupOverlayObserver()
        setupModelReadinessObserver()
        setupHoldInputSourceObserver()
        MenuBarHelper.delegate = self
        StartupRecoveryManager.shared.markStage(.uiReady)

        // Register for URL events (OAuth callbacks)
        registerForURLEvents()

        // Set up onboarding callback
        initService.setOnboardingCallback { [weak self] in
            self?.logger.info("[AppDelegate] Opening onboarding window")
            self?.openOnboardingWindow()
        }

        // Set up transcription completion callback
        setupTranscriptionCallback()

        initService.setShortcutHandlers(
            onHotkeyEvent: { [weak self] event in
                self?.handleHotkeyEvent(event)
            },
            onFeedback: { [weak self] event in
                self?.handleHotkeyFeedback(event)
            },
            onListenerReady: { [weak self] in
                self?.recordHotkeyListenerReady()
            }
        )

        logger.info("[AppDelegate] Starting app initialization")
        Task { @MainActor in
            await initService.initializeApp()

            // Clean up old history based on retention setting
            let retentionDays = appState.historyRetentionDays
            if retentionDays > 0 {
                let deletedCount = await TranscriptionHistoryStore.shared.deleteOlderThan(days: retentionDays)
                if deletedCount > 0 {
                    logger.info("[AppDelegate] History cleanup: deleted \(deletedCount) records older than \(retentionDays) days")
                }
            }

            StartupRecoveryManager.shared.markStartupComplete()

            if startupContext.recoveryMode {
                openRecoveryWindow(autoPresented: true)
            }
        }
    }

    @MainActor
    private func handleApplicationWillTerminate() {
        logger.info("[AppDelegate] applicationWillTerminate - cleaning up")
        // A clean quit (including Sparkle relaunches) mid-recording is not a startup
        // crash, so it must not put the next launch into recording safe mode.
        UserDefaults.standard.recordingStartupPending = false
        overlayProcessingTimeoutTask?.cancel()
        overlayProcessingTimeoutTask = nil
        hotkeyWarmupTask?.cancel()
        hotkeyWarmupTask = nil
        hotkeyStartupFeedbackTask?.cancel()
        hotkeyStartupFeedbackTask = nil
        engineCoordinator?.shutdown()
        GlobalShortcutsManager.deinitialize()
        permissionManager?.cleanup()
        initService?.cleanup()
        if let button = statusItem?.button {
            button.target = nil
            button.action = nil
        }
        statusItemActionBridge = nil
        if let statusItem {
            NSStatusBar.system.removeStatusItem(statusItem)
        }
        cancellables.removeAll()

        // Clear window delegates to prevent zombie callbacks during teardown
        onboardingWindow?.delegate = nil
        onboardingWindow = nil
        onboardingWindowDelegate = nil
        recoveryWindow?.delegate = nil
        recoveryWindow = nil
        recoveryWindowDelegate = nil
        settingsWindow = nil
        settingsBridge = nil
        overlayWindowController = nil
    }

    // MARK: - State Initialization

    @MainActor
    private func initializeState() {
        logger.info("[AppDelegate] Initializing state objects...")

        permissionManager = PermissionManager()
        appState = AppState()
        Task { [appState] in
            appState.recentTranscripts = await TranscriptionHistoryStore.shared.getRecent(limit: 20).map {
                TranscriptItem(
                    text: $0.processedText,
                    originalText: $0.wasProcessed ? $0.rawText : nil,
                    personaId: $0.personaId,
                    timestamp: $0.timestamp,
                    duration: $0.duration
                )
            }
        }
        GlobalShortcutsManager.setHoldInputSource(appState.holdToTalkInputSource)
        engineCoordinator = EngineCoordinatorViewModel(appState: appState)
        personasEngine = PersonasEngine()
        overlayWindowController = nil

        initService = AppInitializationService(
            permissionManager: permissionManager,
            appState: appState,
            engineCoordinator: engineCoordinator,
            onboardingCallback: nil
        )

        logger.info("[AppDelegate] ✅ State objects initialized")
    }

    @MainActor
    private func setupTranscriptionCallback() {
        engineCoordinator.onTranscriptionComplete = { [weak self] finalText, duration in
            guard let self else { return }

            Task { @MainActor in
                await self.handleTranscriptionCompletion(finalText: finalText, duration: duration)
            }
        }
    }

    @MainActor
    private func handleTranscriptionCompletion(finalText: String, duration: TimeInterval) async {
        let recordingStartupSafeModeWasActive = recordingStartupSafeModeActive

        // The callback fired — cancel the safety timeout immediately.
        // The overlay stays on .processing (isAwaitingTranscriptionCompletion remains true)
        // until we finish and call consumeAwaitingOverlayCompletion() at the end.
        cancelOverlayProcessingTimeout()

        // Safety net: always clear the processing overlay state, even if something
        // below crashes or hangs. The normal path clears it via consumeAwaitingOverlayCompletion().
        defer {
            if isAwaitingTranscriptionCompletion {
                logger.warning("[AppDelegate] Safety defer: clearing stuck isAwaitingTranscriptionCompletion")
                _ = consumeAwaitingOverlayCompletion()
                applyOverlayVisibility(reason: "transcription-callback-safety-cleanup")
            }
        }

        guard let appState, let permissionManager, let personasEngine else {
            logger.error("[AppDelegate] Missing required state objects in transcription callback")
            return
        }

        logger.info(
            "[AppDelegate] Transcription complete (\(finalText.count) chars, duration: \(String(format: "%.1f", duration))s)"
        )

        guard let finalTranscription = resolveFinalTranscriptionOrHandleNoSpeech(finalText) else {
            return
        }

        // Use app captured at recording start to keep routing stable even if focus changed.
        let detectedApp = recordingTargetApp ?? AppDetectionService.shared.currentApp
        let personaOutcome = await processPersonaIfNeeded(
            finalTranscription: finalTranscription,
            appState: appState,
            personasEngine: personasEngine,
            detectedApp: detectedApp
        )

        // Clear snapshot once this transcription is fully processed.
        recordingTargetApp = nil

        persistTranscription(
            finalTranscription: finalTranscription,
            processedText: personaOutcome.processedText,
            usedPersonaId: personaOutcome.usedPersonaId,
            duration: duration,
            appState: appState,
            detectedApp: detectedApp
        )

        await performAutoPasteIfNeeded(
            processedText: personaOutcome.processedText,
            appState: appState,
            permissionManager: permissionManager,
            recordingStartupSafeModeWasActive: recordingStartupSafeModeWasActive
        )

        // Play completion sound AFTER paste (or if no paste, after processing)
        if appState.soundFeedbackEnabled, !recordingStartupSafeModeWasActive {
            SoundManager.shared.playTranscriptionComplete()
        }

        markRecordingStartupValidated(reason: "transcription-complete")

        if consumeAwaitingOverlayCompletion() {
            stageOverlayOutcome(success: personaOutcome.overlayOutcomeSuccess)
            applyOverlayVisibility(reason: "transcription-complete")
        }
    }

    @MainActor
    private func resolveFinalTranscriptionOrHandleNoSpeech(_ finalText: String) -> String? {
        switch FinalTranscriptionPolicy.classify(finalText) {
        case .noSpeech:
            logger.warning("[AppDelegate] No transcription detected (trimmed empty). Showing overlay error state")
            recordingTargetApp = nil
            markRecordingStartupValidated(reason: "transcription-empty-no-speech")
            if consumeAwaitingOverlayCompletion() {
                stageOverlayOutcome(success: false)
                applyOverlayVisibility(reason: "transcription-empty-no-speech")
            } else {
                logger.debug("[AppDelegate] Empty transcription callback arrived with no awaiting overlay completion state")
            }
            return nil

        case let .transcript(trimmed):
            return trimmed
        }
    }

    @MainActor
    private func processPersonaIfNeeded(
        finalTranscription: String,
        appState: AppState,
        personasEngine: PersonasEngine,
        detectedApp: DetectedApp?
    ) async -> PersonaProcessingOutcome {
        var processedText = finalTranscription
        var usedPersonaId: String?
        var overlayOutcomeSuccess = true

        guard appState.personasEnabled else {
            return PersonaProcessingOutcome(
                processedText: processedText,
                usedPersonaId: usedPersonaId,
                overlayOutcomeSuccess: overlayOutcomeSuccess
            )
        }

        var selectedPersonaId = appState.selectedPersonaId
        if appState.useSmartAppDetection,
           let app = detectedApp,
           let appPersonaId = appState.getPersonaForApp(app.bundleId)
        {
            selectedPersonaId = appPersonaId
            logger.info("[AppDelegate] Using app-specific persona for \(app.name): \(appPersonaId)")
        } else {
            logger.info("[AppDelegate] Using default persona: \(selectedPersonaId ?? "none")")
        }

        if selectedPersonaId == "none" {
            logger.info("[AppDelegate] Skipping persona per app rule")
        }

        guard let personaId = selectedPersonaId,
              let persona = appState.allPersonas.first(where: { $0.id == personaId })
        else {
            return PersonaProcessingOutcome(
                processedText: processedText,
                usedPersonaId: usedPersonaId,
                overlayOutcomeSuccess: overlayOutcomeSuccess
            )
        }

        logger.info("[AppDelegate] Processing with persona: \(persona.name)")

        let processingTimer = Task {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            NotificationManager.shared.sendNotification(
                title: "Processing transcription...",
                body: "AI is still working on your text",
                identifier: "processing-delay"
            )
        }

        let result = await personasEngine.processTranscriptionWithResult(
            finalTranscription,
            instruction: persona.instruction,
            appState: appState
        )
        processedText = result.text
        overlayOutcomeSuccess = result.isSuccess
        processingTimer.cancel()
        // A failed persona falls back to the raw text, so don't label it with the persona.
        usedPersonaId = result.isSuccess ? personaId : nil

        logger.info("[AppDelegate] Personas processing complete (\(processedText.count) chars)")
        return PersonaProcessingOutcome(
            processedText: processedText,
            usedPersonaId: usedPersonaId,
            overlayOutcomeSuccess: overlayOutcomeSuccess
        )
    }

    @MainActor
    private func persistTranscription(
        finalTranscription: String,
        processedText: String,
        usedPersonaId: String?,
        duration: TimeInterval,
        appState: AppState,
        detectedApp: DetectedApp?
    ) {
        appState.recentTranscripts.insert(
            TranscriptItem(
                text: processedText,
                originalText: usedPersonaId != nil ? finalTranscription : nil,
                personaId: usedPersonaId,
                timestamp: Date(),
                duration: duration
            ),
            at: 0
        )

        let record = TranscriptionRecord(
            duration: duration,
            rawText: finalTranscription,
            processedText: processedText,
            personaId: usedPersonaId,
            personaName: usedPersonaId != nil ? appState.allPersonas.first(where: { $0.id == usedPersonaId })?.name : nil,
            appBundleId: detectedApp?.bundleId,
            appName: detectedApp?.name
        )
        Task {
            await TranscriptionHistoryStore.shared.addIgnoringErrors(record)
        }
    }

    @MainActor
    private func performAutoPasteIfNeeded(
        processedText: String,
        appState: AppState,
        permissionManager: PermissionManager,
        recordingStartupSafeModeWasActive: Bool
    ) async {
        guard !recordingStartupSafeModeWasActive else { return }

        if appState.autoPasteEnabled, permissionManager.hasAccessibilityPermission {
            logger.info("[AppDelegate] Auto-pasting transcript...")
            await TextPaster.pasteText(processedText)
        } else if appState.autoPasteEnabled {
            logger.info("[AppDelegate] Auto-paste enabled but accessibility permission not granted")
        }
    }

    // MARK: - Status Item Setup

    @MainActor
    private func setupStatusItem() {
        logger.info("[AppDelegate] Setting up status item...")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        statusItemActionBridge = StatusItemActionBridge(owner: self)

        if let button = statusItem.button {
            updateStatusIcon(isRecording: false)
            button.action = #selector(StatusItemActionBridge.handleClick(_:))
            button.target = statusItemActionBridge
            button.sendAction(on: [.leftMouseUp])

            // Pre-warm button window for first-show positioning
            // NSStatusItem.button.window may not be initialized immediately after creation
            // Accessing it asynchronously triggers the system to set it up
            DispatchQueue.main.async {
                _ = button.window
            }
        }

        popover = NSPopover()
        popover.behavior = .transient
        popover.animates = true

        refreshMenuBarStatus()
        installPopoverContent(appearance: statusItem?.button?.effectiveAppearance)

        logger.info("[AppDelegate] ✅ Status item and popover configured with MenuBarView")
    }

    @MainActor
    private func installPopoverContent(appearance: NSAppearance?) {
        if popover.contentViewController == nil {
            let hostingController = NSHostingController(rootView: MenuBarView(appState: appState, status: menuBarStatus))
            // The popover follows the SwiftUI content's size as notices and history come and go.
            hostingController.sizingOptions = [.preferredContentSize]
            popover.contentViewController = hostingController
        }
        popover.contentViewController?.view.appearance = appearance
        popover.appearance = appearance
    }

    /// Copies the values the popover shows from the services. Recording and model readiness are also
    /// pushed live from their observers; the rest only matter when the popover opens.
    @MainActor
    private func refreshMenuBarStatus() {
        menuBarStatus.isRecording = engineCoordinator.isRecording
        menuBarStatus.isModelsReady = engineCoordinator.isModelsReady
        menuBarStatus.criticalPermissionsGranted = permissionManager.criticalPermissionsGranted
        menuBarStatus.onboardingComplete = UserDefaults.standard.hasCompletedOnboarding
        let recovery = StartupRecoveryManager.shared.snapshot
        menuBarStatus.recoveryNeeded = recovery.isDegradedLaunch
        menuBarStatus.recoverySummary = MenuBarStatus.recoverySummary(for: recovery)
        menuBarStatus.shortcut = KeyboardShortcuts.getShortcut(for: .toggleDictation).map(safeShortcutDescription)
    }

    @MainActor
    private func setupRecordingObserver() {
        engineCoordinator.$isRecording
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isRecording in
                guard let self else { return }

                if isRecording {
                    if firstRecordingStartAt == nil {
                        let now = Date()
                        firstRecordingStartAt = now
                        logStartupMetric("first recording start", at: now)
                    }
                    if recordingStartupSafeModeActive {
                        logger.info("[AppDelegate] Recording startup safe mode active; skipping start side effects")
                    } else {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                            guard let self, engineCoordinator.isRecording else { return }
                            AppDetectionService.shared.detectFrontmostApp()
                            recordingTargetApp = AppDetectionService.shared.currentApp
                            if let app = recordingTargetApp {
                                logger.info("[AppDelegate] Captured recording target app: \(app.name) (\(app.bundleId))")
                            } else {
                                logger.info("[AppDelegate] Recording started with no detected target app")
                            }
                        }
                    }

                    if stopHoldToTalkAfterTransition, !isHoldToTalkHotkeyPressed {
                        stopHoldToTalkAfterTransition = false
                        holdToTalkSessionActive = false
                        applyHotkeyDecision(
                            HotkeyStartDecision(actions: [.stopRecording], queuedStartRequest: false)
                        )
                    }
                } else if !isHoldToTalkHotkeyPressed {
                    holdToTalkSessionActive = false
                    stopHoldToTalkAfterTransition = false
                }

                menuBarStatus.isRecording = isRecording
                updateStatusIcon(isRecording: isRecording)
                handleOverlayRecordingTransition(isRecording: isRecording)
                previousRecordingState = isRecording
            }
            .store(in: &cancellables)

        engineCoordinator.$isTransitioningRecordingState
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyOverlayVisibility(reason: "recording-transition-updated")
            }
            .store(in: &cancellables)
    }

    @MainActor
    private func setupModelReadinessObserver() {
        engineCoordinator.$isModelsReady
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isReady in
                guard let self else { return }
                menuBarStatus.isModelsReady = isReady
                guard isReady else { return }
                guard queuedStartRequest else { return }
                let queuedElapsed = isHoldToTalkHotkeyPressed ? nil : queuedStartRequestedAt.map {
                    Date().timeIntervalSince($0)
                }
                let decision = HotkeyStartPolicy.onModelsReady(
                    queuedStartRequest: queuedStartRequest,
                    modelsReady: isReady,
                    queuedElapsed: queuedElapsed
                )
                applyHotkeyDecision(decision)
            }
            .store(in: &cancellables)
    }

    @MainActor
    private func setupOverlayObserver() {
        applyOverlayVisibility(reason: "overlay-observer-setup")

        NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.applyOverlayVisibility(reason: "user-defaults-changed")
            }
            .store(in: &cancellables)
    }

    @MainActor
    private func setupHoldInputSourceObserver() {
        guard let appState else { return }
        holdInputSourceTask = Task { @MainActor in
            for await source in Observations({ appState.holdToTalkInputSource }) {
                GlobalShortcutsManager.setHoldInputSource(source)
            }
        }
    }

    @MainActor
    private func applyOverlayVisibility(reason: String) {
        let now = Date()
        let nextPhase = OverlayVisibilityPolicy.resolve(
            OverlayVisibilityInput(
                overlayEnabled: overlayIsEnabled,
                isRecording: engineCoordinator.isRecording,
                isTransitioningToRecording: engineCoordinator.isTransitioningRecordingState
                    && !engineCoordinator.isRecording
                    && !isAwaitingTranscriptionCompletion,
                isHotkeyStartPending: isHotkeyStartPending,
                isQueuedWarmup: queuedStartRequest,
                isAwaitingCompletion: isAwaitingTranscriptionCompletion,
                outcomeState: overlayOutcomeState,
                outcomeVisibleUntil: overlayOutcomeVisibleUntil
            ),
            now: now
        )
        let previousPhase = lastResolvedOverlayPhase

        if previousPhase != nextPhase {
            logger.debug(
                "[OverlayPhase] \(previousPhase.rawValue, privacy: .public) -> \(nextPhase.rawValue, privacy: .public) (\(reason, privacy: .public))"
            )
            lastResolvedOverlayPhase = nextPhase
        }

        switch nextPhase {
        case .hidden:
            if !overlayIsEnabled {
                cancelOverlayProcessingTimeout()
                isAwaitingTranscriptionCompletion = false
                clearOverlayOutcome()
            } else if let overlayOutcomeVisibleUntil, overlayOutcomeVisibleUntil <= now {
                clearOverlayOutcome()
            }
            overlayWindowController?.forceHide()

        case .recording:
            clearOverlayOutcome()
            ensureOverlayWindowController().showRecording(on: currentOverlayScreen())

        case .warming:
            clearOverlayOutcome()
            ensureOverlayWindowController().showWarmup(on: currentOverlayScreen())

        case .processing:
            clearOverlayOutcome()
            ensureOverlayWindowController().showProcessing(on: currentOverlayScreen())
            if overlayProcessingTimeoutTask == nil {
                startOverlayProcessingTimeout()
            }

        case .outcomeSuccess, .outcomeError:
            if nextPhase != previousPhase {
                ensureOverlayWindowController().showOutcome(
                    success: nextPhase == .outcomeSuccess,
                    on: currentOverlayScreen()
                )
            }
        }
    }

    @MainActor
    private func ensureOverlayWindowController() -> OverlayWindowController {
        if let overlayWindowController {
            return overlayWindowController
        }

        let controller = OverlayWindowController(engineCoordinator: engineCoordinator)
        overlayWindowController = controller
        return controller
    }

    @MainActor
    private func clearOverlayOutcome() {
        overlayOutcomeVisibleUntil = nil
        overlayOutcomeState = nil
    }

    @MainActor
    private func stageOverlayOutcome(success: Bool) {
        overlayOutcomeVisibleUntil = Date().addingTimeInterval(1.1)
        overlayOutcomeState = success ? .success : .error
    }

    @MainActor
    private var overlayIsEnabled: Bool {
        guard !recordingStartupSafeModeActive else { return false }

        return OverlayEnablementPolicy.resolve(
            OverlayEnablementInput(
                userPreferenceEnabled: UserDefaults.standard.object(forKey: "showOverlay") as? Bool ?? true,
                onboardingVisible: onboardingWindow?.isVisible ?? false,
                onboardingOverlayMode: onboardingOverlayMode
            )
        )
    }

    private var recordingStartupSafeModeActive: Bool {
        UserDefaults.standard.recordingStartupRecoveryMode || !UserDefaults.standard.hasValidatedRecordingStartup
    }

    @MainActor
    private func activateRecordingStartupRecoveryIfNeeded() {
        guard UserDefaults.standard.recordingStartupPending else { return }
        UserDefaults.standard.recordingStartupPending = false
        UserDefaults.standard.recordingStartupRecoveryMode = true
        logger.warning("[AppDelegate] Previous launch ended during recording startup; enabling startup safe mode")
    }

    @MainActor
    private func markRecordingStartupValidated(reason: String) {
        let defaults = UserDefaults.standard
        let hadPending = defaults.recordingStartupPending
        let hadRecoveryMode = defaults.recordingStartupRecoveryMode
        let hadValidated = defaults.hasValidatedRecordingStartup

        defaults.recordingStartupPending = false
        defaults.recordingStartupRecoveryMode = false
        defaults.hasValidatedRecordingStartup = true

        if hadPending || hadRecoveryMode || !hadValidated {
            logger.info("[AppDelegate] Recording startup validated (\(reason, privacy: .public))")
        }
    }

    @MainActor
    private func currentOverlayScreen() -> NSScreen? {
        if onboardingOverlayMode == .followRuntime,
           onboardingWindow?.isVisible == true,
           let onboardingScreen = onboardingWindow?.screen
        {
            return onboardingScreen
        }

        return statusItem?.button?.window?.screen ?? NSScreen.main
    }

    @MainActor
    private func setOnboardingOverlayMode(_ mode: OnboardingOverlayMode, reason: String) {
        guard onboardingOverlayMode != mode else { return }
        onboardingOverlayMode = mode
        applyOverlayVisibility(reason: reason)
    }

    @MainActor
    private func handleOverlayRecordingTransition(isRecording: Bool) {
        let wasRecording = previousRecordingState

        if isRecording {
            clearOverlayOutcome()
            setHotkeyStartPending(false)
            setQueuedStartRequest(false)
            isAwaitingTranscriptionCompletion = false
            cancelOverlayProcessingTimeout()
            applyOverlayVisibility(reason: "recording-started")
            return
        }

        guard wasRecording else { return }

        if !isAwaitingTranscriptionCompletion {
            isAwaitingTranscriptionCompletion = true
            clearOverlayOutcome()
            startOverlayProcessingTimeout()
        }
        applyOverlayVisibility(reason: "recording-stopped-awaiting-transcription")
    }

    @MainActor
    private func startOverlayProcessingTimeout() {
        cancelOverlayProcessingTimeout()
        // A main-queue work item rather than a sleeping Task: cancelling a Task parked in
        // Task.sleep here crashed 1.6.28 test builds in swift_task_dealloc.
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.overlayProcessingTimeoutTask = nil
                guard self.isAwaitingTranscriptionCompletion, !self.engineCoordinator.isRecording else {
                    return
                }

                self.logger.warning("[AppDelegate] Overlay processing timeout reached; showing error state")
                if self.consumeAwaitingOverlayCompletion() {
                    self.stageOverlayOutcome(success: false)
                }
                self.applyOverlayVisibility(reason: "processing-timeout")
            }
        }
        overlayProcessingTimeoutTask = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: workItem)
    }

    @MainActor
    private func cancelOverlayProcessingTimeout() {
        overlayProcessingTimeoutTask?.cancel()
        overlayProcessingTimeoutTask = nil
    }

    @MainActor
    private func consumeAwaitingOverlayCompletion() -> Bool {
        let shouldShowOutcome = isAwaitingTranscriptionCompletion
        isAwaitingTranscriptionCompletion = false
        cancelOverlayProcessingTimeout()
        return shouldShowOutcome
    }

    @MainActor
    private func handleHotkeyToggleRequested() {
        let decision = HotkeyStartPolicy.onToggle(
            HotkeyStartInput(
                isRecording: engineCoordinator.isRecording,
                isTransitioning: engineCoordinator.isTransitioningRecordingState,
                isAwaitingCompletion: isAwaitingTranscriptionCompletion,
                permissionsGranted: permissionManager.criticalPermissionsGranted,
                modelsDownloaded: engineCoordinator.isModelDownloaded(),
                modelsReady: engineCoordinator.isModelsReady,
                queuedStartRequest: queuedStartRequest
            )
        )
        applyHotkeyDecision(decision)
    }

    @MainActor
    private func handleHotkeyEvent(_ event: HotkeyInputEvent) {
        switch appState.hotkeyPressMode {
        case .toggle:
            resetHoldToTalkState()
            guard event == .shortcutKeyDown else { return }
            handleHotkeyToggleRequested()

        case .hold:
            handleHoldToTalkEvent(event)

        case .both:
            if event == .shortcutKeyDown {
                resetHoldToTalkState()
                handleHotkeyToggleRequested()
                return
            }
            handleHoldToTalkEvent(event)
        }
    }

    @MainActor
    private func handleHoldToTalkEvent(_ event: HotkeyInputEvent) {
        switch event {
        case .functionKeyDown:
            guard !isHoldToTalkHotkeyPressed else { return }
            isHoldToTalkHotkeyPressed = true
            stopHoldToTalkAfterTransition = false
            registerHotkeyKeydownIfNeeded()

            // Hold-to-talk only takes over recordings started by this hold interaction.
            guard !engineCoordinator.isRecording else {
                holdToTalkSessionActive = false
                return
            }

            holdToTalkSessionActive = true
            handleHotkeyToggleRequested()

        case .functionKeyUp:
            guard isHoldToTalkHotkeyPressed else { return }
            isHoldToTalkHotkeyPressed = false
            stopHoldToTalkSessionIfNeeded()

        case .shortcutKeyDown, .shortcutKeyUp:
            return
        }
    }

    @MainActor
    private func stopHoldToTalkSessionIfNeeded() {
        guard holdToTalkSessionActive else { return }

        if queuedStartRequest {
            holdToTalkSessionActive = false
            applyHotkeyDecision(
                HotkeyStartDecision(actions: [.cancelQueuedWarmup], queuedStartRequest: false)
            )
            return
        }

        if engineCoordinator.isTransitioningRecordingState {
            holdToTalkSessionActive = false
            stopHoldToTalkAfterTransition = true
            return
        }

        guard engineCoordinator.isRecording else {
            resetHoldToTalkState()
            return
        }

        holdToTalkSessionActive = false
        stopHoldToTalkAfterTransition = false
        applyHotkeyDecision(
            HotkeyStartDecision(actions: [.stopRecording], queuedStartRequest: false)
        )
    }

    @MainActor
    private func resetHoldToTalkState() {
        isHoldToTalkHotkeyPressed = false
        holdToTalkSessionActive = false
        stopHoldToTalkAfterTransition = false
    }

    @MainActor
    private func applyHotkeyDecision(_ decision: HotkeyStartDecision) {
        let shouldMaintainPendingWarmup = isHotkeyStartPending
            || decision.actions.contains(.queueWarmup)
            || decision.actions.contains(.startRecording)
            || decision.actions.contains(.blocked(.queued))

        if shouldMaintainPendingWarmup {
            setHotkeyStartPending(true)
        }

        setQueuedStartRequest(decision.queuedStartRequest)

        for action in decision.actions {
            switch action {
            case .startRecording:
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    do {
                        try await engineCoordinator.startRecording()
                    } catch {
                        stopHoldToTalkAfterTransition = false
                        holdToTalkSessionActive = false
                        setHotkeyStartPending(false)
                        logger.error("[AppDelegate] Failed to start recording from hotkey: \(error.localizedDescription)")
                        handleHotkeyFeedback(.error)
                    }
                }

            case .stopRecording:
                setHotkeyStartPending(false)
                if engineCoordinator.isRecording {
                    isAwaitingTranscriptionCompletion = true
                    clearOverlayOutcome()
                    startOverlayProcessingTimeout()
                    applyOverlayVisibility(reason: "recording-stop-initiated")
                }
                Task { @MainActor [weak self] in
                    await self?.engineCoordinator.stopRecording()
                }

            case .queueWarmup:
                setHotkeyStartPending(true)
                startHotkeyWarmupTimeout()
                applyOverlayVisibility(reason: "hotkey-queue-warmup")

            case .cancelQueuedWarmup:
                setHotkeyStartPending(false)
                setQueuedStartRequest(false)
                handleHotkeyFeedback(.blockedTransition)

            case .showModelGuidance:
                setHotkeyStartPending(false)
                openOnboardingWindow()

            case let .blocked(event):
                handleHotkeyFeedback(event)
            }
        }
    }

    @MainActor
    private func startHotkeyWarmupTimeout() {
        hotkeyWarmupTask?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                let timeoutDecision = HotkeyStartPolicy.onWarmupTimeout(queuedStartRequest: self.queuedStartRequest)
                self.applyHotkeyDecision(timeoutDecision)
            }
        }
        hotkeyWarmupTask = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: workItem)
    }

    @MainActor
    private func setQueuedStartRequest(_ queued: Bool) {
        guard queuedStartRequest != queued else { return }
        queuedStartRequest = queued
        queuedStartRequestedAt = queued ? Date() : nil

        if !queued {
            hotkeyWarmupTask?.cancel()
            hotkeyWarmupTask = nil
        }

        applyOverlayVisibility(reason: "queued-start-updated")
    }

    @MainActor
    private func setHotkeyStartPending(_ pending: Bool) {
        guard isHotkeyStartPending != pending else { return }
        isHotkeyStartPending = pending
        applyOverlayVisibility(reason: "hotkey-pending-updated")
    }

    @MainActor
    private func registerHotkeyKeydownIfNeeded() {
        if firstHotkeyKeydownAt == nil {
            let now = Date()
            firstHotkeyKeydownAt = now
            logStartupMetric("first hotkey keydown", at: now)
        }
        if HotkeyStartPolicy.shouldShowStartPendingOnAccepted(
            isRecording: engineCoordinator.isRecording,
            isAwaitingCompletion: isAwaitingTranscriptionCompletion,
            permissionsGranted: permissionManager.criticalPermissionsGranted,
            modelsDownloaded: engineCoordinator.isModelDownloaded()
        ) {
            setHotkeyStartPending(true)
        }
    }

    @MainActor
    private func handleHotkeyFeedback(_ event: HotkeyFeedbackEvent) {
        let now = Date()
        if event == .accepted {
            // "accepted" feedback currently originates from the toggle shortcut path.
            if appState.hotkeyPressMode != .hold {
                registerHotkeyKeydownIfNeeded()
            }
            return
        }

        switch event {
        case .queued:
            setHotkeyStartPending(true)

        case .blockedTransition:
            if !engineCoordinator.isTransitioningRecordingState {
                setHotkeyStartPending(false)
            }

        case .blockedPermissions, .notReady, .error:
            setHotkeyStartPending(false)

        case .accepted:
            break
        }

        if firstHotkeyFeedbackAt == nil {
            firstHotkeyFeedbackAt = now
            logStartupMetric("first hotkey feedback", at: now)
        }

        if appState.soundFeedbackEnabled {
            switch event {
            case .queued:
                SoundManager.shared.playQueuedFeedback()
            case .blockedTransition, .blockedPermissions, .notReady, .error:
                SoundManager.shared.playBlockedFeedback()
            case .accepted:
                break
            }
        }

        if event == .blockedPermissions || event == .notReady {
            openOnboardingWindow()
        }

        showHotkeyVisualFeedback(event)
    }

    @MainActor
    private func showHotkeyVisualFeedback(_ event: HotkeyFeedbackEvent) {
        switch event {
        case .queued:
            if overlayIsEnabled {
                applyOverlayVisibility(reason: "hotkey-feedback-queued")
            } else {
                flashStatusItemAcknowledgement()
            }

        case .blockedTransition, .blockedPermissions, .notReady, .error:
            if event == .blockedTransition, queuedStartRequest {
                flashStatusItemAcknowledgement()
                return
            }
            if overlayIsEnabled,
               !engineCoordinator.isRecording,
               !isAwaitingTranscriptionCompletion
            {
                stageOverlayOutcome(success: false)
                applyOverlayVisibility(reason: "hotkey-feedback-blocked")
            } else {
                flashStatusItemAcknowledgement()
            }

        case .accepted:
            break
        }
    }

    @MainActor
    private func flashStatusItemAcknowledgement() {
        hotkeyStartupFeedbackTask?.cancel()
        guard let button = statusItem?.button else { return }

        if let customFeedbackIcon = MenuBarIcon.loadIcon(isRecording: true) {
            button.image = customFeedbackIcon
        } else {
            let fallbackFeedbackIcon = NSImage(
                systemSymbolName: MenuBarIcon.systemIconName(isRecording: true),
                accessibilityDescription: "Flowstay feedback"
            )
            button.image = fallbackFeedbackIcon
        }

        hotkeyStartupFeedbackTask = Task { @MainActor [weak self] in
            guard let self else { return }
            do {
                try await Task.sleep(for: .milliseconds(140))
            } catch {
                hotkeyStartupFeedbackTask = nil
                return
            }
            updateStatusIcon(isRecording: engineCoordinator.isRecording)
            hotkeyStartupFeedbackTask = nil
        }
    }

    @MainActor
    private func recordHotkeyListenerReady() {
        guard hotkeyListenerReadyAt == nil else { return }
        let now = Date()
        hotkeyListenerReadyAt = now
        logStartupMetric("hotkey listener ready", at: now)
    }

    @MainActor
    private func logStartupMetric(_ label: String, at timestamp: Date) {
        let delta = timestamp.timeIntervalSince(launchTimestamp)
        logger.info("[StartupTelemetry] \(label, privacy: .public) +\(delta, format: .fixed(precision: 3))s")
    }

    @MainActor
    private func updateStatusIcon(isRecording: Bool) {
        guard let button = statusItem?.button else { return }

        if let customIcon = MenuBarIcon.loadIcon(isRecording: isRecording) {
            button.image = customIcon
        } else {
            let iconName = MenuBarIcon.systemIconName(isRecording: isRecording)
            button.image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Flowstay")
        }
    }

    // MARK: - URL Handling (OAuth Callbacks)

    @MainActor
    private func registerForURLEvents() {
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleURLEvent(_:withReplyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )
        logger.info("[AppDelegate] Registered for URL events")
    }

    /// `nonisolated` so the Apple-Event dispatcher can invoke the selector
    /// without triggering a `_checkExpectedExecutor` crash.
    @objc private nonisolated func handleURLEvent(
        _ event: NSAppleEventDescriptor,
        withReplyEvent _: NSAppleEventDescriptor
    ) {
        guard let urlString = event.paramDescriptor(forKeyword: AEKeyword(keyDirectObject))?.stringValue,
              let url = URL(string: urlString)
        else {
            scheduleOnMain { delegate in
                delegate.logger.info("[AppDelegate] Invalid URL event received")
            }
            return
        }

        let scheme = url.scheme ?? "unknown"
        let host = url.host ?? ""
        let path = url.path

        scheduleOnMain { delegate in
            delegate.logger.info("[AppDelegate] URL event received: \(scheme)://\(host)\(path)")
        }

        // Note: OpenRouter OAuth now uses localhost:3000 callback server instead of URL scheme
        // This handler remains for potential future URL scheme integrations
    }
}

// MARK: - Popover Control

extension FlowstayAppDelegate {
    private nonisolated func handleStatusItemButtonActionFromBridge() {
        scheduleOnMain { delegate in
            delegate.togglePopoverOnMain()
        }
    }

    @MainActor
    private func togglePopoverOnMain() {
        guard popover != nil else { return }

        if popover.isShown {
            closePopoverDirect()
        } else {
            showPopoverDirect(retryCount: 0)
        }
    }

    func showPopover() {
        Task { @MainActor [weak self] in
            self?.showPopoverDirect(retryCount: 0)
        }
    }

    @MainActor
    private func showPopoverDirect(retryCount: Int) {
        guard let button = statusItem?.button else { return }

        guard button.window != nil else {
            guard retryCount < 3 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.showPopoverDirect(retryCount: retryCount + 1)
                }
            }
            return
        }

        let appearance = button.window?.effectiveAppearance ?? button.effectiveAppearance
        refreshMenuBarStatus()
        installPopoverContent(appearance: appearance)
        popover.contentViewController?.view.layoutSubtreeIfNeeded()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        // A menu bar app is not active, so .transient alone never sees clicks in other apps.
        popoverOutsideClickMonitor = popoverOutsideClickMonitor ?? NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown]
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.closePopoverDirect()
            }
        }
        if !popover.isShown {
            logger.warning("[AppDelegate] Popover show requested but popover remained hidden")
        }
    }

    func closePopover() {
        Task { @MainActor [weak self] in
            self?.closePopoverDirect()
        }
    }

    @MainActor
    private func closePopoverDirect() {
        popover.performClose(nil)
        if let monitor = popoverOutsideClickMonitor {
            NSEvent.removeMonitor(monitor)
            popoverOutsideClickMonitor = nil
        }
    }

    func toggleTranscriptionFromMenuBar() {
        scheduleOnMain { delegate in
            delegate.toggleTranscriptionFromMenuBarOnMain()
        }
    }

    @MainActor
    private func toggleTranscriptionFromMenuBarOnMain() {
        resetHoldToTalkState()
        if HotkeyStartPolicy.shouldShowStartPendingOnAccepted(
            isRecording: engineCoordinator.isRecording,
            isAwaitingCompletion: isAwaitingTranscriptionCompletion,
            permissionsGranted: permissionManager.criticalPermissionsGranted,
            modelsDownloaded: engineCoordinator.isModelDownloaded()
        ) {
            setHotkeyStartPending(true)
        }

        handleHotkeyToggleRequested()
    }
}

// MARK: - Settings & Recovery Windows

extension FlowstayAppDelegate {
    nonisolated func openSettingsWindow() {
        scheduleOnMain { delegate in
            delegate.openSettingsWindowOnMain()
        }
    }

    @MainActor
    private func openSettingsWindowOnMain() {
        if popover.isShown {
            closePopoverDirect()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
                self?.scheduleOnMain { delegate in
                    delegate.presentSettingsWindow()
                }
            }
            return
        }

        presentSettingsWindow()
    }

    @MainActor
    private func presentSettingsWindow() {
        if let existingWindow = settingsWindow, existingWindow.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            existingWindow.makeKeyAndOrderFront(nil)
            refreshWindowContentAfterPresentation(existingWindow)
            settingsBridge?.refreshAll()
            return
        }

        let bridge = SettingsLiveBridge(engineCoordinator: engineCoordinator, permissionManager: permissionManager)
        settingsBridge = bridge
        let hostingController = NSHostingController(rootView: SettingsWindowView(appState: appState, bridge: bridge))

        let window = NSWindow(contentViewController: hostingController)
        window.title = "Flowstay Settings"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView]
        window.toolbarStyle = .unified
        window.titlebarSeparatorStyle = .automatic
        window.setContentSize(NSSize(width: 820, height: 640))
        if !window.setFrameUsingName("FlowstaySettings") {
            window.center()
        }
        window.setFrameAutosaveName("FlowstaySettings")
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        refreshWindowContentAfterPresentation(window)

        settingsWindow = window

        logger.info("[AppDelegate] Settings window opened")
    }

    nonisolated func openRecoveryWindow() {
        scheduleOnMain { delegate in
            delegate.openRecoveryWindow(autoPresented: false)
        }
    }

    @MainActor
    func openRecoveryWindow(autoPresented: Bool) {
        closePopoverDirect()

        if let existingWindow = recoveryWindow, existingWindow.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            existingWindow.makeKeyAndOrderFront(nil)
            refreshWindowContentAfterPresentation(existingWindow)
            return
        }

        let recoveryView = RecoveryTroubleshootingView(
            appState: appState,
            autoPresented: autoPresented,
            onContinue: { [weak self] in
                DispatchQueue.main.async {
                    self?.recoveryWindow?.close()
                }
            }
        )

        let hostingController = NSHostingController(rootView: recoveryView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = "Flowstay Troubleshooting"
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.backgroundColor = .windowBackgroundColor
        window.setContentSize(NSSize(width: 760, height: 640))
        let delegate = RecoveryWindowDelegate { [weak self] in
            self?.recoveryWindow = nil
            self?.recoveryWindowDelegate = nil
        }
        recoveryWindowDelegate = delegate
        window.delegate = delegate
        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        refreshWindowContentAfterPresentation(window)

        recoveryWindow = window
        logger.info("[AppDelegate] Recovery troubleshooting window opened")
    }
}

// MARK: - Onboarding Window

extension FlowstayAppDelegate {
    nonisolated func openOnboardingWindow() {
        scheduleOnMain { delegate in
            delegate.openOnboardingWindowOnMain()
        }
    }

    @MainActor
    private func openOnboardingWindowOnMain() {
        closePopoverDirect()

        if let existingWindow = onboardingWindow, existingWindow.isVisible {
            NSApp.activate(ignoringOtherApps: true)
            existingWindow.makeKeyAndOrderFront(nil)
            refreshWindowContentAfterPresentation(existingWindow)
            applyOverlayVisibility(reason: "onboarding-window-reopened")
            return
        }

        setOnboardingOverlayMode(.suppressed, reason: "onboarding-window-open-requested")

        let onboardingView = OnboardingView(
            permissionManager: permissionManager,
            engineCoordinator: engineCoordinator,
            appState: appState,
            onComplete: { [weak self] in
                guard let self else { return }
                logger.info("[AppDelegate] Onboarding completed - finalizing initialization")
                Task { @MainActor in
                    UserDefaults.standard.hasCompletedOnboarding = true
                    await self.initService.finalizeInitialization()
                    self.onboardingWindow?.close()
                    self.onboardingWindow = nil
                    self.onboardingWindowDelegate = nil
                    self.clearOnboardingAccessibilityPromptState()
                    self.setOnboardingOverlayMode(.suppressed, reason: "onboarding-complete")
                    self.applyOverlayVisibility(reason: "onboarding-complete")
                    await self.presentPrimarySurfaceAfterOnboardingCompletion()
                }
            },
            onOverlayModeChange: { [weak self] mode in
                self?.setOnboardingOverlayMode(mode, reason: "onboarding-scene-updated")
            },
            onAccessibilityPromptWillPresent: { [weak self] in
                await self?.prepareOnboardingWindowForAccessibilityPrompt()
            },
            onAccessibilityPromptDidComplete: { [weak self] granted in
                guard granted else { return }
                self?.restoreOnboardingWindowAfterAccessibilityPromptIfNeeded(
                    reason: "accessibility-request-granted"
                )
            }
        )
        .frame(width: 860, height: 660)

        let hostingController = NSHostingController(rootView: onboardingView)
        hostingController.view.wantsLayer = true
        hostingController.view.layer?.backgroundColor = NSColor.clear.cgColor

        let window = OnboardingPanel(contentViewController: hostingController)
        window.isMovableByWindowBackground = true
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .floating
        window.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        window.setContentSize(NSSize(width: 860, height: 660))

        let delegate = OnboardingWindowDelegate(
            permissionManager: permissionManager,
            engineCoordinator: engineCoordinator,
            onWindowWillClose: { [weak self] in
                guard let self else { return }
                Task { @MainActor in
                    if UserDefaults.standard.hasCompletedOnboarding {
                        await self.initService.finalizeInitialization()
                    }
                    self.onboardingWindow = nil
                    self.onboardingWindowDelegate = nil
                    self.clearOnboardingAccessibilityPromptState()
                    self.setOnboardingOverlayMode(.suppressed, reason: "onboarding-window-closed")
                    self.applyOverlayVisibility(reason: "onboarding-window-closed")
                }
            }
        )
        onboardingWindowDelegate = delegate
        window.delegate = delegate

        window.center()
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
        refreshWindowContentAfterPresentation(window)

        onboardingWindow = window
        applyOverlayVisibility(reason: "onboarding-window-opened")

        logger.info("[AppDelegate] Onboarding window opened")
    }

    @MainActor
    func presentPrimarySurfaceAfterOnboardingCompletion() async {
        await Task.yield()
        try? await Task.sleep(for: .milliseconds(120))
        showPopoverDirect(retryCount: 0)
    }

    @MainActor
    func refreshWindowContentAfterPresentation(_ window: NSWindow) {
        DispatchQueue.main.async {
            window.contentView?.needsLayout = true
            window.contentView?.layoutSubtreeIfNeeded()
            window.contentView?.displayIfNeeded()
        }
    }

    @MainActor
    func prepareOnboardingWindowForAccessibilityPrompt() async {
        guard let onboardingWindow, onboardingWindow.isVisible else { return }

        if !shouldRestoreOnboardingWindowAfterAccessibilityPrompt {
            onboardingWindowLevelBeforeAccessibilityPrompt = onboardingWindow.level
        }

        shouldRestoreOnboardingWindowAfterAccessibilityPrompt = true

        onboardingWindow.level = .normal
        onboardingWindow.orderBack(nil)

        await Task.yield()
        try? await Task.sleep(for: .milliseconds(180))
    }

    @MainActor
    func restoreOnboardingWindowAfterAccessibilityPromptIfNeeded(reason: String) {
        guard shouldRestoreOnboardingWindowAfterAccessibilityPrompt else { return }

        guard let onboardingWindow else {
            clearOnboardingAccessibilityPromptState()
            return
        }

        onboardingWindow.level = onboardingWindowLevelBeforeAccessibilityPrompt ?? .floating

        guard NSApp.isActive else { return }

        onboardingWindow.makeKeyAndOrderFront(nil)
        refreshWindowContentAfterPresentation(onboardingWindow)
        logger.debug(
            "[AppDelegate] Restored onboarding window after accessibility flow (\(reason, privacy: .public))"
        )
        clearOnboardingAccessibilityPromptState()
    }

    @MainActor
    func clearOnboardingAccessibilityPromptState() {
        shouldRestoreOnboardingWindowAfterAccessibilityPrompt = false
        onboardingWindowLevelBeforeAccessibilityPrompt = nil
    }
}

// swiftlint:enable type_body_length

private final class OnboardingPanel: NSPanel {
    convenience init(contentViewController: NSViewController) {
        self.init(
            contentRect: NSRect(x: 0, y: 0, width: 860, height: 660),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        self.contentViewController = contentViewController
        isFloatingPanel = false
        hidesOnDeactivate = false
        titleVisibility = .hidden
        titlebarAppearsTransparent = true
    }

    override var canBecomeKey: Bool {
        true
    }

    override var canBecomeMain: Bool {
        true
    }
}

private final class OnboardingWindowDelegate: NSObject, NSWindowDelegate, @unchecked Sendable {
    private weak var permissionManager: PermissionManager?
    private weak var engineCoordinator: EngineCoordinatorViewModel?
    private let onWindowWillClose: (() -> Void)?

    init(
        permissionManager: PermissionManager,
        engineCoordinator: EngineCoordinatorViewModel,
        onWindowWillClose: (() -> Void)? = nil
    ) {
        self.permissionManager = permissionManager
        self.engineCoordinator = engineCoordinator
        self.onWindowWillClose = onWindowWillClose
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        guard let permissionManager, let engineCoordinator else {
            return true
        }

        if UserDefaults.standard.onboardingDeferredForModelDownload,
           permissionManager.criticalPermissionsGranted,
           !engineCoordinator.isModelsReady
        {
            return true
        }

        if permissionManager.criticalPermissionsGranted, engineCoordinator.isModelsReady {
            return true
        }

        let alert = NSAlert()
        alert.messageText = "Finish setup before closing?"
        alert.informativeText = "Flowstay still needs required setup before it can transcribe reliably."
        alert.alertStyle = .warning
        alert.addButton(withTitle: "Continue Setup")
        alert.addButton(withTitle: "Close Anyway")
        alert.addButton(withTitle: "Quit App")

        let response = alert.runModal()
        switch response {
        case .alertSecondButtonReturn:
            return true
        case .alertThirdButtonReturn:
            NSApplication.shared.terminate(nil)
            return false
        default:
            return false
        }
    }

    func windowWillClose(_ notification: Notification) {
        _ = notification
        onWindowWillClose?()
    }
}

private final class RecoveryWindowDelegate: NSObject, NSWindowDelegate, @unchecked Sendable {
    private let onWindowWillClose: (() -> Void)?

    init(onWindowWillClose: (() -> Void)? = nil) {
        self.onWindowWillClose = onWindowWillClose
    }

    func windowWillClose(_ notification: Notification) {
        _ = notification
        onWindowWillClose?()
    }
}

// MARK: - Main Entry Point

// Pure AppKit entry - no SwiftUI App struct to avoid Swift 6 actor isolation crashes

@main
struct FlowstayMain {
    static func main() {
        #if DEBUG
            if DesignGalleryRunner.shouldRun(arguments: CommandLine.arguments) {
                MainActor.assumeIsolated {
                    DesignGalleryRunner.run(arguments: CommandLine.arguments)
                }
                return
            }
        #endif

        let app = NSApplication.shared
        let delegate = FlowstayAppDelegate()
        app.delegate = delegate

        // Keep a strong reference to prevent deallocation
        withExtendedLifetime(delegate) {
            app.run()
        }
    }
}
