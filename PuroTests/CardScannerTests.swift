import Foundation
import SwiftData
import XCTest
@testable import Puro

final class CardScannerTests: XCTestCase {
    private let size = CGSize(width: 390, height: 520)

    private func card(portrait: Bool = false, scale: CGFloat = 0.90) -> CGRect {
        let guide = CardOutline.guide(in: size, portrait: portrait)
        return guide.insetBy(dx: guide.width * (1 - scale) / 2, dy: guide.height * (1 - scale) / 2)
    }

    private func measure(
        _ gate: inout CardCaptureGate, _ time: Double, rect: CGRect? = nil, stable: Bool = true,
        manual: Bool = false, issue: ScanGuidance? = nil
    ) -> CardCaptureProgress? {
        gate.sample(outlines: [CardOutline(rect: rect ?? card())], viewport: size, at: time,
                    focusStable: stable, manual: manual) { issue }
    }

    func testOneShutterPerStableHoldInBothOrientations() {
        for portrait in [true, false] {
            var gate = CardCaptureGate()
            let rect = card(portrait: portrait)
            for i in 0..<5 {
                let sample = measure(&gate, Double(i) * 0.1, rect: rect)
                XCTAssertEqual(sample?.guidance, .hold)
                XCTAssertEqual(sample?.portrait, portrait)
            }
            XCTAssertEqual(measure(&gate, 0.51, rect: rect)?.guidance, .capturing)
            XCTAssertNil(measure(&gate, 0.62, rect: rect))
            XCTAssertNil(measure(&gate, 2, rect: rect, manual: true))
        }
    }

    func testFocusMotionGeometryAndFrameGapRestartHold() {
        var gate = CardCaptureGate()
        XCTAssertEqual(measure(&gate, 0, rect: card(scale: 0.50))?.guidance, .closer)
        XCTAssertEqual(measure(&gate, 0, rect: card(scale: 0.70))?.guidance, .hold)
        XCTAssertEqual(measure(&gate, 0, rect: card(scale: 0.99))?.guidance, .farther)
        XCTAssertEqual(measure(&gate, 0, rect: card().offsetBy(dx: 30, dy: 0))?.guidance, .center)
        XCTAssertEqual(measure(&gate, 0, rect: CGRect(x: 10, y: 10, width: 200, height: 200))?.guidance, .angle)
        let outline = CardOutline(rect: card())
        let multiple = gate.sample(outlines: [outline, outline], viewport: size, at: 0, focusStable: true) { nil }
        XCTAssertEqual(multiple?.guidance, .multiple)
        _ = measure(&gate, 0.10)
        _ = measure(&gate, 0.21)
        XCTAssertEqual(measure(&gate, 0.31, stable: false)?.guidance, .focusing)
        XCTAssertEqual(measure(&gate, 0.41)?.fraction, 0)
        _ = measure(&gate, 0.51)
        XCTAssertEqual(measure(&gate, 0.61, rect: card().offsetBy(dx: 7, dy: 0))?.fraction, 0)
        XCTAssertEqual(measure(&gate, 1.01)?.fraction, 0)
        XCTAssertEqual(measure(&gate, 1.1, manual: true, issue: .glare)?.guidance, .glare)
        XCTAssertFalse(gate.fired)
        XCTAssertEqual(measure(&gate, 1.2, manual: true)?.guidance, .capturing)
    }

    func testNearFocusUsesFormatAndHardwareLimitsAndDoesNotChaseBlur() {
        func zoom(_ mm: Int, _ limit: CGFloat = 8, landscape: Bool = false) -> CGFloat {
            CardFraming.zoom(minimumFocusMM: mm, horizontalFOV: 70,
                             sensor: CGSize(width: 4032, height: 3024),
                             viewport: landscape ? CGSize(width: 520, height: 390) : size,
                             rotated: !landscape, maximumZoom: limit)
        }
        XCTAssertEqual(zoom(-1), 1)
        XCTAssertEqual(zoom(40), 1)
        XCTAssertGreaterThan(zoom(150), zoom(100))
        XCTAssertEqual(zoom(150), zoom(150, landscape: true), accuracy: 0.01)
        XCTAssertEqual(zoom(200, 1.5), 1.5)
        XCTAssertEqual(zoom(500), 3)
        var gate = CardCaptureGate()
        XCTAssertEqual(measure(&gate, 0, rect: card(scale: 0.5), manual: true, issue: .blur)?.guidance, .blur)
        XCTAssertFalse(gate.fired)
        XCTAssertEqual(measure(&gate, 0.1, rect: card(scale: 0.7), manual: true)?.guidance, .capturing)
    }

    func testMinimumSampleCountAndAspectFillMapping() {
        var gate = CardCaptureGate()
        for time in [0.0, 0.18, 0.36, 0.54] {
            XCTAssertEqual(measure(&gate, time)?.guidance, .hold)
        }
        XCTAssertEqual(measure(&gate, 0.64)?.guidance, .capturing)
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
