#if DEBUG
    import AppKit
    import FlowstayCore
    import FlowstayPermissions
    import FlowstayUI
    import SwiftUI

    /// Every surface and state the design gallery captures. IDs are `<surface>-<state>`.
    @MainActor
    enum GalleryCatalog {
        static func entries() -> [GalleryEntry] {
            overlayEntries() + popoverEntries() + settingsEntries() + onboardingEntries() + [recoveryEntry()]
        }

        /// Settings live in their own defaults suite so the gallery never touches the user's.
        static func sampleAppState(withHistory: Bool = true) -> AppState {
            let defaults = UserDefaults(suiteName: "com.flowstay.design-gallery")!
            defaults.removePersistentDomain(forName: "com.flowstay.design-gallery")
            let appState = AppState(defaults: defaults, launchAtLoginStatusProvider: { false }, recordAutomaticRepair: { _ in })
            if withHistory {
                let now = Date()
                appState.recentTranscripts = [
                    TranscriptItem(
                        text: "Can you send me the updated deck before the call tomorrow? I want to go through the pricing slide once more.",
                        originalText: "um can you send me the updated deck before the call tomorrow I want to go through the uh pricing slide once more",
                        personaId: appState.allPersonas.first?.id,
                        timestamp: now.addingTimeInterval(-90),
                        duration: 7
                    ),
                    TranscriptItem(text: "Remind me to book the train for Friday.", timestamp: now.addingTimeInterval(-60 * 14), duration: 3),
                    TranscriptItem(
                        text: "The bug only happens when the microphone is unplugged while a recording is running, so let's add a test that simulates the device disappearing mid-session and check we still transcribe what we heard.",
                        timestamp: now.addingTimeInterval(-60 * 60 * 3),
                        duration: 14
                    ),
                    TranscriptItem(text: "Thanks, sounds good!", timestamp: now.addingTimeInterval(-60 * 60 * 26), duration: 1.5),
                ]
            }
            return appState
        }

        // MARK: - Settings

        private static func settingsEntries() -> [GalleryEntry] {
            func entry(
                _ name: String,
                section: SettingsSection,
                configureState: @escaping (AppState) -> Void = { _ in },
                configure: @escaping (SettingsStatus) -> Void = { _ in }
            ) -> GalleryEntry {
                GalleryEntry(id: "settings-\(name)", size: CGSize(width: 820, height: 640), titled: true) {
                    let status = SettingsStatus()
                    status.isModelsReady = true
                    status.hasMicrophonePermission = true
                    status.hasAccessibilityPermission = true
                    status.notificationsGranted = true
                    status.appVersion = "2.0.0 (Build 200)"
                    status.appleIntelligenceStatus = .available
                    status.claudeCodeStatus = .available
                    configure(status)
                    let appState = sampleAppState()
                    configureState(appState)
                    return AnyView(SettingsWindowView(
                        appState: appState,
                        status: status,
                        actions: SettingsActions(),
                        historyDataSource: HistoryDataSource(load: { await sampleHistory }, delete: { _ in }, deleteAll: {}),
                        initialSection: section
                    ))
                }
            }
            return [
                entry("general", section: .general),
                entry("general-problems", section: .general, configure: {
                    $0.isModelsReady = false
                    $0.engineError = "The speech model couldn't be loaded."
                    $0.hasAccessibilityPermission = false
                    $0.recoveryNeeded = true
                }),
                entry("shortcuts", section: .shortcuts, configureState: { $0.hotkeyPressMode = .both }),
                entry("personas-off", section: .personas, configureState: { $0.personasEnabled = false }, configure: {
                    $0.appleIntelligenceStatus = .notConfigured(reason: "Turn on Apple Intelligence in System Settings")
                }),
                entry("personas-claude", section: .personas, configureState: { appState in
                    appState.selectedAIProviderId = AIProviderIdentifier.claudeCode.rawValue
                    appState.selectedClaudeCodeModelId = "sonnet"
                    appState.personasEnabled = true
                    appState.useSmartAppDetection = true
                    appState.selectedPersonaId = appState.allPersonas.first?.id
                    appState.addPersona(Persona(id: "gallery-email", name: "Friendly email", instruction: "Make it warm and concise.", emoji: "✉️", isBuiltIn: false))
                    appState.addAppRule(AppRule(appBundleId: "com.apple.mail", appName: "Mail", personaId: "gallery-email"))
                    appState.addAppRule(AppRule(appBundleId: "com.tinyspeck.slackmacgap", appName: "Slack", personaId: "none"))
                }),
                entry("personas-openrouter", section: .personas, configureState: { appState in
                    appState.selectedAIProviderId = AIProviderIdentifier.openRouter.rawValue
                }),
                entry("history", section: .history),
                entry("permissions-missing", section: .permissions, configure: {
                    $0.hasMicrophonePermission = false
                    $0.notificationsGranted = false
                }),
            ]
        }

        /// Invented transcripts, so gallery screenshots never show the user's real history.
        static var sampleHistory: [TranscriptionRecord] {
            let now = Date()
            return [
                TranscriptionRecord(
                    timestamp: now.addingTimeInterval(-300), duration: 9,
                    rawText: "so um the plan is we ship on thursday and then uh do the blog post friday",
                    processedText: "The plan is to ship on Thursday and publish the blog post on Friday.",
                    personaId: "cleanup", personaName: "Cleanup", appName: "Slack"
                ),
                TranscriptionRecord(
                    timestamp: now.addingTimeInterval(-3600 * 2), duration: 4,
                    rawText: "Add oat milk and coffee beans to the shopping list.",
                    processedText: "Add oat milk and coffee beans to the shopping list.", appName: "Reminders"
                ),
                TranscriptionRecord(
                    timestamp: now.addingTimeInterval(-3600 * 26), duration: 21,
                    rawText: "Hi Sam, thanks for the notes on the draft. I've folded in the changes to the intro and moved the pricing table into the appendix. Let me know if anything else stands out.",
                    processedText: "Hi Sam, thanks for the notes on the draft. I've folded in the changes to the intro and moved the pricing table into the appendix. Let me know if anything else stands out.",
                    appName: "Mail"
                ),
                TranscriptionRecord(
                    timestamp: now.addingTimeInterval(-3600 * 50), duration: 6,
                    rawText: "Rename the function to resolve model id and add a test for the fallback.",
                    processedText: "Rename the function to `resolveModelId` and add a test for the fallback.",
                    personaId: "concise", personaName: "Concise", appName: "Xcode"
                ),
            ]
        }

        // MARK: - Recovery

        private static func recoveryEntry() -> GalleryEntry {
            GalleryEntry(id: "recovery", size: CGSize(width: 720, height: 640), titled: true) {
                AnyView(RecoveryTroubleshootingView(appState: sampleAppState(), autoPresented: true, onContinue: {}))
            }
        }

        // MARK: - Onboarding

        private static func onboardingEntries() -> [GalleryEntry] {
            func entry(_ name: String, configure: @escaping (inout OnboardingSnapshot) -> Void) -> GalleryEntry {
                GalleryEntry(id: "onboarding-\(name)", size: OnboardingContentView.size) {
                    var snapshot = OnboardingSnapshot()
                    snapshot.canGoBack = true
                    snapshot.shortcutHint = "press ⌥Space or hold Fn."
                    configure(&snapshot)
                    return AnyView(OnboardingContentView(snapshot: snapshot, actions: OnboardingActions()))
                }
            }
            let keys = [TutorialKeyVisual(label: "⌥", state: .target), TutorialKeyVisual(label: "Space", state: .target)]
            return [
                entry("welcome") {
                    $0.scene = .welcome
                    $0.canGoBack = false
                },
                entry("readiness-start") {
                    $0.scene = .readiness
                    $0.canDeferModelDownload = true
                },
                entry("readiness-downloading") {
                    $0.scene = .readiness
                    $0.microphoneStatus = .authorized
                    $0.isPreparingModel = true
                    $0.canDeferModelDownload = true
                },
                entry("readiness-error") {
                    $0.scene = .readiness
                    $0.microphoneStatus = .denied
                    $0.modelError = "The download stopped. Check your connection and try again."
                },
                entry("tutorial-press") {
                    $0.scene = .firstWin
                    $0.tutorialTitle = "Press"
                    $0.tutorialKeys = keys
                },
                entry("tutorial-recording") {
                    $0.scene = .firstWin
                    $0.tutorialTitle = "Speak"
                    $0.isRecording = true
                    $0.transcript = "This is my first dictation with Flowstay"
                    $0.tutorialKeys = keys.map { TutorialKeyVisual(label: $0.label, state: .pressed) }
                },
                entry("tutorial-done") {
                    $0.scene = .firstWin
                    $0.tutorialTitle = "Nice work"
                    $0.pastedText = "This is my first dictation with Flowstay."
                    $0.canContinueFromTutorial = true
                },
                entry("autopaste") {
                    $0.scene = .quickSetup
                    $0.accessibilityDescription = "Flowstay uses Accessibility only to paste what it transcribes into the app you're using."
                    $0.accessibilityActionTitle = "Turn On Auto-Paste"
                },
                entry("autopaste-help") {
                    $0.scene = .quickSetup
                    $0.accessibilityDescription = "macOS shows this approval outside Flowstay."
                    $0.accessibilityActionTitle = "Show Prompt Again"
                    $0.showAccessibilitySettingsButton = true
                    $0.accessibilityRecoverySteps = [
                        "Look for the macOS permission alert or the System Settings window that just opened.",
                        "In Privacy & Security > Accessibility, turn on Flowstay, then return here.",
                    ]
                },
                entry("done") {
                    $0.scene = .done
                    $0.canGoBack = false
                    $0.canComplete = true
                },
            ]
        }

        // MARK: - Menu bar popover

        private static func popoverEntries() -> [GalleryEntry] {
            func entry(_ name: String, history: Bool = true, configure: @escaping (MenuBarStatus) -> Void) -> GalleryEntry {
                GalleryEntry(id: "popover-\(name)", size: CGSize(width: MenuBarView.popoverWidth, height: 500), kind: .popover) {
                    let status = MenuBarStatus()
                    status.isModelsReady = true
                    status.shortcut = "⌥Space"
                    configure(status)
                    return AnyView(MenuBarView(appState: sampleAppState(withHistory: history), status: status, actions: MenuBarActions(
                        toggleTranscription: {}, openSettings: {}, openOnboarding: {}, openRecovery: {}, quit: {}
                    )))
                }
            }
            return [
                entry("ready") { _ in },
                entry("empty", history: false) { _ in },
                entry("recording") { $0.isRecording = true },
                entry("loading-model", history: false) { $0.isModelsReady = false },
                entry("permissions", history: false) { $0.criticalPermissionsGranted = false },
                entry("setup-and-recovery") {
                    $0.onboardingComplete = false
                    $0.recoveryNeeded = true
                    $0.recoverySummary = "Shortcuts are limited until you review the suggested fixes."
                },
            ]
        }

        // MARK: - Overlay

        private static let notchSize = CGSize(width: 185, height: 32)

        private static func overlayEntries() -> [GalleryEntry] {
            // swiftlint:disable:next large_tuple
            let states: [(String, OverlayDisplayState, OverlayLayoutMode, OverlayRightSegmentMode)] = [
                ("recording", .recording, .splitAroundNotch, .liveWave),
                ("warming", .warming, .leftExtension, .hidden),
                ("processing", .processing, .leftExtension, .hidden),
                ("success", .success, .leftExtension, .hidden),
                ("error", .error, .leftExtension, .hidden),
            ]

            return [true, false].flatMap { hasNotch in
                states.map { name, state, layout, rightSegment in
                    let metrics = overlayMetrics(hasNotch: hasNotch)
                    let canvas = hasNotch ? CGSize(width: 520, height: metrics.height + 24) : CGSize(width: 140, height: 56)
                    return GalleryEntry(
                        id: "overlay-\(hasNotch ? "notch" : "nonotch")-\(name)",
                        size: canvas,
                        placement: hasNotch ? .topCenter : .belowMenuBar,
                        captureMargin: 60
                    ) {
                        let presentation = OverlayPresentationModel(
                            displayState: state,
                            layoutMode: layout,
                            rightSegmentMode: rightSegment,
                            metrics: metrics,
                            isRecording: state == .recording,
                            audioLevel: 0.04,
                            waveformSamples: sampleWaveform
                        )
                        guard hasNotch else {
                            return AnyView(OverlayBubbleView(presentation: presentation))
                        }
                        return AnyView(
                            OverlayGalleryStage(hasNotch: hasNotch, notchSize: notchSize, metrics: metrics) {
                                OverlayBubbleView(presentation: presentation)
                            }
                        )
                    }
                }
            }
        }

        private static func overlayMetrics(hasNotch: Bool) -> OverlayNotchSafeMetrics {
            guard hasNotch else {
                return OverlayNotchSafeMetrics(
                    hasNotch: false, centerGapWidth: 0, leftSegmentWidth: 140, rightSegmentWidth: 0,
                    height: 56, iconSize: 13, bottomCornerRadius: 0
                )
            }
            return OverlayNotchSafeMetrics(
                hasNotch: true,
                centerGapWidth: notchSize.width + 20,
                leftSegmentWidth: 34,
                rightSegmentWidth: 34,
                height: notchSize.height,
                iconSize: 13,
                bottomCornerRadius: 11
            )
        }

        /// Normal speaking level: peaks vary between quiet and loud across the buffer.
        static let sampleWaveform: [Float] = (0 ..< 96).map { index in
            let x = Double(index)
            let level: Double = 0.04 + abs(sin(x * 0.21)) * 0.32 * abs(sin(x * 0.047))
            return Float(level)
        }
    }

    /// Positions the overlay the way the real panel sits: its left edge anchored so the center gap
    /// lines up with the (simulated) notch at the top center of the screen.
    private struct OverlayGalleryStage<Content: View>: View {
        let hasNotch: Bool
        let notchSize: CGSize
        let metrics: OverlayNotchSafeMetrics
        @ViewBuilder let content: () -> Content

        var body: some View {
            GeometryReader { proxy in
                let expandedWidth = metrics.totalWidth
                let originX = (proxy.size.width - expandedWidth) / 2
                ZStack(alignment: .topLeading) {
                    if hasNotch {
                        UnevenRoundedRectangle(bottomLeadingRadius: 10, bottomTrailingRadius: 10)
                            .fill(.black)
                            .frame(width: notchSize.width, height: notchSize.height)
                            .offset(x: (proxy.size.width - notchSize.width) / 2)
                    }
                    content()
                        .frame(width: expandedWidth, height: metrics.height, alignment: .leading)
                        .offset(x: originX)
                }
            }
        }
    }
#endif
