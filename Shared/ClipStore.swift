import Foundation
import Observation

struct ClipImagePayload: Sendable {
    let data: Data
    let fileExtension: String
    let width: Int
    let height: Int
}

@MainActor
@Observable
final class ClipStore {
    private(set) var items: [ClipItem] = []
    private(set) var lastError: String?

    @ObservationIgnored private var allRecords: [ClipItem] = []
    @ObservationIgnored private let baseDirectory: URL
    @ObservationIgnored private let indexURL: URL
    @ObservationIgnored private let imagesDirectory: URL
    @ObservationIgnored private let retentionInterval: TimeInterval
    @ObservationIgnored private let fileManager = FileManager.default

    var onLocalUpsert: ((ClipItem, Data?) -> Void)?
    var onLocalDelete: ((UUID, Date) -> Void)?

    init(
        baseDirectory: URL? = nil,
        retentionInterval: TimeInterval = ClipConstants.retentionSeconds
    ) {
        if let baseDirectory {
            self.baseDirectory = baseDirectory
        } else {
            let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            self.baseDirectory = appSupport.appendingPathComponent(ClipConstants.appSupportFolderName, isDirectory: true)
        }
        self.indexURL = self.baseDirectory.appendingPathComponent("index.json")
        self.imagesDirectory = self.baseDirectory.appendingPathComponent("Images", isDirectory: true)
        self.retentionInterval = retentionInterval

        ensureDirectories()
        loadFromDisk()
        pruneExpired()
    }

    var totalStorageBytes: Int {
        allRecords.reduce(0) { partial, item in
            item.isDeleted ? partial : partial + item.byteSize
        }
    }

    var imageCount: Int {
        items.filter { $0.kind == .image }.count
    }

    var knownDigests: [String: Date] {
        var map: [String: Date] = [:]
        map.reserveCapacity(allRecords.count)
        for record in allRecords {
            map[record.id.uuidString] = record.updatedAt
        }
        return map
    }

    func record(for id: UUID) -> ClipItem? {
        allRecords.first(where: { $0.id == id })
    }

    func imageURL(for item: ClipItem) -> URL? {
        guard let filename = item.imageFilename, !filename.isEmpty else { return nil }
        return imagesDirectory.appendingPathComponent(filename)
    }

    func loadImageData(for item: ClipItem) -> Data? {
        guard let url = imageURL(for: item) else { return nil }
        return try? Data(contentsOf: url)
    }

    func hasImageFile(for item: ClipItem) -> Bool {
        guard let url = imageURL(for: item) else { return false }
        return fileManager.fileExists(atPath: url.path)
    }

    // MARK: - Local Mutations

    @discardableResult
    func addText(
        _ rawText: String,
        sourceDevice: ClipSourceDevice,
        sourceAppName: String? = nil,
        notifySync: Bool = true
    ) -> ClipItem? {
        guard !rawText.isEmpty else { return nil }
        let trimmedCheck = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedCheck.isEmpty else { return nil }

        let now = Date()
        let hash = ClipItem.sha256Hex(rawText)
        let kind = ClipItem.detectTextKind(rawText)

        if let idx = allRecords.firstIndex(where: { !$0.isDeleted && $0.kind != .image && $0.contentHash == hash }) {
            allRecords[idx].updatedAt = now
            allRecords[idx].createdAt = now
            allRecords[idx].sourceDevice = sourceDevice
            if let sourceAppName, !sourceAppName.isEmpty {
                allRecords[idx].sourceAppName = sourceAppName
            }
            let updated = allRecords[idx]
            persistAndRefresh()
            if notifySync {
                onLocalUpsert?(updated, nil)
            }
            return updated
        }

        let item = ClipItem(
            kind: kind,
            createdAt: now,
            updatedAt: now,
            textContent: rawText,
            imageFilename: nil,
            imageWidth: nil,
            imageHeight: nil,
            byteSize: rawText.utf8.count,
            contentHash: hash,
            sourceDevice: sourceDevice,
            sourceAppName: sourceAppName,
            isPinned: false,
            isDeleted: false
        )
        allRecords.append(item)
        persistAndRefresh()
        if notifySync {
            onLocalUpsert?(item, nil)
        }
        return item
    }

    @discardableResult
    func addImage(
        _ payload: ClipImagePayload,
        sourceDevice: ClipSourceDevice,
        sourceAppName: String? = nil,
        notifySync: Bool = true
    ) -> ClipItem? {
        guard !payload.data.isEmpty, payload.data.count <= ClipConstants.maxImageBytes else {
            lastError = "Image exceeds \(ClipConstants.maxImageBytes / (1024 * 1024)) MB limit."
            return nil
        }

        let now = Date()
        let hash = ClipItem.sha256Hex(payload.data)

        if let idx = allRecords.firstIndex(where: { !$0.isDeleted && $0.kind == .image && $0.contentHash == hash }) {
            allRecords[idx].updatedAt = now
            allRecords[idx].createdAt = now
            allRecords[idx].sourceDevice = sourceDevice
            if let sourceAppName, !sourceAppName.isEmpty {
                allRecords[idx].sourceAppName = sourceAppName
            }
            let updated = allRecords[idx]
            persistAndRefresh()
            if notifySync {
                let data = loadImageData(for: updated)
                onLocalUpsert?(updated, data)
            }
            return updated
        }

        let id = UUID()
        let ext = payload.fileExtension.isEmpty ? "jpg" : payload.fileExtension.lowercased()
        let filename = "\(id.uuidString).\(ext)"
        let targetURL = imagesDirectory.appendingPathComponent(filename)

        do {
            try payload.data.write(to: targetURL, options: .atomic)
        } catch {
            lastError = "Could not save image to disk: \(error.localizedDescription)"
            return nil
        }

        let item = ClipItem(
            id: id,
            kind: .image,
            createdAt: now,
            updatedAt: now,
            textContent: nil,
            imageFilename: filename,
            imageWidth: payload.width,
            imageHeight: payload.height,
            byteSize: payload.data.count,
            contentHash: hash,
            sourceDevice: sourceDevice,
            sourceAppName: sourceAppName,
            isPinned: false,
            isDeleted: false
        )
        allRecords.append(item)
        lastError = nil
        persistAndRefresh()
        if notifySync {
            onLocalUpsert?(item, payload.data)
        }
        return item
    }

    func togglePin(id: UUID, notifySync: Bool = true) {
        guard let idx = allRecords.firstIndex(where: { $0.id == id && !$0.isDeleted }) else { return }
        allRecords[idx].isPinned.toggle()
        allRecords[idx].updatedAt = Date()
        let updated = allRecords[idx]
        persistAndRefresh()
        if notifySync {
            onLocalUpsert?(updated, nil)
        }
    }

    func delete(id: UUID, notifySync: Bool = true) {
        deleteMultiple(ids: [id], notifySync: notifySync)
    }

    func deleteMultiple(ids: Set<UUID>, notifySync: Bool = true) {
        guard !ids.isEmpty else { return }
        let now = Date()
        var deletedIDs: [UUID] = []

        for idx in allRecords.indices {
            let recordID = allRecords[idx].id
            guard ids.contains(recordID), !allRecords[idx].isDeleted else { continue }
            removeImageFile(for: allRecords[idx])
            allRecords[idx].isDeleted = true
            allRecords[idx].isPinned = false
            allRecords[idx].textContent = nil
            allRecords[idx].imageFilename = nil
            allRecords[idx].imageWidth = nil
            allRecords[idx].imageHeight = nil
            allRecords[idx].byteSize = 0
            allRecords[idx].updatedAt = now
            deletedIDs.append(recordID)
        }

        guard !deletedIDs.isEmpty else { return }
        persistAndRefresh()
        if notifySync {
            for id in deletedIDs {
                onLocalDelete?(id, now)
            }
        }
    }

    func clearAll(includePinned: Bool = true, notifySync: Bool = true) {
        let now = Date()
        var deletedIDs: [UUID] = []
        for idx in allRecords.indices {
            if allRecords[idx].isDeleted { continue }
            if !includePinned && allRecords[idx].isPinned { continue }
            removeImageFile(for: allRecords[idx])
            deletedIDs.append(allRecords[idx].id)
            allRecords[idx].isDeleted = true
            allRecords[idx].isPinned = false
            allRecords[idx].textContent = nil
            allRecords[idx].imageFilename = nil
            allRecords[idx].imageWidth = nil
            allRecords[idx].imageHeight = nil
            allRecords[idx].byteSize = 0
            allRecords[idx].updatedAt = now
        }
        guard !deletedIDs.isEmpty else { return }
        persistAndRefresh()
        if notifySync {
            for id in deletedIDs {
                onLocalDelete?(id, now)
            }
        }
    }

    // MARK: - Remote Sync Merge (Last-Write-Wins)

    func computeDelta(for remoteDigests: [String: Date]) -> SyncDeltaPayload {
        pruneExpired()
        var outgoing: [ClipItem] = []
        for record in allRecords {
            if let remoteUpdatedAt = remoteDigests[record.id.uuidString] {
                if record.updatedAt > remoteUpdatedAt {
                    outgoing.append(record)
                }
            } else {
                outgoing.append(record)
            }
        }

        let localMap = knownDigests
        var neededIDs: [UUID] = []
        for (idStr, remoteUpdatedAt) in remoteDigests {
            guard let uuid = UUID(uuidString: idStr) else { continue }
            if let localUpdatedAt = localMap[idStr] {
                if remoteUpdatedAt > localUpdatedAt {
                    neededIDs.append(uuid)
                }
            } else {
                neededIDs.append(uuid)
            }
        }

        let neededImageIDs = allRecords
            .filter { !$0.isDeleted && $0.kind == .image && !hasImageFile(for: $0) }
            .map(\.id)

        return SyncDeltaPayload(
            items: outgoing,
            neededItemIDs: neededIDs,
            neededImageIDs: neededImageIDs
        )
    }

    func applyRemoteItem(_ incoming: ClipItem, inlineImage: Data? = nil) {
        let cutoff = Date().addingTimeInterval(-retentionInterval)
        if !incoming.isPinned && !incoming.isDeleted && incoming.updatedAt < cutoff {
            return
        }
        if incoming.isDeleted && incoming.updatedAt < cutoff {
            return
        }

        if let idx = allRecords.firstIndex(where: { $0.id == incoming.id }) {
            guard incoming.updatedAt > allRecords[idx].updatedAt else { return }
            if incoming.isDeleted {
                removeImageFile(for: allRecords[idx])
            }
            allRecords[idx] = incoming
        } else {
            allRecords.append(incoming)
        }

        if !incoming.isDeleted, incoming.kind == .image, let inlineImage, let filename = incoming.imageFilename {
            saveImageFile(data: inlineImage, filename: filename)
        }

        persistAndRefresh()
    }

    func applyRemoteDelete(id: UUID, updatedAt: Date) {
        if let idx = allRecords.firstIndex(where: { $0.id == id }) {
            guard updatedAt >= allRecords[idx].updatedAt else { return }
            removeImageFile(for: allRecords[idx])
            allRecords[idx].isDeleted = true
            allRecords[idx].isPinned = false
            allRecords[idx].textContent = nil
            allRecords[idx].imageFilename = nil
            allRecords[idx].imageWidth = nil
            allRecords[idx].imageHeight = nil
            allRecords[idx].byteSize = 0
            allRecords[idx].updatedAt = updatedAt
        } else {
            let tombstone = ClipItem(
                id: id,
                kind: .text,
                createdAt: updatedAt,
                updatedAt: updatedAt,
                textContent: nil,
                byteSize: 0,
                contentHash: "",
                sourceDevice: .mac,
                isPinned: false,
                isDeleted: true
            )
            allRecords.append(tombstone)
        }
        persistAndRefresh()
    }

    func saveRemoteImage(itemID: UUID, filename: String, data: Data) {
        guard let record = allRecords.first(where: { $0.id == itemID && !$0.isDeleted }),
              data.count <= ClipConstants.maxImageBytes else {
            return
        }
        let targetName = record.imageFilename ?? filename
        saveImageFile(data: data, filename: targetName)
        refreshPublishedItems()
    }

    @discardableResult
    func pruneExpired(referenceDate: Date = Date()) -> Int {
        let cutoff = referenceDate.addingTimeInterval(-retentionInterval)
        var removedCount = 0

        allRecords.removeAll { record in
            if record.isPinned && !record.isDeleted {
                return false
            }
            if record.updatedAt < cutoff {
                if !record.isDeleted {
                    removeImageFile(for: record)
                }
                removedCount += 1
                return true
            }
            return false
        }

        if removedCount > 0 {
            persistAndRefresh()
        }
        return removedCount
    }

    // MARK: - Persistence Helpers

    private func ensureDirectories() {
        do {
            try fileManager.createDirectory(at: baseDirectory, withIntermediateDirectories: true)
            try fileManager.createDirectory(at: imagesDirectory, withIntermediateDirectories: true)
        } catch {
            lastError = "Failed to initialize storage folder: \(error.localizedDescription)"
        }
    }

    func reloadFromDisk() {
        loadFromDisk()
        pruneExpired()
    }

    private func loadFromDisk() {
        guard fileManager.fileExists(atPath: indexURL.path) else {
            allRecords = []
            refreshPublishedItems()
            return
        }
        do {
            let data = try Data(contentsOf: indexURL)
            allRecords = try JSONDecoder.clippy.decode([ClipItem].self, from: data)
            lastError = nil
        } catch {
            lastError = "Could not read saved clip history: \(error.localizedDescription)"
            allRecords = []
        }
        refreshPublishedItems()
    }

    private func persistAndRefresh() {
        refreshPublishedItems()
        do {
            let data = try JSONEncoder.clippy.encode(allRecords)
            try data.write(to: indexURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "Could not save clip history: \(error.localizedDescription)"
        }
    }

    private func refreshPublishedItems() {
        items = allRecords
            .filter { !$0.isDeleted }
            .sorted { lhs, rhs in
                if lhs.isPinned != rhs.isPinned {
                    return lhs.isPinned && !rhs.isPinned
                }
                return lhs.updatedAt > rhs.updatedAt
            }
    }

    private func saveImageFile(data: Data, filename: String) {
        let safeName = (filename as NSString).lastPathComponent
        let targetURL = imagesDirectory.appendingPathComponent(safeName)
        do {
            try data.write(to: targetURL, options: .atomic)
        } catch {
            lastError = "Failed to store synced image: \(error.localizedDescription)"
        }
    }

    private func removeImageFile(for item: ClipItem) {
        guard let url = imageURL(for: item) else { return }
        if fileManager.fileExists(atPath: url.path) {
            try? fileManager.removeItem(at: url)
        }
    }
}
