import Foundation
import LocalAuthentication
import Observation

@MainActor
@Observable
final class AppLockManager {
    private static let enabledKey = "com.clippy.ios.appLockEnabled.v1"

    private(set) var isEnabled: Bool
    private(set) var isUnlocked: Bool
    private(set) var lastError: String?

    init() {
        let enabled = UserDefaults.standard.bool(forKey: Self.enabledKey)
        self.isEnabled = enabled
        self.isUnlocked = !enabled
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if !enabled {
            isUnlocked = true
            lastError = nil
        }
    }

    func lockIfNeeded() {
        if isEnabled {
            isUnlocked = false
        }
    }

    func unlock() {
        guard isEnabled else {
            isUnlocked = true
            return
        }
        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            lastError = error?.localizedDescription ?? "Face ID / Passcode authentication is unavailable."
            return
        }

        context.evaluatePolicy(
            .deviceOwnerAuthentication,
            localizedReason: "Unlock Clippy to access your clipboard history."
        ) { success, evalError in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if success {
                    self.isUnlocked = true
                    self.lastError = nil
                } else {
                    self.lastError = evalError?.localizedDescription
                }
            }
        }
    }
}
