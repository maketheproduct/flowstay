import AppKit
import FlowstayCore
import KeyboardShortcuts
import SwiftUI

@MainActor
private final class OnboardingViewHostBridge {
    private let onComplete: (() -> Void)?
    private let onOverlayModeChange: ((OnboardingOverlayMode) -> Void)?

    private init(
        onComplete: (() -> Void)?,
        onOverlayModeChange: ((OnboardingOverlayMode) -> Void)?
    ) {
        self.onComplete = onComplete
        self.onOverlayModeChange = onOverlayModeChange
    }

    static func make(
        onComplete: (() -> Void)?,
        onOverlayModeChange: ((OnboardingOverlayMode) -> Void)?
    ) -> OnboardingViewHostBridge? {
        guard onComplete != nil || onOverlayModeChange != nil else {
            return nil
        }
        return OnboardingViewHostBridge(
            onComplete: onComplete,
            onOverlayModeChange: onOverlayModeChange
        )
    }

    func overlayModeDidChange(_ mode: OnboardingOverlayMode) {
        onOverlayModeChange?(mode)
    }

    func onboardingDidComplete() {
        onComplete?()
    }
}

/// The live onboarding window: owns the coordinator and feeds its state to `OnboardingContentView`.
public struct OnboardingView: View {
    @ObservedObject var permissionManager: PermissionManager
    let engineCoordinator: EngineCoordinatorViewModel
    private let hostBridge: OnboardingViewHostBridge?

    @Environment(\.dismiss) private var dismiss
    @StateObject private var coordinator: OnboardingCoordinator

    public init(
        permissionManager: PermissionManager,
        engineCoordinator: EngineCoordinatorViewModel,
        appState: AppState,
        onComplete: (() -> Void)? = nil,
        onOverlayModeChange: ((OnboardingOverlayMode) -> Void)? = nil,
        onAccessibilityPromptWillPresent: (@MainActor () async -> Void)? = nil,
        onAccessibilityPromptDidComplete: (@MainActor (Bool) -> Void)? = nil
    ) {
        self.permissionManager = permissionManager
        self.engineCoordinator = engineCoordinator
        hostBridge = OnboardingViewHostBridge.make(
            onComplete: onComplete,
            onOverlayModeChange: onOverlayModeChange
        )
        _coordinator = StateObject(
            wrappedValue: OnboardingCoordinator(
                permissionManager: permissionManager,
                engineCoordinator: engineCoordinator,
                appState: appState,
                accessibilityPromptHandler: OnboardingAccessibilityPromptHandler.make(
                    onWillPresent: onAccessibilityPromptWillPresent,
                    onDidComplete: onAccessibilityPromptDidComplete
                )
            )
        )
    }

    public var body: some View {
        OnboardingContentView(snapshot: coordinator.snapshot, actions: actions)
            .sheet(isPresented: $coordinator.isShortcutPickerPresented, onDismiss: {
                coordinator.dismissShortcutPicker()
            }) {
                ShortcutPickerSheetView(coordinator: coordinator)
            }
            .onAppear {
                coordinator.onAppear()
                hostBridge?.overlayModeDidChange(coordinator.overlayMode)
            }
            .onChange(of: coordinator.overlayMode) { _, newMode in
                hostBridge?.overlayModeDidChange(newMode)
            }
            .onChange(of: coordinator.viewCommand) { _, command in
                guard let command else { return }

                switch command {
                case .dismissAfterDeferral:
                    dismiss()
                case .completeOnboarding:
                    hostBridge?.onboardingDidComplete()
                }

                coordinator.clearViewCommand()
            }
            .onDisappear {
                hostBridge?.overlayModeDidChange(.suppressed)
                coordinator.cleanup()
            }
    }

    private var actions: OnboardingActions {
        OnboardingActions(
            moveNext: { coordinator.moveNext() },
            moveBack: { coordinator.moveBack() },
            requestMicrophone: { coordinator.requestMicrophonePermission() },
            openMicrophoneSettings: { coordinator.openMicrophoneSettings() },
            retryModel: { coordinator.retryModelPreparation() },
            deferUntilModelReady: { coordinator.deferOnboardingUntilModelReady() },
            changeShortcut: { coordinator.presentShortcutPicker() },
            skipTutorial: { coordinator.skipTutorial() },
            requestAccessibility: { coordinator.requestAccessibilityPermission() },
            openAccessibilitySettings: { coordinator.openAccessibilitySettings() },
            complete: { coordinator.completeOnboarding() }
        )
    }
}

// MARK: - Snapshot and actions

/// Everything the onboarding screens show. Built from the coordinator in the app, or by hand in the
/// design gallery, so each step can be rendered without starting hotkey monitors, audio or downloads.
public struct OnboardingSnapshot: Equatable {
    public var scene: OnboardingScene = .welcome
    public var canGoBack = false

    // Readiness
    public var microphoneStatus: PermissionStatus = .notDetermined
    public var isRequestingMicrophone = false
    public var modelReady = false
    public var isPreparingModel = false
    public var modelError: String?
    public var canDeferModelDownload = false

    // Shortcut tutorial
    public var tutorialTitle = "Press"
    public var tutorialKeys: [TutorialKeyVisual] = []
    public var canContinueFromTutorial = false
    public var isRecording = false
    public var transcript = ""
    public var pastedText = ""
    public var tutorialError: String?
    public var showShortcutHelp = false

    // Accessibility
    public var accessibilityGranted = false
    public var accessibilityDescription = ""
    public var accessibilityRecoverySteps: [String] = []
    public var accessibilityActionTitle = "Turn On Auto-Paste"
    public var showAccessibilitySettingsButton = false
    public var isRequestingAccessibility = false

    // Done
    public var shortcutHint = ""
    public var canComplete = false

    public init() {}

    var requiredSetupComplete: Bool {
        microphoneStatus == .authorized && modelReady
    }
}

public struct OnboardingActions {
    public var moveNext: () -> Void
    public var moveBack: () -> Void
    public var requestMicrophone: () -> Void
    public var openMicrophoneSettings: () -> Void
    public var retryModel: () -> Void
    public var deferUntilModelReady: () -> Void
    public var changeShortcut: () -> Void
    public var skipTutorial: () -> Void
    public var requestAccessibility: () -> Void
    public var openAccessibilitySettings: () -> Void
    public var complete: () -> Void

    public init(
        moveNext: @escaping () -> Void = {},
        moveBack: @escaping () -> Void = {},
        requestMicrophone: @escaping () -> Void = {},
        openMicrophoneSettings: @escaping () -> Void = {},
        retryModel: @escaping () -> Void = {},
        deferUntilModelReady: @escaping () -> Void = {},
        changeShortcut: @escaping () -> Void = {},
        skipTutorial: @escaping () -> Void = {},
        requestAccessibility: @escaping () -> Void = {},
        openAccessibilitySettings: @escaping () -> Void = {},
        complete: @escaping () -> Void = {}
    ) {
        self.moveNext = moveNext
        self.moveBack = moveBack
        self.requestMicrophone = requestMicrophone
        self.openMicrophoneSettings = openMicrophoneSettings
        self.retryModel = retryModel
        self.deferUntilModelReady = deferUntilModelReady
        self.changeShortcut = changeShortcut
        self.skipTutorial = skipTutorial
        self.requestAccessibility = requestAccessibility
        self.openAccessibilitySettings = openAccessibilitySettings
        self.complete = complete
    }
}

extension OnboardingCoordinator {
    var snapshot: OnboardingSnapshot {
        var snapshot = OnboardingSnapshot()
        snapshot.scene = currentScene
        snapshot.canGoBack = canGoBack
        snapshot.microphoneStatus = microphoneStatus
        snapshot.isRequestingMicrophone = isRequestingMicrophone
        snapshot.modelReady = modelReady
        snapshot.isPreparingModel = isPreparingModel
        snapshot.modelError = modelError
        snapshot.canDeferModelDownload = canDeferModelDownload
        snapshot.tutorialTitle = tutorialTitle
        snapshot.tutorialKeys = tutorialKeyVisuals
        snapshot.canContinueFromTutorial = canContinueFromTutorial
        snapshot.isRecording = isRecordingFirstWin
        snapshot.transcript = latestTutorialTranscript
        snapshot.pastedText = demoPasteText
        snapshot.tutorialError = firstWinError
        snapshot.showShortcutHelp = showHotkeyFallbackHint || holdShortcutMissing
        snapshot.accessibilityGranted = accessibilityGranted
        snapshot.accessibilityDescription = accessibilityDescriptionText
        snapshot.accessibilityRecoverySteps = accessibilityRecoverySteps
        snapshot.accessibilityActionTitle = accessibilityPrimaryActionTitle
        snapshot.showAccessibilitySettingsButton = showAccessibilityFallbackHint
        snapshot.isRequestingAccessibility = isRequestingAccessibility
        snapshot.shortcutHint = actionHint
        snapshot.canComplete = canCompleteOnboarding
        return snapshot
    }
}

// MARK: - Content

/// The onboarding pane: a Liquid Glass panel with a soft Flowstay-blue wash, a step indicator and the
/// current step.
public struct OnboardingContentView: View {
    let snapshot: OnboardingSnapshot
    let actions: OnboardingActions

    @Environment(\.colorScheme) private var colorScheme

    public static let size = CGSize(width: 860, height: 660)

    public init(snapshot: OnboardingSnapshot, actions: OnboardingActions) {
        self.snapshot = snapshot
        self.actions = actions
    }

    public var body: some View {
        let theme = OnboardingTheme.resolve(for: colorScheme)
        let profile = OnboardingSceneLayoutProfile.resolve(for: snapshot.scene)

        VStack(spacing: 0) {
            header
                .padding(.horizontal, 24)
                .padding(.top, 22)

            sceneView(theme)
                .id(snapshot.scene.rawValue)
                .frame(maxWidth: profile.maxWidth, maxHeight: .infinity)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: profile.containerAlignment)
                .padding(.horizontal, 40)
                .padding(.bottom, 32)
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.985)),
                    removal: .opacity
                ))
        }
        .frame(width: Self.size.width, height: Self.size.height)
        // Content sits on a thick material so text stays legible over any wallpaper; glass is kept
        // for controls. A wash of the app icon's blue at the top carries the brand.
        .background {
            ZStack(alignment: .top) {
                Rectangle().fill(.thickMaterial)
                LinearGradient(
                    colors: [Color.flowstayBlue.opacity(colorScheme == .dark ? 0.28 : 0.14), .clear],
                    startPoint: .top,
                    endPoint: .center
                )
            }
        }
        .clipShape(.rect(cornerRadius: 32, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).strokeBorder(.white.opacity(colorScheme == .dark ? 0.12 : 0.5), lineWidth: 0.5))
        .animation(.smooth(duration: 0.3), value: snapshot.scene)
    }

    private var header: some View {
        ZStack {
            OnboardingStepIndicator(current: snapshot.scene)

            HStack {
                if snapshot.canGoBack {
                    Button(action: actions.moveBack) {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 13, weight: .semibold))
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.glass)
                    .buttonBorderShape(.circle)
                    .keyboardShortcut(.leftArrow, modifiers: .command)
                    .help("Back")
                    .accessibilityLabel("Back")
                }
                Spacer()
            }
        }
        .frame(height: 32)
    }

    @ViewBuilder
    private func sceneView(_ theme: OnboardingTheme) -> some View {
        switch snapshot.scene {
        case .welcome:
            WelcomeScene(actions: actions)
        case .readiness:
            ReadinessScene(snapshot: snapshot, actions: actions)
        case .firstWin:
            ShortcutTutorialScene(snapshot: snapshot, actions: actions, theme: theme)
        case .quickSetup:
            AutoPasteScene(snapshot: snapshot, actions: actions)
        case .done:
            DoneScene(snapshot: snapshot, actions: actions)
        }
    }
}

private struct OnboardingStepIndicator: View {
    let current: OnboardingScene

    var body: some View {
        HStack(spacing: 6) {
            ForEach(OnboardingScene.allCases, id: \.rawValue) { scene in
                Capsule()
                    .fill(scene.rawValue <= current.rawValue ? AnyShapeStyle(Color.flowstayBlue) : AnyShapeStyle(.quaternary))
                    .frame(width: scene == current ? 28 : 8, height: 8)
            }
        }
        .animation(.snappy, value: current)
        .accessibilityElement()
        .accessibilityLabel("Step \(current.rawValue + 1) of \(OnboardingScene.allCases.count)")
    }
}

// MARK: - Shared pieces

private struct SceneTitle: View {
    let title: String
    var subtitle: String?

    var body: some View {
        VStack(spacing: 8) {
            Text(title)
                .font(.albertSans(34, weight: .semibold))
                .multilineTextAlignment(.center)
            if let subtitle {
                Text(subtitle)
                    .font(.title3)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A grouped card of rows, like a form section, on a light surface over the glass.
private struct OnboardingCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0, content: content)
            .background(.background.opacity(0.55), in: .rect(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
    }
}

private struct ChecklistRow<Accessory: View>: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    let done: Bool
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: done ? "checkmark" : symbol)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background((done ? Color.green : tint).gradient, in: .rect(cornerRadius: 9, style: .continuous))
                .contentTransition(.symbolEffect(.replace))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                Text(detail)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 12)

            accessory()
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
    }
}

private struct DoneLabel: View {
    var title = "Ready"

    var body: some View {
        Label(title, systemImage: "checkmark.circle.fill")
            .font(.callout.weight(.medium))
            .foregroundStyle(.green)
    }
}

private extension View {
    func onboardingPrimaryButton() -> some View {
        buttonStyle(.flowstayOnboardingProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
    }
}

// MARK: - Scenes

private struct WelcomeScene: View {
    let actions: OnboardingActions

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(nsImage: NSApplication.shared.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 128, height: 128)
                .shadow(color: Color.flowstayBlue.opacity(0.35), radius: 24, y: 10)

            SceneTitle(
                title: "Speak where you work",
                subtitle: "Dictate into any app with a shortcut. Transcription runs privately on your Mac."
            )
            .frame(maxWidth: 520)

            Button("Get Started", action: actions.moveNext)
                .onboardingPrimaryButton()
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct ReadinessScene: View {
    let snapshot: OnboardingSnapshot
    let actions: OnboardingActions

    var body: some View {
        VStack(spacing: 28) {
            SceneTitle(title: "Get ready", subtitle: "Flowstay needs your microphone and a speech model that runs on this Mac.")

            OnboardingCard {
                ChecklistRow(
                    symbol: "mic.fill",
                    tint: .red,
                    title: "Microphone",
                    detail: microphoneDetail,
                    done: snapshot.microphoneStatus == .authorized
                ) {
                    if snapshot.microphoneStatus == .authorized {
                        DoneLabel()
                    } else if snapshot.isRequestingMicrophone {
                        ProgressView().controlSize(.small)
                    } else if snapshot.microphoneStatus == .denied {
                        Button("Open Settings…", action: actions.openMicrophoneSettings)
                    } else {
                        Button("Allow", action: actions.requestMicrophone)
                            .buttonStyle(.borderedProminent)
                            .tint(.flowstayBlue)
                    }
                }

                Divider().padding(.leading, 66)

                ChecklistRow(
                    symbol: "arrow.down",
                    tint: .flowstayBlue,
                    title: "Speech model",
                    detail: modelDetail,
                    done: snapshot.modelReady
                ) {
                    if snapshot.modelReady {
                        DoneLabel()
                    } else if snapshot.isPreparingModel {
                        ProgressView().controlSize(.small)
                    } else {
                        Button(snapshot.modelError == nil ? "Download" : "Try Again", action: actions.retryModel)
                    }
                }
            }

            if let error = snapshot.modelError {
                Label {
                    Text(error)
                        .font(.callout)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            }

            Spacer(minLength: 0)

            HStack {
                if snapshot.canDeferModelDownload {
                    Button("Notify Me When Ready", action: actions.deferUntilModelReady)
                        .controlSize(.large)
                }
                Spacer()
                Button("Continue", action: actions.moveNext)
                    .onboardingPrimaryButton()
                    .disabled(!snapshot.requiredSetupComplete)
            }
        }
        .frame(maxWidth: 560)
        .padding(.top, 24)
    }

    private var microphoneDetail: String {
        switch snapshot.microphoneStatus {
        case .authorized: "Flowstay only opens it while you're recording."
        case .denied: "Turn on Flowstay in Privacy & Security settings."
        case .restricted: "Microphone access is restricted on this Mac."
        case .notDetermined: "Needed to hear what you say."
        }
    }

    private var modelDetail: String {
        if snapshot.modelReady {
            return "NVIDIA Parakeet, running privately on this Mac."
        }
        if snapshot.isPreparingModel {
            return "Downloading… this takes a minute or two."
        }
        return "Downloaded once, then works offline."
    }
}

private struct ShortcutTutorialScene: View {
    let snapshot: OnboardingSnapshot
    let actions: OnboardingActions
    let theme: OnboardingTheme

    var body: some View {
        GeometryReader { proxy in
            let metrics = OnboardingFirstWinLayoutMetrics.make(availableHeight: proxy.size.height - 8)

            VStack(spacing: metrics.stackSpacing) {
                Text(snapshot.tutorialTitle)
                    .font(.albertSans(34, weight: .semibold))
                    .contentTransition(.opacity)
                    .frame(height: metrics.titleBlockHeight)

                OnboardingKeyboardVisual(visuals: snapshot.tutorialKeys, theme: theme)
                    .frame(height: metrics.keyboardHeight)

                transcriptCard
                    .frame(height: metrics.transcriptHeight)

                footer
                    .frame(height: metrics.footerHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        .padding(.top, 12)
    }

    private var transcriptCard: some View {
        HStack(spacing: 14) {
            Group {
                if snapshot.isRecording {
                    Image(systemName: "waveform")
                        .foregroundStyle(Color.flowstayBlue)
                        .symbolEffect(.variableColor.iterative)
                } else if !snapshot.pastedText.isEmpty {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Image(systemName: "text.cursor")
                        .foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 18, weight: .semibold))
            .frame(width: 24)

            Group {
                if !snapshot.pastedText.isEmpty {
                    Text(snapshot.pastedText)
                } else if !snapshot.transcript.isEmpty {
                    Text(snapshot.transcript)
                } else if snapshot.isRecording {
                    Text("Listening…").foregroundStyle(.secondary)
                } else {
                    Text("Your words appear here.").foregroundStyle(.tertiary)
                }
            }
            .font(.title3)
            .lineLimit(2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity)
        .background(.background.opacity(0.55), in: .rect(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(.separator.opacity(0.6), lineWidth: 0.5))
    }

    private var footer: some View {
        HStack(spacing: 12) {
            if let error = snapshot.tutorialError {
                Label {
                    Text(error)
                        .font(.callout)
                        .lineLimit(2)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
            } else if snapshot.showShortcutHelp {
                Text("Not working?")
                    .foregroundStyle(.secondary)
                Button("Change Shortcut…", action: actions.changeShortcut)
                    .buttonStyle(.link)
            } else if snapshot.canContinueFromTutorial {
                DoneLabel(title: "Both shortcuts work")
            }

            Spacer()

            if snapshot.canContinueFromTutorial {
                Button("Continue", action: actions.moveNext)
                    .onboardingPrimaryButton()
                    .transition(.move(edge: .trailing).combined(with: .opacity))
            } else if !snapshot.isRecording {
                Button("Skip for Now", action: actions.skipTutorial)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
            }
        }
        .animation(.snappy, value: snapshot.canContinueFromTutorial)
    }
}

private struct AutoPasteScene: View {
    let snapshot: OnboardingSnapshot
    let actions: OnboardingActions

    var body: some View {
        VStack(spacing: 28) {
            SceneTitle(title: "Paste where you're typing", subtitle: "Turn on Accessibility so Flowstay can put your words straight into the app you're using.")

            OnboardingCard {
                ChecklistRow(
                    symbol: "accessibility",
                    tint: .blue,
                    title: "Auto-paste",
                    detail: snapshot.accessibilityDescription,
                    done: snapshot.accessibilityGranted
                ) {
                    if snapshot.accessibilityGranted {
                        DoneLabel(title: "On")
                    } else if snapshot.isRequestingAccessibility {
                        ProgressView().controlSize(.small)
                    }
                }

                if !snapshot.accessibilityRecoverySteps.isEmpty {
                    Divider().padding(.leading, 66)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(Array(snapshot.accessibilityRecoverySteps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("\(index + 1)")
                                    .font(.caption.weight(.bold))
                                    .frame(width: 20, height: 20)
                                    .background(.quaternary, in: .circle)
                                Text(step)
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .padding(.leading, 66)
                    .padding([.trailing, .vertical], 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }

            if !snapshot.accessibilityGranted {
                HStack(spacing: 10) {
                    Button(snapshot.accessibilityActionTitle, action: actions.requestAccessibility)
                        .controlSize(.large)
                        .disabled(snapshot.isRequestingAccessibility)
                    if snapshot.showAccessibilitySettingsButton {
                        Button("Open Accessibility Settings…", action: actions.openAccessibilitySettings)
                            .controlSize(.large)
                            .disabled(snapshot.isRequestingAccessibility)
                    }
                }
            }

            Spacer(minLength: 0)

            HStack {
                if !snapshot.accessibilityGranted {
                    Text("You can turn this on later in Settings.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Continue", action: actions.moveNext)
                    .onboardingPrimaryButton()
            }
        }
        .frame(maxWidth: 560)
        .padding(.top, 24)
    }
}

private struct DoneScene: View {
    let snapshot: OnboardingSnapshot
    let actions: OnboardingActions

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 72, weight: .regular))
                .foregroundStyle(.white, .green.gradient)
                .symbolEffect(.bounce, value: snapshot.scene)

            SceneTitle(title: "You're all set", subtitle: snapshot.shortcutHint.isEmpty ? nil : "Start dictating anywhere: \(snapshot.shortcutHint)")

            Button("Start Using Flowstay", action: actions.complete)
                .onboardingPrimaryButton()
                .disabled(!snapshot.canComplete)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Shortcut picker

private struct ShortcutPickerSheetView: View {
    @ObservedObject var coordinator: OnboardingCoordinator
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    LabeledContent("Start and stop") {
                        KeyboardShortcuts.Recorder(for: .toggleDictation, onChange: coordinator.handleToggleShortcutChanged)
                    }
                    Picker("Hold to talk with", selection: Binding(
                        get: { coordinator.appState.holdToTalkInputSource },
                        set: { coordinator.updateHoldInputSource($0) }
                    )) {
                        ForEach(HoldToTalkInputSource.allCases, id: \.rawValue) { source in
                            Text(source.displayName).tag(source)
                        }
                    }
                    if coordinator.appState.holdToTalkInputSource == .alternativeShortcut {
                        LabeledContent("Hold-to-talk shortcut") {
                            KeyboardShortcuts.Recorder(for: .holdToTalk, onChange: coordinator.handleHoldShortcutChanged)
                        }
                    }
                } header: {
                    Text("Choose your shortcuts")
                } footer: {
                    if let message = coordinator.shortcutValidationMessage {
                        Label(message, systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    }
                }
            }
            .formStyle(.grouped)

            HStack {
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 480, height: 320)
    }
}

// MARK: - Button style

/// Large solid Flowstay-blue capsule used for each step's main action.
private struct OnboardingProminentButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 22)
            .padding(.vertical, 10)
            .background(Color.flowstayBlue.gradient, in: .capsule)
            .opacity(isEnabled ? 1 : 0.4)
            .brightness(configuration.isPressed ? -0.06 : 0)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

private extension ButtonStyle where Self == OnboardingProminentButtonStyle {
    static var flowstayOnboardingProminent: OnboardingProminentButtonStyle {
        OnboardingProminentButtonStyle()
    }
}
