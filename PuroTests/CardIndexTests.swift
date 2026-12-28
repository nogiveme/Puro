import CryptoKit
import Foundation
import XCTest
@testable import Puro

final class CardIndexTests: XCTestCase {
    func testMatchesPythonPreprocessingIncludingPortraitAndReverse() {
        let rgba = (0..<(28 * 45 * 4)).map { UInt8(truncatingIfNeeded: $0) }
        let pixels = rgba.withUnsafeBufferPointer {
            CardPixels.prepare(rgba: $0, width: 28, height: 45, reversed: true)
        }
        XCTAssertEqual(digest(Data(pixels)), "96218414426bcfad522fd403f7d38dad333e7a0ac608eb89324c3d736fd21811")
    }

    func testCoreMLProbeMatchesPython() throws {
        let model = try CardFeatureModel()
        XCTAssertGreaterThanOrEqual(try model.probeSimilarity(), CardModelProbe.minimumCosine)
    }

    func testCPUProbeMatchesPython() throws {
        let model = try CardFeatureModel(units: .cpuOnly)
        XCTAssertGreaterThanOrEqual(try model.probeSimilarity(), CardModelProbe.minimumCosine)
    }

    func testProbeRejectsWrongDimensionsAndDirection() {
        XCTAssertNil(CardModelProbe.similarity([]))
        XCTAssertEqual(CardModelProbe.similarity(vector(0).map { _ in 0 }), 0)
    }

    func testDistinctCardsOrientationAndAmbiguity() throws {
        let first = group(), second = group(), shared = group(products: 2)
        let catalog = try CardCatalog(groups: [first, second, shared])
        let index = try CardIndex(catalog: catalog, vectors: vector(0) + vector(1) + vector(2))
        XCTAssertTrue(try index.match([vector(8)], kind: .debit).choices.isEmpty)
        let match = try index.match([vector(8), vector(0)], kind: .debit)
        XCTAssertEqual(match.choices, first.choices)
        XCTAssertFalse(match.kindConflict)
        XCTAssertEqual(try index.match([vector(2)], kind: .debit).choices, shared.choices)
        let close = try index.match([vector(1), vector(0)], kind: .debit)
        XCTAssertEqual(close.choices, first.choices + second.choices)
        XCTAssertEqual(catalog.search("银行 借记卡", kind: .debit, limit: 2).count, 2)
        XCTAssertThrowsError(try index.match([[]], kind: .debit))
        XCTAssertThrowsError(try index.match([vector(0).map { _ in Float.nan }], kind: .debit))
        XCTAssertThrowsError(try CardCatalog(groups: [first, first]))
        let single = try CardCatalog(groups: [first])
        XCTAssertThrowsError(try CardIndex(catalog: single, vectors: Array(repeating: .nan, count: CardIndex.dimension)))
        XCTAssertThrowsError(try CardIndex(catalog: single, vectors: Array(vector(0).dropLast())))
        XCTAssertEqual(CardIndex.dimension, 512)
    }

    func testTopThreeDesignsAndScoreOrdering() throws {
        let groups = (0..<5).map { _ in group() }
        let vectors = (0..<5).flatMap { i -> [Float] in
            var item = vector(0)
            item[0] = Float(i + 5) / 10
            item[1] = sqrt(1 - item[0] * item[0])
            return item
        }
        let index = try CardIndex(catalog: CardCatalog(groups: groups), vectors: vectors)
        let result = try index.match([vector(0), vector(0)], kind: .debit)
        XCTAssertEqual(result.choices, groups.reversed().prefix(3).flatMap { $0.choices })
    }

    func testKindAppliesBeforePagingAndToEachSharedProduct() throws {
        let credit = group(credit: true)
        let debit = group()
        let shared = group(products: 2, credit: true, mixed: true)
        let catalog = try CardCatalog(groups: [credit, debit, shared])
        XCTAssertEqual(catalog.search("", kind: .debit, limit: 1), debit.choices)
        XCTAssertEqual(catalog.search("银行", kind: .credit, limit: 10), credit.choices + [shared.choices[0]])
        XCTAssertTrue(catalog.search("信用卡", kind: .debit, limit: 10).isEmpty)
        let index = try CardIndex(catalog: catalog, vectors: vector(0) + vector(1) + vector(2))
        let match = try index.match([vector(2)], kind: .credit)
        XCTAssertEqual(match.choices, [shared.choices[0]])
        XCTAssertFalse(match.kindConflict)
        XCTAssertEqual(try index.match([vector(2)], kind: .debit).choices, [shared.choices[1]])
        var other = vector(0)
        other[0] = 0.75
        other[1] = sqrt(1 - other[0] * other[0])
        let conflict = try index.match([other], kind: .debit)
        XCTAssertTrue(conflict.kindConflict)
        XCTAssertEqual(conflict.similarity, other[1], accuracy: 0.001)
        XCTAssertEqual(conflict.choices, debit.choices)
        XCTAssertThrowsError(try index.match([vector(0)], kind: .debit)) { error in
            guard case CardArtFailure.wrongKind(.debit) = error else { return XCTFail("Expected a type error") }
        }
        XCTAssertEqual(try index.match([other], kind: .credit).choices, credit.choices)
    }

    private func vector(_ axis: Int) -> [Float] {
        (0..<CardIndex.dimension).map { $0 == axis ? 1 : 0 }
    }

    private func group(products: Int = 1, credit: Bool = false, mixed: Bool = false) -> CardArtGroup {
        let id = UUID().uuidString
        let choices = (0..<products).map {
            CardArtChoice(artworkID: id, productID: UUID().uuidString, issuer: "银行", name: "样卡\($0)",
                          organization: "UnionPay", tier: "", isCredit: mixed && $0 > 0 ? !credit : credit,
                          isPortrait: false)
        }
        return CardArtGroup(artworkID: id, choices: choices)
    }

    private func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
