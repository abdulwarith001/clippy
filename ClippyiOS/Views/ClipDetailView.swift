import SwiftUI
import UIKit

struct ClipDetailView: View {
    let item: ClipItem
    @Bindable var store: ClipStore

    @Environment(\.dismiss) private var dismiss
    @State private var zoomScale: CGFloat = 1.0
    @State private var copied = false

    private var liveItem: ClipItem {
        store.record(for: item.id) ?? item
    }

    var body: some View {
        ZStack {
            Color(.systemGroupedBackground)
                .ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Main content surface
                    if liveItem.kind == .image {
                        imageContent
                    } else {
                        VStack(alignment: .leading, spacing: 10) {
                            if let url = liveItem.validURL, let host = url.host {
                                HStack(spacing: 5) {
                                    Image(systemName: "globe")
                                        .font(.caption2)
                                    Text(url.port.map { "\(host):\($0)" } ?? host)
                                        .font(.caption2.monospaced().weight(.medium))
                                }
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 4)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                            }

                            Text(liveItem.textContent ?? "")
                                .font(liveItem.kind == .url ? .subheadline.monospaced() : .body)
                                .lineSpacing(3)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .padding(16)
                        .background(
                            Color(.secondarySystemGroupedBackground),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                    }

                    // Primary monochrome copy action
                    Button {
                        ClipboardCapture.copyToPasteboard(liveItem, store: store)
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        withAnimation(.snappy(duration: 0.2)) {
                            copied = true
                        }
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.4))
                            copied = false
                        }
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: copied ? "checkmark" : "doc.on.doc")
                                .font(.body.weight(.semibold))
                            Text(copied ? "Copied to Clipboard" : "Copy")
                                .font(.body.weight(.semibold))
                        }
                        .foregroundStyle(Color(.systemBackground))
                        .frame(maxWidth: .infinity)
                        .frame(height: 50)
                        .background(
                            copied ? Color.green : Color.primary,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)

                    if let url = liveItem.validURL {
                        Link(destination: url) {
                            HStack(spacing: 8) {
                                Image(systemName: "arrow.up.right")
                                    .font(.subheadline.weight(.semibold))
                                Text("Open Link")
                                    .font(.subheadline.weight(.semibold))
                            }
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity)
                            .frame(height: 46)
                            .background(
                                Color(.secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(Color.primary.opacity(0.1), lineWidth: 0.75)
                            )
                        }
                    }

                    // Hardware-manual style metadata card
                    VStack(spacing: 0) {
                        metaRow("Type", value: liveItem.kind.displayName)
                        Divider().opacity(0.6)
                        metaRow("Source", value: [liveItem.sourceDevice.displayName, liveItem.sourceAppName].compactMap { $0 }.joined(separator: " · "))
                        Divider().opacity(0.6)
                        metaRow("Saved", value: liveItem.updatedAt.formatted(date: .abbreviated, time: .shortened))
                        Divider().opacity(0.6)
                        metaRow("Size", value: ByteCountFormatter.string(fromByteCount: Int64(liveItem.byteSize), countStyle: .file))
                        if let w = liveItem.imageWidth, let h = liveItem.imageHeight {
                            Divider().opacity(0.6)
                            metaRow("Dimensions", value: "\(w) × \(h)")
                        }
                        Divider().opacity(0.6)
                        metaRow("Retention", value: liveItem.isPinned ? "Pinned" : "7 days")
                    }
                    .padding(.horizontal, 16)
                    .background(
                        Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                    )
                }
                .padding(16)
            }
        }
        .navigationTitle(liveItem.kind.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .tint(.primary)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Done") { dismiss() }
            }
            ToolbarItemGroup(placement: .bottomBar) {
                if let text = liveItem.textContent {
                    ShareLink(item: text)
                        .foregroundStyle(.primary)
                } else if let url = store.imageURL(for: liveItem), let img = UIImage(contentsOfFile: url.path) {
                    ShareLink(item: Image(uiImage: img), preview: SharePreview("Clippy Image", image: Image(uiImage: img)))
                        .foregroundStyle(.primary)
                }

                Spacer()

                Button {
                    store.togglePin(id: liveItem.id)
                } label: {
                    Label(liveItem.isPinned ? "Unpin" : "Pin", systemImage: liveItem.isPinned ? "pin.slash" : "pin")
                }
                .foregroundStyle(liveItem.isPinned ? .orange : .primary)

                Spacer()

                Button(role: .destructive) {
                    store.delete(id: liveItem.id)
                    dismiss()
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder
    private var imageContent: some View {
        if let url = store.imageURL(for: liveItem), let uiImage = UIImage(contentsOfFile: url.path) {
            Image(uiImage: uiImage)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .scaleEffect(zoomScale)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
                .gesture(
                    MagnificationGesture()
                        .onChanged { value in
                            zoomScale = max(1, min(4, value))
                        }
                        .onEnded { _ in
                            withAnimation { zoomScale = 1 }
                        }
                )
        } else {
            ContentUnavailableView(
                "Image still syncing…",
                systemImage: "photo",
                description: Text("Reconnect to your Mac to download this image.")
            )
            .frame(minHeight: 200)
        }
    }

    private func metaRow(_ label: String, value: String) -> some View {
        HStack {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer()
            Text(value)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.primary)
                .multilineTextAlignment(.trailing)
        }
        .padding(.vertical, 11)
    }
}
