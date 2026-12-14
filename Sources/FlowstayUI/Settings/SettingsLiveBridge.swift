import AppKit
import Combine
import FlowstayCore

/// Keeps a `SettingsStatus` in sync with the real services while the settings window is open, and
/// provides the actions that drive them.
@MainActor
public final class SettingsLiveBridge {
    public let status = SettingsStatus()
    private(set) var actions = SettingsActions()

    private let engineCoordinator: EngineCoordinatorViewModel
    private let permissionManager: PermissionManager
    private let updateManager = UpdateManager.shared
    private let oauthManager = OpenRouterOAuthManager.shared
    private let claudeCodeProvider = ClaudeCodeProvider()
    private var cancellables = Set<AnyCancellable>()

    public init(engineCoordinator: EngineCoordinatorViewModel, permissionManager: PermissionManager) {
        self.engineCoordinator = engineCoordinator
        self.permissionManager = permissionManager
        actions = makeActions()
        observeServices()
        refreshAll()
    }

    /// Re-reads everything, including statuses that have to be fetched (notifications, Claude Code).
    public func refreshAll() {
        syncEngine()
        syncPermissions()
        syncUpdates()
        syncOpenRouter()
        status.recoveryNeeded = StartupRecoveryManager.shared.snapshot.isDegradedLaunch
        refreshAppleIntelligence()
        Task {
            await refreshClaudeCode()
            status.notificationsGranted = await NotificationManager.shared.checkPermissionStatus()
            await oauthManager.checkConnectionStatus()
            if oauthManager.isConnected {
                await OpenRouterModelCache.shared.refreshIfNeeded()
            }
        }
    }

    private func observeServices() {
        // Only the engine properties settings shows; audio levels never reach the settings window.
        engineCoordinator.$isModelsReady
            .combineLatest(engineCoordinator.$engineError)
            .removeDuplicates { $0 == $1 }
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncEngine() }
            .store(in: &cancellables)

        permissionManager.$microphoneStatus
            .combineLatest(permissionManager.$accessibilityStatus)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncPermissions() }
            .store(in: &cancellables)

        updateManager.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncUpdates() }
            .store(in: &cancellables)

        oauthManager.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.syncOpenRouter() }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: .openRouterAuthenticationCompleted)
            .receive(on: DispatchQueue.main)
            .sink { _ in Task { await OpenRouterModelCache.shared.refresh() } }
            .store(in: &cancellables)
    }

    private func syncEngine() {
        status.isModelsReady = engineCoordinator.isModelsReady
        status.engineError = engineCoordinator.engineError
    }

    private func syncPermissions() {
        status.hasMicrophonePermission = permissionManager.hasMicrophonePermission
        status.hasAccessibilityPermission = permissionManager.hasAccessibilityPermission
    }

    private func syncUpdates() {
        status.appVersion = updateManager.currentVersion
        status.isUpdaterAvailable = updateManager.isUpdaterAvailable
        status.updaterUnavailableReason = updateManager.unavailableReason
        status.isCheckingForUpdates = updateManager.isCheckingForUpdates
    }

    private func syncOpenRouter() {
        status.isOpenRouterConnected = oauthManager.isConnected
        status.isOpenRouterAuthenticating = oauthManager.isAuthenticating
        status.openRouterAuthError = oauthManager.authError
    }

    private func refreshAppleIntelligence() {
        status.appleIntelligenceStatus = switch AppleIntelligenceHelper.getStatus() {
        case .available: .available
        case .notEnabled: .notConfigured(reason: "Turn on Apple Intelligence in System Settings")
        case .deviceNotEligible: .unavailable(reason: "This Mac doesn't support Apple Intelligence")
        case .modelNotReady: .unavailable(reason: "Apple Intelligence is still downloading")
        case .unavailable: .unavailable(reason: "Apple Intelligence is unavailable")
        }
    }

    private func refreshClaudeCode() async {
        status.claudeCodeStatus = await claudeCodeProvider.getStatus()
    }

    private func makeActions() -> SettingsActions {
        var actions = SettingsActions()
        actions.downloadModel = { [engineCoordinator] in
            Task { await engineCoordinator.preInitializeAllModels() }
        }
        actions.checkForUpdates = { [updateManager] in updateManager.checkForUpdates() }
        actions.openRecovery = { MenuBarHelper.openRecovery() }
        actions.requestMicrophone = { [permissionManager] in
            Task { await permissionManager.requestMicrophonePermission() }
        }
        actions.requestAccessibility = { [permissionManager] in
            Task { await permissionManager.requestAccessibilityPermission() }
        }
        actions.requestNotifications = { [weak self] in
            Task {
                let granted = await NotificationManager.shared.requestPermissions()
                self?.status.notificationsGranted = granted
            }
        }
        actions.connectOpenRouter = { [oauthManager] in oauthManager.startAuthentication() }
        actions.disconnectOpenRouter = { [oauthManager] in
            Task { await oauthManager.disconnect() }
        }
        actions.refreshOpenRouterModels = {
            Task { await OpenRouterModelCache.shared.refresh() }
        }
        actions.recheckClaudeCode = { [weak self] in
            Task { await self?.refreshClaudeCode() }
        }
        actions.refreshProviders = { [weak self] in
            self?.refreshAppleIntelligence()
            Task { await self?.refreshClaudeCode() }
        }
        return actions
    }
}
