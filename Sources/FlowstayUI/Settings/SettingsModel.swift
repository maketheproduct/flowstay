import FlowstayCore
import Observation
import SwiftUI

public enum SettingsSection: String, CaseIterable, Identifiable, Hashable {
    case general
    case shortcuts
    case personas
    case history
    case permissions

    public var id: String {
        rawValue
    }

    var title: String {
        switch self {
        case .general: "General"
        case .shortcuts: "Shortcuts"
        case .personas: "Personas"
        case .history: "History"
        case .permissions: "Permissions"
        }
    }

    var symbol: String {
        switch self {
        case .general: "gearshape"
        case .shortcuts: "keyboard"
        case .personas: "theatermask.and.paintbrush"
        case .history: "clock.arrow.circlepath"
        case .permissions: "lock.shield"
        }
    }

    var tint: Color {
        switch self {
        case .general: .gray
        case .shortcuts: .indigo
        case .personas: .purple
        case .history: .orange
        case .permissions: .blue
        }
    }
}

/// Everything the settings screens show about the app's services. The settings views read only
/// this and `AppState`, so they can be rendered in any state (the design gallery does exactly that)
/// and they don't redraw for engine changes they don't display.
@Observable
public final class SettingsStatus {
    // Speech engine
    public var isModelsReady = false
    public var engineError: String?

    // Permissions
    public var hasMicrophonePermission = false
    public var hasAccessibilityPermission = false
    public var notificationsGranted = false

    /// Startup recovery
    public var recoveryNeeded = false

    // Updates
    public var appVersion = ""
    public var isUpdaterAvailable = true
    public var updaterUnavailableReason: String?
    public var isCheckingForUpdates = false

    // AI providers
    public var appleIntelligenceStatus: AIProviderStatus = .notConfigured(reason: "Checking Apple Intelligence…")
    public var claudeCodeStatus: AIProviderStatus = .notConfigured(reason: "Checking Claude Code…")
    public var isOpenRouterConnected = false
    public var isOpenRouterAuthenticating = false
    public var openRouterAuthError: String?

    public init() {}

    public var criticalPermissionsGranted: Bool {
        hasMicrophonePermission
    }

    func providerStatus(for providerId: String?) -> AIProviderStatus {
        switch providerId {
        case AIProviderIdentifier.openRouter.rawValue:
            if isOpenRouterConnected {
                return .available
            }
            return .notConfigured(reason: "Connect your OpenRouter account")
        case AIProviderIdentifier.claudeCode.rawValue:
            return claudeCodeStatus
        default:
            return appleIntelligenceStatus
        }
    }
}

/// What the settings screens can ask the app to do.
public struct SettingsActions {
    public var downloadModel: () -> Void = {}
    public var checkForUpdates: () -> Void = {}
    public var openRecovery: () -> Void = {}
    public var requestMicrophone: () -> Void = {}
    public var requestAccessibility: () -> Void = {}
    public var requestNotifications: () -> Void = {}
    public var connectOpenRouter: () -> Void = {}
    public var disconnectOpenRouter: () -> Void = {}
    public var refreshOpenRouterModels: () -> Void = {}
    public var recheckClaudeCode: () -> Void = {}
    public var refreshProviders: () -> Void = {}

    public init() {}
}
