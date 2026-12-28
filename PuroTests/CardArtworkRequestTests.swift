import XCTest
@testable import Puro

final class CardArtworkRequestTests: XCTestCase {
    private typealias Source = CardImageRequest.Source
    private enum Failure: Error { case missing }

    @MainActor
    private func render(_ request: CardImageRequest, missing: Set<Source> = []) async
        -> (loads: [Source], images: [Source?], unavailable: Bool) {
        var loads: [Source] = []
        var images: [Source?] = []
        var unavailable = false
        await request.resolve { id, source in
            XCTAssertEqual(id, request.id)
            loads.append(source)
            if missing.contains(source) { throw Failure.missing }
            return source
        } update: { image, failed in
            images.append(image)
            unavailable = failed
        }
        return (loads, images, unavailable)
    }

    @MainActor
    func testExpandedCardUsesCachedPreviewWithoutDownloadingTwoSizes() async {
        let request = CardImageRequest(id: "card", thumbnail: false, revision: 1)
        let warm = await render(request)
        XCTAssertEqual(warm.loads, [.cachedThumbnail, .display])
        XCTAssertEqual(warm.images, [.cachedThumbnail, .display])
        let cold = await render(request, missing: [.cachedThumbnail])
        XCTAssertEqual(cold.loads.filter { !$0.cachedOnly }, [.display])
        XCTAssertEqual(cold.images, [.display])
        let offline = await render(request, missing: [.display])
        XCTAssertEqual(offline.images, [.cachedThumbnail])
        XCTAssertFalse(offline.unavailable)
    }

    @MainActor
    func testCatalogThumbnailNeverDownloadsDisplayImage() async {
        let request = CardImageRequest(id: "card", thumbnail: true, revision: 1)
        let normal = await render(request)
        XCTAssertEqual(normal.loads, [.thumbnail])
        let fallback = await render(request, missing: [.thumbnail])
        XCTAssertEqual(fallback.loads, [.thumbnail, .cachedDisplay])
        XCTAssertEqual(fallback.images, [.cachedDisplay])
        let missing = await render(request, missing: [.thumbnail, .cachedDisplay])
        XCTAssertTrue(missing.unavailable)
        XCTAssertEqual(missing.images, [nil])
    }

    @MainActor
    func testHiddenRowReleasesImageWithoutFetching() async {
        let hidden = await render(CardImageRequest(id: nil, thumbnail: false, revision: 1))
        XCTAssertTrue(hidden.loads.isEmpty)
        XCTAssertEqual(hidden.images, [nil])
        XCTAssertFalse(hidden.unavailable)
    }

    @MainActor
    func testCancelledPreviewCannotStartDownloadOrUpdateReusedRow() async {
        let request = CardImageRequest(id: "old", thumbnail: false, revision: 1)
        let work = Task {
            await request.resolve { _, source in
                XCTAssertEqual(source, .cachedThumbnail)
                withUnsafeCurrentTask { $0?.cancel() }
                return source
            } update: { _, _ in
                XCTFail("The old row has already disappeared.")
            }
        }
        await work.value
    }
}
