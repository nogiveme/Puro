/// A nil ID pauses the row. A changed revision restarts it even when the ID
/// stays the same, for example after switching libraries or revoking an image.
struct CardImageRequest: Equatable {
    let id: String?
    let thumbnail: Bool
    let revision: Int

    enum Source {
        case cachedThumbnail, cachedDisplay, thumbnail, display

        var isThumbnail: Bool { self == .thumbnail || self == .cachedThumbnail }
        var cachedOnly: Bool { self == .cachedThumbnail || self == .cachedDisplay }
    }

    /// At most one size may use the network. A valid preview remains on
    /// screen if the full image cannot be fetched.
    @MainActor
    func resolve<Image>(
        load: @MainActor (String, Source) async throws -> Image,
        update: @MainActor (Image?, Bool) -> Void
    ) async {
        guard !Task.isCancelled else { return }
        guard let id else { update(nil, false); return }
        let preview = thumbnail ? nil : try? await load(id, .cachedThumbnail)
        guard !Task.isCancelled else { return }
        if let preview { update(preview, false) }
        do {
            let image = try await load(id, thumbnail ? .thumbnail : .display)
            if !Task.isCancelled { update(image, false) }
        } catch {
            guard !Task.isCancelled, preview == nil else { return }
            // Offline, a previously expanded image may be the only size on disk.
            let fallback = thumbnail ? try? await load(id, .cachedDisplay) : nil
            if !Task.isCancelled { update(fallback, fallback == nil) }
        }
    }
}
