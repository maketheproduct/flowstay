import Accessibility
import AppKit
import AVFoundation
import os
import SwiftUI

// MARK: - Permission Manager

/// Manages microphone and accessibility permissions for the app
public class PermissionManager: ObservableObject, @unchecked Sendable {
    @Published public var microphoneStatus: PermissionStatus = .notDetermined

    @Published public var accessibilityStatus: PermissionStatus = .notDetermined

    private var notificationObserver: NSObjectProtocol?
    private let logger = Logger(subsystem: "com.flowstay.core", category: "PermissionManager")

    @MainActor
    public init() {
        // Don't check permissions on init to avoid crashes
        // Permissions will be checked when needed

        // Set up listener for when app becomes active (user returns from System Preferences)
        notificationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                // Refresh permission status when app becomes active
                await self?.checkAccessibilityPermissionOnly()
            }
        }
    }

    deinit {
        // Use synchronous cleanup for deinit - we can't await in deinit
        // The observer will be cleaned up when the object is deallocated
        // Note: NotificationCenter observers using blocks are automatically removed
        // when the observer object is deallocated, so this is safe
    }

    /// Clean up resources when done
    @MainActor
    public func cleanup() {
        // Clean up notification observer
        if let observer = notificationObserver {
            NotificationCenter.default.removeObserver(observer)
            notificationObserver = nil
        }
        logger.debug("[PermissionManager] Cleaned up resources")
    }

    public var hasMicrophonePermission: Bool {
        microphoneStatus == .authorized
    }

    public var hasAccessibilityPermission: Bool {
        accessibilityStatus == .authorized
    }

    public var criticalPermissionsGranted: Bool {
        microphoneStatus == .authorized
    }

    public var allPermissionsGranted: Bool {
        microphoneStatus == .authorized &&
            accessibilityStatus == .authorized
    }

    /// Add async methods for requesting permissions
    @MainActor
    public func requestMicrophonePermission() async {
        logger.info("[PermissionManager] Requesting microphone permission...")

        // Check current status first to avoid unnecessary requests
        let currentStatus = AVAudioApplication.shared.recordPermission

        if currentStatus == .granted {
            microphoneStatus = .authorized
            return
        } else if currentStatus == .denied {
            microphoneStatus = .denied
            _ = SystemPreferencesHelper.open(.microphonePrivacy)
            return
        }

        // Request actual microphone permission only if undetermined
        let granted = await Task.detached {
            await withCheckedContinuation { continuation in
                AVAudioApplication.requestRecordPermission { granted in
                    continuation.resume(returning: granted)
                }
            }
        }.value

        // Update status
        microphoneStatus = granted ? .authorized : .denied
        logger.info("[PermissionManager] Microphone request completed: \(granted)")
    }

    @MainActor
    public func requestAccessibilityPermission() async {
        await checkAccessibilityPermissionOnly()
        guard !hasAccessibilityPermission else { return }

        if !SystemPreferencesHelper.open(.accessibilityPrivacy) {
            _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
        }
        schedulePermissionRefresh()
    }

    /// Schedules periodic permission status checks after opening System Preferences
    @MainActor
    private func schedulePermissionRefresh() {
        logger.debug("[PermissionManager] Scheduling permission status refresh...")

        // Use a simple approach: schedule a task that checks permissions periodically
        Task { @MainActor in
            let startTime = Date()
            let timeout: TimeInterval = 30 // 30 seconds

            while Date().timeIntervalSince(startTime) < timeout {
                await self.checkAccessibilityPermissionOnly()

                if self.hasAccessibilityPermission {
                    logger.info("[PermissionManager] Detected accessibility permission granted!")
                    break
                }

                // Wait 2 seconds before checking again
                try? await Task.sleep(nanoseconds: 2_000_000_000) // 2 seconds
            }

            logger.debug("[PermissionManager] Stopped checking for permission changes")
        }
    }

    @MainActor
    public func checkPermissions() async {
        logger.info("[PermissionManager] Checking permissions...")

        // Check microphone - use the same API as requestMicrophonePermission
        let audioStatus = AVAudioApplication.shared.recordPermission
        microphoneStatus = switch audioStatus {
        case .granted: .authorized
        case .denied: .denied
        case .undetermined: .notDetermined
        @unknown default: .notDetermined
        }

        // Check accessibility - safe check without prompt
        let trusted = AXIsProcessTrusted()
        accessibilityStatus = trusted ? .authorized : .notDetermined

        let currentMicrophoneStatus = microphoneStatus
        let currentAccessibilityStatus = accessibilityStatus
        logger.info("[PermissionManager] Permission check completed: Mic=\(String(describing: currentMicrophoneStatus)), Accessibility=\(String(describing: currentAccessibilityStatus))")
    }

    /// Check only accessibility permission (for periodic refresh)
    @MainActor
    public func checkAccessibilityPermissionOnly() async {
        let previousStatus = accessibilityStatus
        let trusted = AXIsProcessTrusted()
        accessibilityStatus = trusted ? .authorized : .notDetermined

        if accessibilityStatus != previousStatus {
            let currentAccessibilityStatus = accessibilityStatus
            logger.info("[PermissionManager] Accessibility permission status changed: \(String(describing: previousStatus)) -> \(String(describing: currentAccessibilityStatus))")
        }
    }
}
