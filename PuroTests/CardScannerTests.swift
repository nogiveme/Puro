import Foundation
import SwiftData
import XCTest
@testable import Puro

final class CardScannerTests: XCTestCase {
    func testManualCardSelectionNormalizesIssuerAndPreservesTypedName() {
        let card = CardSelection(artworkID: "face", productID: nil, issuer: "中国建设银行",
                                 name: "龙卡通", category: .liquid)
        XCTAssertEqual(card.issuer, "建设银行")
        XCTAssertEqual(InstitutionCatalog.preset(named: card.issuer)?.name, card.issuer)
        XCTAssertEqual(card.accountName(keeping: "  ", previousSuggestion: nil), "龙卡通")
        XCTAssertEqual(card.accountName(keeping: "一卡通", previousSuggestion: "一卡通"), "龙卡通")
        XCTAssertEqual(card.accountName(keeping: "工资卡", previousSuggestion: "一卡通"), "工资卡")
    }

    func testWalletSwipesMoveOneSectionAndStopAtEdges() {
        let left = CGSize(width: -180, height: 12)
        let right = CGSize(width: 180, height: 12)
        XCTAssertEqual(WalletSection.debit.afterSwipe(left, predicted: left), .virtual)
        XCTAssertEqual(WalletSection.virtual.afterSwipe(left, predicted: left), .credit)
        XCTAssertEqual(WalletSection.credit.afterSwipe(left, predicted: left), .credit)
        XCTAssertEqual(WalletSection.credit.afterSwipe(right, predicted: right), .virtual)
        XCTAssertEqual(WalletSection.virtual.afterSwipe(right, predicted: right), .debit)
        XCTAssertEqual(WalletSection.debit.afterSwipe(right, predicted: right), .debit)
    }

    func testWalletSwipeIgnoresScrollAndSmallDragsButAcceptsFlicks() {
        let flick = CGSize(width: -120, height: 0)
        for drag in [CGSize(width: -16, height: 0), CGSize(width: -60, height: 90),
                     CGSize(width: -80, height: 70)] {
            XCTAssertEqual(WalletSection.debit.afterSwipe(drag, predicted: flick), .debit)
        }
        let short = CGSize(width: -32, height: 2)
        XCTAssertEqual(WalletSection.debit.afterSwipe(short, predicted: short), .debit)
        XCTAssertEqual(WalletSection.debit.afterSwipe(short, predicted: flick), .virtual)
    }

    private let size = CGSize(width: 390, height: 520)

    private func card(portrait: Bool = false, scale: CGFloat = 0.90) -> CGRect {
        let guide = CardOutline.guide(in: size, portrait: portrait)
        return guide.insetBy(dx: guide.width * (1 - scale) / 2, dy: guide.height * (1 - scale) / 2)
    }

    private func match(_ name: String, score: Float = 0.82) -> CardArtMatch {
        let choice = CardArtChoice(artworkID: name, productID: name, issuer: "银行", name: "卡",
                                   organization: "", tier: "", isCredit: false, isPortrait: false)
        return CardArtMatch(kindConflict: false, choices: [choice], similarity: score)
    }

    func testLiveRecognitionWithAndWithoutCorners() {
        for outline in [CardOutline(rect: card()), CardOutline(rect: card(portrait: true)), nil] {
            var gate = CardCaptureGate()
            let first = gate.sample(match("a"), at: 0, card: outline, detected: outline != nil, viewport: size)
            XCTAssertEqual(first, .scanning(CardCaptureProgress(guidance: .hold, fraction: 0.5,
                                                              portrait: outline?.portrait ?? false)))
            let moved = outline.map { _ in CardOutline(rect: card().offsetBy(dx: 30, dy: 5)) }
            XCTAssertEqual(gate.sample(match("a"), at: 0.3, card: moved, detected: false, viewport: size), .review)
        }
    }

    func testWeakAndChangingMatchesDoNotOpenReview() {
        var gate = CardCaptureGate()
        for (i, result) in [match("a"), match("b"), .none, match("b"), match("a", score: 0.72),
                            match("a", score: 0.49), match("a")].enumerated() {
            let state = gate.sample(result, at: Double(i) * 0.3, card: nil, detected: false, viewport: size)
            guard case .scanning = state else { return XCTFail("Unexpected transition") }
        }
        XCTAssertNotEqual(gate.sample(match("a"), at: 4, card: nil, detected: false, viewport: size), .review)
        XCTAssertEqual(gate.sample(match("a"), at: 4.3, card: nil, detected: false, viewport: size), .review)
    }

    func testPersistentWeakMatchEndsWithoutRecapture() {
        var gate = CardCaptureGate()
        let partial = CardOutline(rect: card())
        for i in 0..<4 {
            let result = gate.sample(match("a", score: 0.49), at: 0.3 * Double(i),
                                     card: partial, detected: false, viewport: size)
            if i < 3 {
                guard case .scanning = result else { return XCTFail("Premature transition") }
            } else {
                XCTAssertEqual(result, .unmatched)
            }
        }
    }

    func testEmptyBackgroundKeepsScanningButStableUnmatchedCardStops() {
        var gate = CardCaptureGate()
        for i in 0..<10 {
            let state = gate.sample(.none, at: Double(i) * 0.3, card: nil, detected: false, viewport: size)
            XCTAssertEqual(state, .scanning(CardCaptureProgress(guidance: .align)))
        }
        for (i, dx) in [0, 25, 27, 30, 29].enumerated() {
            let outline = CardOutline(rect: card().offsetBy(dx: CGFloat(dx), dy: 0))
            let state = gate.sample(.none, at: 3 + Double(i) * 0.3, card: outline, detected: true, viewport: size)
            if i == 4 { XCTAssertEqual(state, .unmatched) }
            else { XCTAssertNotEqual(state, .unmatched) }
        }
    }

    func testUnlocatedWeakMatchDoesNotScanIndefinitely() {
        var gate = CardCaptureGate()
        for i in 0..<4 {
            let result = gate.sample(match("a", score: 0.49), at: Double(i) * 0.3,
                                     card: nil, detected: false, viewport: size)
            if i == 3 { XCTAssertEqual(result, .unmatched) }
            else if case .scanning = result { continue }
            else { XCTFail("Premature transition") }
        }
    }

    func testReviewIncludesMinimumSimilarity() {
        XCTAssertFalse(CardCaptureGate.canReview(.none))
        XCTAssertFalse(CardCaptureGate.canReview(match("a", score: 0.49)))
        XCTAssertTrue(CardCaptureGate.canReview(match("a", score: 0.50)))
    }

    func testThreeConsistentFramesCanConfirmWithoutDetectedEdges() {
        var gate = CardCaptureGate()
        for (i, score) in [Float(0.50), 0.54, 0.51].enumerated() {
            let decision = gate.sample(match("a", score: score), at: Double(i) * 0.3,
                                       card: nil, detected: false, viewport: size)
            if i < 2 {
                guard case .scanning = decision else { return XCTFail("Premature transition") }
            } else {
                XCTAssertEqual(decision, .review)
            }
        }
    }

    func testPartialCardCanExceedGuideAndTrackerExpires() throws {
        var locator = CardLocator()
        let card = CardOutline(rect: card(scale: 1.04).offsetBy(dx: 40, dy: 0))
        let found = try locator.locate([card], image: size, viewport: size, at: 0) { nil }
        XCTAssertTrue(found.detected)
        let held = try locator.locate([], image: size, viewport: size, at: 0.3) { nil }
        XCTAssertEqual(held.outline, card)
        XCTAssertFalse(held.detected)
        let lost = try locator.locate([], image: size, viewport: size, at: 0.6) { nil }
        XCTAssertNil(lost.outline)
        XCTAssertThrowsError(try locator.locate([card, card], image: size, viewport: size, at: 1) { nil }) {
            XCTAssertEqual($0 as? ScanGuidance, .multiple)
        }
    }

    func testMissingCornerAndMissingSideFromLuminance() throws {
        let width = 220, height = 180
        var pixels = [UInt8](repeating: 35, count: width * height)
        XCTAssertNil(CardEdges.estimate(pixels, width: width, height: height))
        for y in 40..<140 {
            for x in 30..<190 where x > 60 || y < 115 {
                pixels[y * width + x] = 180
            }
        }
        let masked = try XCTUnwrap(CardEdges.estimate(pixels, width: width, height: height))
        XCTAssertEqual(masked.minX, 30, accuracy: 3)
        XCTAssertEqual(masked.maxY, 140, accuracy: 3)
        for y in 40..<140 {
            for x in 0..<70 { pixels[y * width + x] = 180 }
        }
        let inferred = try XCTUnwrap(CardEdges.estimate(pixels, width: width, height: height))
        XCTAssertEqual(inferred.minX, 30, accuracy: 10)
        XCTAssertEqual(inferred.maxX, 190, accuracy: 3)
    }

    func testWideViewAndZoomLimits() {
        XCTAssertEqual(CardFraming.zoom(1, minimum: 1, maximum: 12, wide: 1), 1)
        XCTAssertEqual(CardFraming.zoom(2, minimum: 1, maximum: 12, wide: 2), 2)
        XCTAssertEqual(CardFraming.zoom(6, minimum: 1, maximum: 4, wide: 2), 4)
        XCTAssertEqual(CardFraming.zoom(0.2, minimum: 1, maximum: 4, wide: 2), 1)
        let large = CardOutline(rect: card(scale: 1.25))
        XCTAssertNil(CardFraming.zoomOut(for: large, viewport: size, current: 1, minimum: 1))
        XCTAssertLessThan(CardFraming.zoomOut(for: large, viewport: size, current: 2, minimum: 1) ?? 2, 2)
        XCTAssertNil(CardFraming.zoomOut(for: CardOutline(rect: card()), viewport: size, current: 2, minimum: 1))
    }

    func testGuideCropInvertsAspectFill() {
        let source = CGSize(width: 800, height: 600)
        let preview = CGSize(width: 300, height: 600)
        for portrait in [true, false] {
            let rect = CardFraming.guide(image: source, viewport: preview, portrait: portrait)
            let mapped = CardOutline(rect: rect).aspectFill(from: source, into: preview)
            let guide = CardOutline(rect: CardOutline.guide(in: preview, portrait: portrait))
            XCTAssertEqual(mapped.displacement(from: guide), 0, accuracy: 0.01)
        }
        let raw = CardOutline(rect: CGRect(x: 150, y: 100, width: 500, height: 400))
        XCTAssertTrue(raw.contains(CardOutline(rect: CGRect(x: 170, y: 150, width: 50, height: 35))))
        XCTAssertFalse(raw.contains(CardOutline(rect: CGRect(x: 300, y: 220, width: 460, height: 310))))
        let mapped = raw.aspectFill(from: CGSize(width: 800, height: 600), into: CGSize(width: 300, height: 600))
        XCTAssertEqual(mapped.center, CGPoint(x: 150, y: 300))
        XCTAssertEqual(mapped.topLeft, CGPoint(x: -100, y: 100))
    }

    func testQualityChecksDoNotReadText() {
        let width = CardCaptureQuality.width
        let count = width * CardCaptureQuality.height
        XCTAssertEqual(CardCaptureQuality.issue(in: [], checkBack: true), .invalid)
        XCTAssertEqual(CardCaptureQuality.issue(in: .init(repeating: 12, count: count), checkBack: true), .dark)
        XCTAssertEqual(CardCaptureQuality.issue(in: .init(repeating: 126, count: count), checkBack: true), .blur)
        let pixels = (0..<count).map { UInt8($0.isMultiple(of: 2) ? 92 : 164) }
        XCTAssertNil(CardCaptureQuality.issue(in: pixels, checkBack: true))
        var stripe = pixels
        for i in (width * 20)..<(width * 38) { stripe[i] = 12 }
        XCTAssertEqual(CardCaptureQuality.issue(in: stripe, checkBack: true), .back)
        XCTAssertNil(CardCaptureQuality.issue(in: stripe, checkBack: false))
        var glare = pixels
        for i in (width * 50)..<(width * 62) { glare[i] = 255 }
        XCTAssertEqual(CardCaptureQuality.issue(in: glare, checkBack: true), .glare)
    }

    func testSharedArtRequiresKnownIssuerAndKindBeforeSkippingProduct() {
        func option(_ art: String, _ number: String, _ bank: String, credit: Bool = false) -> CardArtChoice {
            CardArtChoice(artworkID: art, productID: number, issuer: bank, name: "联名卡",
                          organization: "银联", tier: "", isCredit: credit, isPortrait: false)
        }
        let debit = option("one", "1", "中国建设银行")
        let related = option("one", "2", "建设银行")
        let other = option("two", "3", "中国银行")
        let shared = CardCandidate.grouped([debit, other, related])
        XCTAssertEqual(shared.map(\.id), ["one", "two"])
        XCTAssertEqual(shared.first?.products.count, 2)
        XCTAssertEqual(shared.first?.coverOnly?.issuer, "建设银行")
        XCTAssertNil(shared.first?.coverOnly?.productID)
        XCTAssertNil(CardCandidate.grouped([debit, option("one", "4", "中国银行")]).first?.coverOnly)
        let credit = option("one", "5", "建设银行", credit: true)
        let mixed = CardCandidate.grouped([debit, credit]).first
        XCTAssertNil(mixed?.coverOnly)
        XCTAssertNil(mixed?.cover(afterChecking: nil))
        XCTAssertNil(mixed?.cover(afterChecking: CardSelection(other)))
        XCTAssertEqual(mixed?.cover(afterChecking: CardSelection(credit))?.category, .liability)
        XCTAssertNil(mixed?.cover(afterChecking: CardSelection(credit))?.productID)
        let replace = CardPurpose(issuer: "建设银行", expected: .liquid)
        XCTAssertEqual(replace.check(CardSelection(debit)), .accept)
        XCTAssertEqual(replace.check(CardSelection(credit)), .wrongKind)
        XCTAssertEqual(replace.check(CardSelection(other)), .wrongIssuer)
        let create = CardPurpose(issuer: "", expected: .liability)
        XCTAssertEqual(create.check(CardSelection(credit)), .accept)
        XCTAssertEqual(create.check(CardSelection(other)), .wrongKind)
    }
}

@MainActor
final class WalletAccountTests: XCTestCase {
    func testVirtualBalancesBrokerCashAndDebtHaveSeparateRules() {
        XCTAssertNil(WalletSection.virtual.cardKind)
        XCTAssertEqual(WalletSection.debit.cardKind, .debit)
        XCTAssertEqual(WalletSection.credit.cardKind, .credit)
        for kind in WalletTemplateKind.allCases {
            XCTAssertNotNil(InstitutionCatalog.preset(named: kind.institution))
            let account = AssetAccount(name: kind.title, category: .liquid, institution: kind.institution)
            XCTAssertEqual(WalletTemplateKind(institution: account.institution), kind)
            XCTAssertTrue(WalletSection.virtual.contains(account))
            XCTAssertFalse(WalletSection.debit.contains(account))
            XCTAssertFalse(CardAccountRules.supportsArtwork(account))
        }
        let broker = AssetAccount(name: "券商现金", category: .liquid, institution: "工商银行")
        broker.investmentAccountID = UUID()
        XCTAssertTrue(CardAccountRules.isBrokerCash(broker))
        XCTAssertFalse(CardAccountRules.supportsArtwork(broker))
        let debt = AssetAccount(name: "信用卡欠款", category: .liability)
        debt.counterparty = "交通银行"
        XCTAssertFalse(WalletSection.credit.contains(debt))
        debt.obligationKind = "creditCard"
        XCTAssertTrue(WalletSection.credit.contains(debt))
        XCTAssertFalse(WalletSection.debit.contains(debt))
        XCTAssertEqual(CardAccountRules.issuer(of: debt), "交通银行")
        debt.isArchived = true
        XCTAssertFalse(WalletSection.credit.contains(debt))
    }

    func testOnlyArtworkReferencesChangeEvenForTwoIdenticalCards() throws {
        let db = try ModelContainerFactory.makeInMemory()
        let account = AssetAccount(name: "工资卡", category: .liquid, institution: "招商银行",
                                   balance: 777, groupName: "日常")
        account.groupID = UUID()
        let another = AssetAccount(name: "日用卡", category: .liquid, institution: "招商银行", balance: 90)
        let binding = CaptureBinding(key: "测试绑定", account: account, at: Date())
        let snapshot = DailySnapshot(day: Date(), netWorth: 867, totalAssets: 867, totalLiabilities: 0)
        db.mainContext.insert(account)
        db.mainContext.insert(another)
        db.mainContext.insert(binding)
        db.mainContext.insert(snapshot)
        try db.mainContext.save()

        let draft = CardSelection(artworkID: "face", productID: "product", issuer: "招商银行",
                                  name: "一卡通", category: .liquid)
        let old = CardArtworkVersion(account: account)
        try old.save(draft, in: db)
        try CardArtworkVersion(account: another).save(draft, in: db)
        XCTAssertThrowsError(try old.save(nil, in: db))

        let inspect = ModelContext(db)
        let rows = try inspect.fetch(FetchDescriptor<AssetAccount>())
        XCTAssertEqual(rows.filter { $0.artworkID == "face" }.count, 2)
        let updated = try XCTUnwrap(rows.first { $0.id == account.id })
        XCTAssertEqual(updated.productID, "product")
        XCTAssertEqual(updated.cardSource, "catalog")
        XCTAssertEqual(updated.name, "工资卡")
        XCTAssertEqual(updated.institution, "招商银行")
        XCTAssertEqual(updated.balance, 777)
        XCTAssertEqual(updated.groupID, account.groupID)
        XCTAssertEqual(updated.updatedAt, old.updatedAt)
        try CardArtworkVersion(account: updated).save(nil, in: db)

        let current = ModelContext(db)
        let final = try current.fetch(FetchDescriptor<AssetAccount>())
        XCTAssertEqual(final.filter { $0.artworkID == "face" }.map(\.id), [another.id])
        XCTAssertEqual(try current.fetchCount(FetchDescriptor<BalanceRecord>()), 0)
        XCTAssertEqual(try current.fetch(FetchDescriptor<DailySnapshot>()).map(\.netWorth), [867])
        let bindings = try current.fetch(FetchDescriptor<CaptureBinding>())
        XCTAssertEqual(bindings.map(\.id), [binding.id])
        XCTAssertNil(bindings.first?.endedAt)
    }

    func testWrongTypeIssuerOrStaleAccountCannotReplaceArtwork() throws {
        let db = try ModelContainerFactory.makeInMemory()
        let account = AssetAccount(name: "工资卡", category: .liquid, institution: "招商银行")
        account.artworkID = "original"
        db.mainContext.insert(account)
        try db.mainContext.save()
        let original = CardArtworkVersion(account: account)
        let bank = CardSelection(artworkID: "b", productID: nil, issuer: "建设银行", name: "储蓄卡", category: .liquid)
        let kind = CardSelection(artworkID: "c", productID: nil, issuer: "招商银行", name: "信用卡", category: .liability)
        XCTAssertThrowsError(try original.save(bank, in: db))
        XCTAssertThrowsError(try original.save(kind, in: db))
        account.isArchived = true
        try db.mainContext.save()
        XCTAssertThrowsError(try original.save(nil, in: db))
        let verify = ModelContext(db)
        XCTAssertEqual(try verify.fetch(FetchDescriptor<AssetAccount>()).first?.artworkID, "original")
    }
}
