import CoreGraphics
import ImageIO
import UIKit
import UniformTypeIdentifiers

enum ClipboardCapture {
    private static let selfCopiedHashKey = "com.clippy.ios.lastSelfCopiedHash.v1"
    private static let lastSelfChangeCountKey = "com.clippy.ios.lastSelfChangeCount.v1"

    static func markSelfCopy(hash: String, changeCount: Int) {
        UserDefaults.standard.set(hash, forKey: selfCopiedHashKey)
        UserDefaults.standard.set(changeCount, forKey: lastSelfChangeCountKey)
    }

    @MainActor
    static func copyToPasteboard(_ item: ClipItem, store: ClipStore) {
        let pb = UIPasteboard.general
        switch item.kind {
        case .text, .url:
            guard let text = item.textContent else { return }
            if let url = item.validURL {
                pb.url = url
                pb.string = text
            } else {
                pb.string = text
            }
            markSelfCopy(hash: item.contentHash, changeCount: pb.changeCount)
        case .image:
            guard let data = store.loadImageData(for: item),
                  let image = UIImage(data: data) else { return }
            pb.image = image
            markSelfCopy(hash: item.contentHash, changeCount: pb.changeCount)
        }
    }

    /// Reads the current iOS pasteboard (if user granted/triggered access) and saves to `ClipStore`.
    @MainActor
    @discardableResult
    static func captureCurrentPasteboard(into store: ClipStore, skipIfSelfCopy: Bool = true) -> ClipItem? {
        let pb = UIPasteboard.general
        if skipIfSelfCopy {
            let savedChangeCount = UserDefaults.standard.integer(forKey: lastSelfChangeCountKey)
            if savedChangeCount != 0 && savedChangeCount == pb.changeCount {
                return nil
            }
        }

        if pb.hasURLs, let url = pb.url {
            let text = url.absoluteString
            if shouldSkipHash(ClipItem.sha256Hex(text), skipIfSelfCopy: skipIfSelfCopy) { return nil }
            return store.addText(text, sourceDevice: .iphone, sourceAppName: "iOS")
        }

        if pb.hasStrings, let string = pb.string,
           !string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if shouldSkipHash(ClipItem.sha256Hex(string), skipIfSelfCopy: skipIfSelfCopy) { return nil }
            return store.addText(string, sourceDevice: .iphone, sourceAppName: "iOS")
        }

        if pb.hasImages, let image = pb.image,
           let payload = encodeImagePayload(from: image) {
            if shouldSkipHash(ClipItem.sha256Hex(payload.data), skipIfSelfCopy: skipIfSelfCopy) { return nil }
            return store.addImage(payload, sourceDevice: .iphone, sourceAppName: "iOS")
        }

        return nil
    }

    /// Handles `UIPasteControl` item providers directly without triggering the iOS 16+ "Allow Paste" alert.
    @MainActor
    static func handlePasteProviders(_ providers: [NSItemProvider], into store: ClipStore, completion: @escaping @MainActor (ClipItem?) -> Void) {
        guard let provider = providers.first else {
            completion(nil)
            return
        }

        if provider.canLoadObject(ofClass: URL.self) {
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                Task { @MainActor in
                    let saved = url.flatMap { store.addText($0.absoluteString, sourceDevice: .iphone, sourceAppName: "Paste") }
                    completion(saved)
                }
            }
            return
        }

        if provider.canLoadObject(ofClass: NSString.self) {
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                let text = object as? String
                Task { @MainActor in
                    let saved = text.flatMap { store.addText($0, sourceDevice: .iphone, sourceAppName: "Paste") }
                    completion(saved)
                }
            }
            return
        }

        if provider.canLoadObject(ofClass: UIImage.self) {
            _ = provider.loadObject(ofClass: UIImage.self) { object, _ in
                let image = object as? UIImage
                let payload = image.flatMap { encodeImagePayload(from: $0) }
                Task { @MainActor in
                    let saved = payload.flatMap { store.addImage($0, sourceDevice: .iphone, sourceAppName: "Paste") }
                    completion(saved)
                }
            }
            return
        }

        completion(nil)
    }

    private static func shouldSkipHash(_ hash: String, skipIfSelfCopy: Bool) -> Bool {
        guard skipIfSelfCopy else { return false }
        let lastHash = UserDefaults.standard.string(forKey: selfCopiedHashKey)
        return lastHash == hash
    }

    static func encodeImagePayload(from image: UIImage) -> ClipImagePayload? {
        guard let cgImage = normalizedCGImage(from: image) else { return nil }
        let origW = cgImage.width
        let origH = cgImage.height
        guard origW > 0, origH > 0 else { return nil }

        let maxDim = ClipConstants.maxImageDimension
        let finalImage: CGImage
        if max(origW, origH) > maxDim,
           let resized = resizeCGImage(cgImage, maxDimension: maxDim) {
            finalImage = resized
        } else {
            finalImage = cgImage
        }

        if let png = encode(finalImage, type: .png, quality: nil), png.count <= 2 * 1024 * 1024 {
            return ClipImagePayload(data: png, fileExtension: "png", width: finalImage.width, height: finalImage.height)
        }
        if let jpg = encode(finalImage, type: .jpeg, quality: 0.82) {
            return ClipImagePayload(data: jpg, fileExtension: "jpg", width: finalImage.width, height: finalImage.height)
        }
        return nil
    }

    private static func normalizedCGImage(from image: UIImage) -> CGImage? {
        if image.imageOrientation == .up, let cg = image.cgImage {
            return cg
        }
        let renderer = UIGraphicsImageRenderer(size: image.size)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }.cgImage
    }

    private static func resizeCGImage(_ image: CGImage, maxDimension: Int) -> CGImage? {
        let w = image.width
        let h = image.height
        let scale = Double(maxDimension) / Double(max(w, h))
        let newW = max(1, Int(Double(w) * scale))
        let newH = max(1, Int(Double(h) * scale))
        let colorSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: newW,
            height: newH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return nil
        }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: newW, height: newH))
        return ctx.makeImage()
    }

    private static func encode(_ image: CGImage, type: UTType, quality: Double?) -> Data? {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil) else {
            return nil
        }
        var options: [CFString: Any] = [:]
        if let quality {
            options[kCGImageDestinationLossyCompressionQuality] = quality
        }
        CGImageDestinationAddImage(dest, image, options as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
