import AppKit
import CoreGraphics
import ImageIO
import Observation
import UniformTypeIdentifiers

@MainActor
@Observable
final class PasteboardWatcher {
    private static let excludedBundleIDsKey = "com.clippy.mac.excludedBundleIDs.v1"
    private static let defaultExcludedBundleIDs: [String] = [
        "com.1password.1password",
        "com.agilebits.onepassword7",
        "com.bitwarden.desktop",
        "com.apple.keychainaccess",
        "com.apple.Passwords"
    ]

    private(set) var isPaused = false
    private(set) var excludedBundleIDs: [String]
    private(set) var lastCapturedSummary: String?

    @ObservationIgnored private let store: ClipStore
    @ObservationIgnored private let pasteboard = NSPasteboard.general
    @ObservationIgnored private var lastChangeCount: Int
    @ObservationIgnored private var pollTimer: Timer?
    @ObservationIgnored private var pruneTimer: Timer?
    @ObservationIgnored private var suppressedChangeCount: Int?

    init(store: ClipStore) {
        self.store = store
        self.lastChangeCount = NSPasteboard.general.changeCount
        if let saved = UserDefaults.standard.stringArray(forKey: Self.excludedBundleIDsKey) {
            self.excludedBundleIDs = saved
        } else {
            self.excludedBundleIDs = Self.defaultExcludedBundleIDs
        }
    }

    func start() {
        stop()
        lastChangeCount = pasteboard.changeCount
        pollTimer = Timer.scheduledTimer(withTimeInterval: 0.4, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.checkPasteboard()
            }
        }
        pruneTimer = Timer.scheduledTimer(withTimeInterval: 15 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.store.pruneExpired()
            }
        }
    }

    func stop() {
        pollTimer?.invalidate()
        pollTimer = nil
        pruneTimer?.invalidate()
        pruneTimer = nil
    }

    func setPaused(_ paused: Bool) {
        isPaused = paused
        if !paused {
            lastChangeCount = pasteboard.changeCount
        }
    }

    func addExcludedBundleID(_ bundleID: String) {
        let trimmed = bundleID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !excludedBundleIDs.contains(trimmed) else { return }
        excludedBundleIDs.append(trimmed)
        UserDefaults.standard.set(excludedBundleIDs, forKey: Self.excludedBundleIDsKey)
    }

    func removeExcludedBundleID(_ bundleID: String) {
        excludedBundleIDs.removeAll(where: { $0 == bundleID })
        UserDefaults.standard.set(excludedBundleIDs, forKey: Self.excludedBundleIDsKey)
    }

    func copyItemToPasteboard(_ item: ClipItem) {
        pasteboard.clearContents()
        switch item.kind {
        case .text, .url:
            if let text = item.textContent {
                pasteboard.setString(text, forType: .string)
                if let url = item.validURL {
                    pasteboard.setString(url.absoluteString, forType: .URL)
                }
            }
        case .image:
            if let data = store.loadImageData(for: item), let image = NSImage(data: data) {
                pasteboard.writeObjects([image])
            }
        }
        suppressedChangeCount = pasteboard.changeCount
        lastChangeCount = pasteboard.changeCount
    }

    private func checkPasteboard() {
        let currentCount = pasteboard.changeCount
        guard currentCount != lastChangeCount else { return }
        lastChangeCount = currentCount

        if let suppressed = suppressedChangeCount, suppressed == currentCount {
            suppressedChangeCount = nil
            return
        }
        guard !isPaused else { return }

        let types = pasteboard.types ?? []
        let typeNames = Set(types.map(\.rawValue))

        // Always respect macOS password-manager concealed flag.
        if typeNames.contains("org.nspasteboard.ConcealedType") {
            return
        }

        let frontApp = NSWorkspace.shared.frontmostApplication
        let bundleID = frontApp?.bundleIdentifier ?? ""
        if !bundleID.isEmpty && excludedBundleIDs.contains(where: { bundleID.caseInsensitiveCompare($0) == .orderedSame }) {
            return
        }
        let appName = frontApp?.localizedName

        // Prefer image extraction when pasteboard contains an image and no non-empty plain text
        // (avoids misclassifying rich web copy as image-only, while catching screenshots & photo copies).
        let text = pasteboard.string(forType: .string)
        let hasUsableText = (text?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
        let hasImageType = typeNames.contains(NSPasteboard.PasteboardType.png.rawValue)
            || typeNames.contains(NSPasteboard.PasteboardType.tiff.rawValue)

        if hasImageType && !hasUsableText {
            if let imagePayload = extractImagePayload() {
                if let saved = store.addImage(imagePayload, sourceDevice: .mac, sourceAppName: appName) {
                    lastCapturedSummary = saved.previewText
                }
            }
            return
        }

        if let text, hasUsableText {
            if let saved = store.addText(text, sourceDevice: .mac, sourceAppName: appName) {
                lastCapturedSummary = saved.previewText
            }
            return
        }

        if let urlString = pasteboard.string(forType: .URL),
           !urlString.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if let saved = store.addText(urlString, sourceDevice: .mac, sourceAppName: appName) {
                lastCapturedSummary = saved.previewText
            }
            return
        }

        if hasImageType, let imagePayload = extractImagePayload() {
            if let saved = store.addImage(imagePayload, sourceDevice: .mac, sourceAppName: appName) {
                lastCapturedSummary = saved.previewText
            }
        }
    }

    private func extractImagePayload() -> ClipImagePayload? {
        let rawData: Data?
        if let png = pasteboard.data(forType: .png) {
            rawData = png
        } else if let tiff = pasteboard.data(forType: .tiff) {
            rawData = tiff
        } else if let image = NSImage(pasteboard: pasteboard), let tiff = image.tiffRepresentation {
            rawData = tiff
        } else {
            rawData = nil
        }

        guard let data = rawData,
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let origW = props?[kCGImagePropertyPixelWidth] as? Int ?? 0
        let origH = props?[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard origW > 0, origH > 0 else { return nil }

        let maxDim = ClipConstants.maxImageDimension
        let cgImage: CGImage?
        if max(origW, origH) > maxDim {
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxDim
            ]
            cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        } else {
            cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil)
        }

        guard let finalImage = cgImage else { return nil }
        let outW = finalImage.width
        let outH = finalImage.height

        // Preserve crisp PNG for smaller images (< 2 MB); re-encode large images as JPEG (0.82).
        if let pngData = encodeImage(finalImage, type: .png, quality: nil), pngData.count <= 2 * 1024 * 1024 {
            return ClipImagePayload(data: pngData, fileExtension: "png", width: outW, height: outH)
        }
        if let jpgData = encodeImage(finalImage, type: .jpeg, quality: 0.82) {
            return ClipImagePayload(data: jpgData, fileExtension: "jpg", width: outW, height: outH)
        }
        return nil
    }

    private func encodeImage(_ image: CGImage, type: UTType, quality: Double?) -> Data? {
        let mutableData = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(mutableData, type.identifier as CFString, 1, nil) else {
            return nil
        }
        var options: [CFString: Any] = [:]
        if let quality {
            options[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return mutableData as Data
    }
}
