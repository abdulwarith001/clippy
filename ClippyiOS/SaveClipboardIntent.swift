import AppIntents
import Foundation
import UIKit
import UniformTypeIdentifiers

/// Runs entirely in the background (`openAppWhenRun = false`) inside the main app target
/// (no extra App ID or App Group required on free Apple IDs).
///
/// iOS blocks non-foreground apps from reading `UIPasteboard.general` directly, so pass
/// Apple's built-in **Get Clipboard** action into `text` or `image` in Shortcuts.
struct SaveClipboardIntent: AppIntent {
    static let title: LocalizedStringResource = "Save Clipboard to Clippy"
    static let description = IntentDescription(
        "Saves text, a link, or an image passed from Shortcuts' Get Clipboard action into Clippy history without opening the app."
    )
    static let openAppWhenRun: Bool = false

    @Parameter(
        title: "Text",
        description: "Pass the output of Get Clipboard (for text or links)."
    )
    var text: String?

    @Parameter(
        title: "Image",
        description: "Optional image file from Get Clipboard."
    )
    var image: IntentFile?

    static var parameterSummary: some ParameterSummary {
        Summary("Save \(\.$text) to Clippy") {
            \.$image
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = ClipStore()

        // 1. Prefer explicit image parameter passed from Shortcuts' Get Clipboard.
        if let image {
            let data = image.data
            if !data.isEmpty, let uiImage = UIImage(data: data),
               let payload = ClipboardCapture.encodeImagePayload(from: uiImage) {
                if store.addImage(payload, sourceDevice: .iphone, sourceAppName: "Shortcut") != nil {
                    return .result(dialog: "Saved image to Clippy.")
                }
            }
            if let fallbackText = String(data: data, encoding: .utf8),
               !fallbackText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               let saved = store.addText(fallbackText, sourceDevice: .iphone, sourceAppName: "Shortcut") {
                return .result(dialog: "Saved \(saved.kind.displayName.lowercased()) to Clippy.")
            }
        }

        // 2. Save explicit text / link parameter passed from Shortcuts' Get Clipboard.
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let saved = store.addText(text, sourceDevice: .iphone, sourceAppName: "Shortcut") {
                return .result(dialog: "Saved \(saved.kind.displayName.lowercased()) to Clippy.")
            }
        }

        // 3. Fallback if invoked while Clippy happens to be in the foreground.
        if let saved = ClipboardCapture.captureCurrentPasteboard(into: store, skipIfSelfCopy: false) {
            return .result(dialog: "Saved \(saved.kind.displayName.lowercased()) to Clippy.")
        }

        return .result(
            dialog: "Nothing was passed to Clippy. Add Shortcuts' \"Get Clipboard\" action right before \"Save Clipboard to Clippy\" so iOS allows background saving."
        )
    }
}

struct ClippyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: SaveClipboardIntent(),
            phrases: [
                "Save clipboard to \(.applicationName)",
                "Clip this with \(.applicationName)"
            ],
            shortTitle: "Save Clipboard",
            systemImageName: "paperclip"
        )
    }
}
