import Foundation
import ImageIO

/// Only the signed catalog can turn an ID into a network request.
actor OnlineCardLibrary {
    private let configuration: CardServiceConfiguration
    private var storage: CardServiceStorage
    private let transfers: CardTransfers
    private let clock: @Sendable () -> Date
    private let bundledIndex: URL?
    private var bundled: BundledCardIndex?
    private var state: CardServiceStorage.State
    private var active: OnlineCardCatalog?
    private var index: CardIndex?
    private var thumbnails: Set<String> = []
    private var walletIDs: Set<String> = []
    private var newest: CardServiceManifest?
    private var wifiOnly: Bool
    private var generation = UUID()
    private var nextAttempt = Date.distantPast
    private var nextMissingImageCheck = Date.distantPast
    private var expiryTask: Task<Void, Never>?
    private var loaded = false

    init(configuration: CardServiceConfiguration, storage: CardServiceStorage, wifiOnly: Bool,
         bundledIndex: URL? = nil,
         transport: any CardTransport = CardHTTPS(), clock: @escaping @Sendable () -> Date = { Date() }) {
        self.configuration = configuration
        self.bundledIndex = bundledIndex
        self.storage = storage
        self.transfers = CardTransfers(transport)
        self.clock = clock
        self.wifiOnly = wifiOnly
        state = storage.readState()
    }

    func invalidate(wifiOnly: Bool) async {
        generation = UUID()
        self.wifiOnly = wifiOnly
        nextAttempt = .distantPast
        nextMissingImageCheck = .distantPast
        await transfers.cancelAll()
    }

    func clearImages() async throws {
        await invalidate(wifiOnly: wifiOnly)
        try storage.clearImages()
    }

    func prioritize(_ ids: Set<String>) {
        walletIDs = ids
    }

    private func validate(_ token: UUID) throws {
        try Task.checkCancellation()
        guard token == generation else { throw CancellationError() }
    }

    private func notify() {
        Task { @MainActor in NotificationCenter.default.post(name: .cardLibraryChanged, object: nil) }
    }

    private func select(_ catalog: OnlineCardCatalog?, announce: Bool = true) {
        expiryTask?.cancel()
        let changed = active?.manifest.releaseID != catalog?.manifest.releaseID
        active = catalog
        index = nil
        thumbnails = Set(catalog?.entries.map(\.thumb.sha256) ?? [])
        if let catalog, catalog.expiry != .distantFuture {
            let delay = max(0, catalog.expiry.timeIntervalSince(clock()))
            expiryTask = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                await self?.expireIfNeeded()
            }
        }
        if changed && announce { notify() }
    }

    private func expireIfNeeded() {
        if let active, active.expiry <= clock() {
            state.etag = nil
            state.checkedAt = nil
            select(fallback)
            if self.active == nil { try? storage.clearImages() }
        }
    }

    private func verified(_ envelope: Data?, allowExpired: Bool = false) -> CardServiceManifest? {
        guard let envelope else { return nil }
        return try? CardServiceManifest.verify(envelope, key: configuration.publicKey,
                                               now: clock(), allowExpired: allowExpired)
    }

    private func overlapsRemoval(_ catalog: OnlineCardCatalog, latest: CardServiceManifest) -> Bool {
        latest.revokedHashes.contains(catalog.manifest.catalog.sha256) ||
        [catalog.manifest.recognition?.vectors, catalog.manifest.recognition?.regions]
            .compactMap { $0 }.contains { latest.revokedHashes.contains($0.sha256) } ||
        catalog.entries.contains {
            latest.revokedArtworkIDs.contains($0.artworkID) ||
            latest.revokedHashes.contains($0.thumb.sha256) || latest.revokedHashes.contains($0.display.sha256)
        }
    }

    private var fallback: OnlineCardCatalog? {
        guard let catalog = bundled?.catalog, catalog.expiry > clock(),
              !overlapsRemoval(catalog, latest: newest ?? catalog.manifest) else { return nil }
        return catalog
    }

    private func localResource(_ file: CardResource) -> Data? {
        if let bytes = bundled?.resources[file.sha256], bytes.count == file.bytes { return bytes }
        return storage.resource(file)
    }

    private func restore() {
        guard !loaded else { expireIfNeeded(); return }
        loaded = true
        newest = verified(state.newest, allowExpired: true)
        if let bundledIndex {
            bundled = try? BundledCardIndex(url: bundledIndex, key: configuration.publicKey, now: clock())
        }
        for data in [state.current, state.previous] {
            guard let manifest = verified(data), let bytes = localResource(manifest.catalog),
                  let catalog = try? OnlineCardCatalog(manifest: manifest, data: bytes),
                  catalog.expiry > clock(), !overlapsRemoval(catalog, latest: newest ?? manifest)
            else { continue }
            if let base = bundled?.catalog.manifest {
                guard manifest.issuedAt >= base.issuedAt, !overlapsRemoval(catalog, latest: base) else { continue }
                if fallback != nil {
                    guard let rec = manifest.recognition, rec.compatible(count: manifest.count),
                          localResource(rec.vectors) != nil, localResource(rec.regions) != nil else { continue }
                }
            }
            if data != state.current {
                state.etag = nil
                state.checkedAt = nil
            }
            select(catalog, announce: false)
            return
        }
        state.etag = nil
        state.checkedAt = nil
        if let fallback {
            select(fallback, announce: false)
        } else {
            try? storage.clearImages()
        }
    }

    struct Status: Sendable {
        let count: Int
        let releaseID: String?
        let expiresAt: Date?
        let cacheBytes: Int64
        let indexBytes: Int64
    }

    func status() -> Status {
        restore()
        return Status(count: active?.entries.count ?? 0, releaseID: active?.manifest.releaseID,
                      expiresAt: active?.expiry == .distantFuture ? nil : active?.expiry,
                      cacheBytes: storage.cacheBytes, indexBytes: storage.indexBytes)
    }

    private func request(_ path: String, limit: Int, etag: String? = nil) async throws -> CardResponse {
        let token = generation
        let url = configuration.base.appendingPathComponent(path)
        let response = try await transfers.fetch(CardRequest(url: url, limit: limit, wifiOnly: wifiOnly, etag: etag))
        try validate(token)
        switch response.status {
        case 200 where response.data.count <= limit: return response
        case 304 where etag != nil: return response
        case 403, 410: throw CardServiceError.retired
        case 404: throw CardArtFailure.missingArt
        default: throw CardServiceError.unavailable
        }
    }

    private func resource(_ file: CardResource) async throws -> Data {
        if let bytes = localResource(file) { return bytes }
        let result = try await request(file.path, limit: file.bytes)
        try storage.store(result.data, as: file)
        return result.data
    }

    func refresh() async throws {
        restore()
        let token = generation
        let etag = active == nil ? nil : state.etag
        let response = try await request("manifest.json", limit: CardServiceManifest.maximumBytes, etag: etag)
        if response.status == 304 {
            guard let active, active.expiry > clock(), etag == state.etag else { throw CardServiceError.expired }
            state.checkedAt = clock()
            try storage.save(state)
            return
        }
        let release = try CardServiceManifest.verify(response.data, key: configuration.publicKey, now: clock())
        if let base = bundled?.catalog.manifest {
            guard release.issuedAt >= base.issuedAt,
                  release.revokedArtworkIDs.isSuperset(of: base.revokedArtworkIDs),
                  release.revokedHashes.isSuperset(of: base.revokedHashes)
            else { throw CardServiceError.outOfDate }
        }
        if let newest {
            guard (release.issuedAt > newest.issuedAt || response.data == state.newest),
                  release.revokedArtworkIDs.isSuperset(of: newest.revokedArtworkIDs),
                  release.revokedHashes.isSuperset(of: newest.revokedHashes)
            else { throw CardServiceError.outOfDate }
        }
        newest = release
        if response.data != state.newest {
            state.newest = response.data
            state.etag = nil
            state.checkedAt = nil
            let withdrawn = active.map { overlapsRemoval($0, latest: release) } ?? false
            if withdrawn {
                select(nil)
                state.previous = nil
            }
            try storage.save(state)
            if withdrawn { try storage.clearImages() }
        }
        if response.data != state.current || active?.manifest.releaseID != release.releaseID {
            let bytes = try await resource(release.catalog)
            try validate(token)
            guard state.newest == response.data else { throw CardServiceError.outOfDate }
            let catalog = try OnlineCardCatalog(manifest: release, data: bytes)
            // A later catalog must not replace a working offline scanner with a partial download.
            if bundled != nil {
                guard let rec = release.recognition, rec.compatible(count: release.count),
                      !release.revokedHashes.contains(rec.vectors.sha256),
                      !release.revokedHashes.contains(rec.regions.sha256) else { throw CardArtFailure.incompatible }
                _ = try await resource(rec.vectors)
                _ = try await resource(rec.regions)
                try validate(token)
                guard state.newest == response.data else { throw CardServiceError.outOfDate }
            }
            guard catalog.expiry > clock() else { throw CardServiceError.expired }
            var next = state
            if next.current != response.data {
                next.previous = active == nil ? nil : state.current
                next.current = response.data
            }
            try storage.save(next)
            state = next
            if active?.manifest.releaseID != release.releaseID {
                select(catalog)
                let images = Set(catalog.entries.flatMap { [$0.thumb.sha256, $0.display.sha256] })
                storage.prune(keeping: [release, verified(state.previous)].compactMap { $0 }, images: images)
            }
        }
        state.checkedAt = clock()
        state.etag = response.etag
        try storage.save(state)
        nextAttempt = .distantPast
    }

    func cachedSnapshot() -> OnlineCardCatalog? {
        restore()
        return active
    }

    func snapshot() async throws -> OnlineCardCatalog {
        restore()
        let now = clock()
        if let active {
            // Never hold a usable wallet hostage to a slow cross-region version check.
            if now >= nextAttempt, now.timeIntervalSince(state.checkedAt ?? .distantPast) >= 86_400 {
                nextAttempt = now.addingTimeInterval(300)
                let token = generation
                Task {
                    guard token == generation else { return }
                    try? await self.refresh()
                }
            }
            return active
        }
        guard now >= nextAttempt else { throw CardServiceError.unavailable }
        do {
            try await refresh()
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            nextAttempt = clock().addingTimeInterval(30)
            throw error
        }
        guard let active else { throw CardServiceError.unavailable }
        return active
    }

    func recognitionIndex() async throws -> CardIndex {
        let catalog = try await snapshot()
        if let index { return index }
        let manifest = catalog.manifest
        guard let rec = manifest.recognition, rec.compatible(count: manifest.count),
              !manifest.revokedHashes.contains(rec.vectors.sha256),
              !manifest.revokedHashes.contains(rec.regions.sha256) else { throw CardArtFailure.incompatible }
        let token = generation
        let vectors = try await resource(rec.vectors)
        try validate(token)
        guard active?.manifest.releaseID == manifest.releaseID else { throw CardServiceError.outOfDate }
        let regions = try await resource(rec.regions)
        try validate(token)
        guard active?.manifest.releaseID == manifest.releaseID, catalog.expiry > clock()
        else { throw CardServiceError.outOfDate }
        let built = try CardIndex(catalog: catalog.catalog, thresholds: rec.thresholds,
                                  vectors: CardIndex.decodeVectors(vectors), regions: Array(regions),
                                  allowAutomatic: rec.allowAutomatic == true)
        index = built
        return built
    }

    func cachedImage(_ id: String, thumbnail: Bool) -> Data? {
        restore()
        guard let image = active?.image(id, thumbnail: thumbnail) else { return nil }
        return storage.image(image)
    }

    func imageData(_ id: String, thumbnail: Bool) async throws -> Data {
        let token = generation
        let catalog = try await snapshot()
        try validate(token)
        guard let image = catalog.image(id, thumbnail: thumbnail) else { throw CardArtFailure.missingArt }
        if let data = storage.image(image) { return data }
        let result: CardResponse
        do {
            result = try await request("images/\(image.sha256).jpg", limit: image.bytes)
        } catch {
            if (error as? CardServiceError) == .retired || error is CardArtFailure {
                if clock() >= nextMissingImageCheck {
                    nextMissingImageCheck = clock().addingTimeInterval(60)
                    try? await refresh()
                }
            }
            throw error
        }
        try validate(token)
        guard active?.manifest.releaseID == catalog.manifest.releaseID, catalog.expiry > clock()
        else { throw CardServiceError.outOfDate }
        guard image.matches(result.data),
              let source = CGImageSourceCreateWithData(result.data as CFData, nil),
              CGImageSourceGetCount(source) == 1,
              let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              info[kCGImagePropertyPixelWidth] as? Int == image.width,
              info[kCGImagePropertyPixelHeight] as? Int == image.height
        else { throw CardServiceError.invalid }
        // A full disk may prevent caching but must not prevent this display.
        let preferred = Set(walletIDs.compactMap { catalog.image($0, thumbnail: false)?.sha256 })
        try? storage.cache(result.data, as: image, thumbnails: thumbnails, preferred: preferred)
        return result.data
    }
}
