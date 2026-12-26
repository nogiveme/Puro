import Foundation
import XCTest
@testable import Puro

final class CaptureParserTests: XCTestCase {
    private func parse(_ rows: [[String]]) throws -> CaptureDraft {
        var boxes: [CaptureBox] = []
        for (y, row) in rows.enumerated() {
            let width = 1 / CGFloat(row.count)
            for (x, text) in row.enumerated() where !text.isEmpty {
                let frame = CGRect(x: CGFloat(x) * width, y: CGFloat(y) * 0.055, width: width, height: 0.03)
                boxes.append(CaptureBox(text: text, bounds: frame))
            }
        }
        // VNRecognizeTextRequest does not guarantee visual reading order.
        return try CaptureParser.parse(boxes.reversed(), fingerprint: "sample")
    }

    private func payment(_ lines: String...) throws -> PaymentScan {
        try XCTUnwrap(parse(lines.map { [$0] }).payment)
    }

    func testPaymentKeepsOnlyRecognizedFieldsAndRealDebit() throws {
        let draft = try parse([
            ["微信支付"], ["支付成功"], ["收款方", "晨屿便利"],
            ["订单金额", "￥20.00"], ["优惠", "2.00元"], ["实付金额", "¥18.00"],
            ["付款方式", "招商银行储蓄卡（2048）"], ["商品说明", "日用品"],
            ["交易单号", "00123456789"], ["支付时间", "2026年12月26日 13:10:05"],
            ["不相关私密文字"]
        ])
        let scan = try XCTUnwrap(draft.payment)
        XCTAssertEqual(scan.amountCents, 1800)
        XCTAssertEqual(scan.merchant, "晨屿便利")
        XCTAssertEqual(scan.channel, .wechat)
        XCTAssertEqual(scan.funding, .debit)
        XCTAssertEqual(scan.bank, "招商银行")
        XCTAssertEqual(scan.lastFour, "2048")
        XCTAssertEqual(scan.note, "日用品")
        XCTAssertEqual(scan.transactionID, "00123456789")
        XCTAssertNotNil(scan.occurredAt)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(draft), as: UTF8.self).contains("私密文字"))
    }

    func testPlatformAloneCannotIdentifyWallet() throws {
        let scan = try payment("微信支付", "支付成功", "¥12.80", "收款方银行卡招商银行信用卡(2058)")
        XCTAssertEqual(scan.funding, .unknown)
        XCTAssertEqual(scan.lastFour, "")
        XCTAssertEqual(scan.amountCents, 1280)
        XCTAssertEqual(try payment("支付宝", "付款成功", "¥18", "付款方式 余额").funding, .alipayBalance)
        XCTAssertEqual(try payment("微信支付", "支付成功", "¥18", "付款方式 零钱").funding, .wechatBalance)
        XCTAssertEqual(try payment("支付宝", "支付成功", "¥18", "付款方式 花呗").funding, .huabei)
        XCTAssertEqual(try payment("微信支付", "支付成功", "¥18", "付款方式 零钱通").funding, .other)
    }

    func testDetailWithSignedAmountAndCard() throws {
        let scan = try payment("支付宝账单详情", "−1,250.06", "支付方式", "中国银行信用卡 (0123)")
        XCTAssertEqual(scan.funding, .credit)
        XCTAssertEqual(scan.lastFour, "0123")
        XCTAssertEqual(scan.amountCents, 125006)
        XCTAssertEqual(scan.purpose, .expense)
        XCTAssertNil(scan.occurredAt)
    }

    func testPendingOrUnrelatedPageIsNotSaved() {
        for status in ["待付款", "扣款处理中", "付款失败", "支付失败", "交易关闭", "预授权", "退款中",
                       "付款码", "验证码", "聊天记录", "按住说话", "US$"] {
            XCTAssertThrowsError(try parse([["微信支付"], ["支付成功"], ["¥18.00"], [status]]))
        }
        XCTAssertThrowsError(try parse([["账单详情"], ["12.80元"]]))
        XCTAssertThrowsError(try parse([["你刚刚支付成功"], ["¥18.00"]]))
        XCTAssertThrowsError(try parse([["支付成功"], ["订单金额 20元"], ["优惠 2元"]]))
        XCTAssertThrowsError(try parse([["支付成功"], ["实付 12.801"], ["¥12.80"]]))
        XCTAssertThrowsError(try parse([["支付成功"], ["¥12.80"], ["¥13.80"]]))
        XCTAssertThrowsError(try parse([["支付成功"], ["+18元"]]))
    }

    func testRefundUsesRefundIdentityAmountAndDestination() throws {
        let scan = try payment("微信支付", "退款成功", "原实付 18.00元", "退款金额 ¥5.00", "付款方式 招商银行信用卡",
                               "退款去向 零钱", "交易单号 000123456", "退款单号 R000123456")
        XCTAssertEqual(scan.purpose, .refund)
        XCTAssertEqual(scan.transactionID, "R000123456")
        XCTAssertEqual(scan.amountCents, 500)
        XCTAssertEqual(scan.funding, .wechatBalance)
    }

    func testTransferAndMixedPayment() throws {
        XCTAssertEqual(try payment("微信支付", "充值成功", "充值金额 ¥100").purpose, .transfer)
        XCTAssertEqual(try payment("支付宝", "还款成功", "还款金额 ¥100").purpose, .repayment)
        XCTAssertEqual(try payment("支付宝", "收款成功", "收款金额 ¥100").purpose, .collection)
        let combined = try payment("支付成功", "实付 90元", "付款方式 余额20+信用卡70")
        XCTAssertEqual(combined.funding, .unknown)
        XCTAssertTrue(combined.multipleSources)
        XCTAssertFalse(combined.warning.isEmpty)
        XCTAssertTrue(try payment("支付成功", "实付 90元", "付款方式 零钱", "支付方式 信用卡").multipleSources)
        XCTAssertTrue(try payment("支付成功", "实付 90元", "组合付款").multipleSources)
        XCTAssertTrue(try payment("支付成功", "实付 ¥90", "付款方式", "零钱 ¥20", "储蓄卡(1234) ¥70").multipleSources)
        XCTAssertFalse(try payment("支付成功", "实付 90元", "付款方式 零钱").multipleSources)
    }

    func testExplicitBranchPlaceAndProductsDoNotRepeatMerchant() throws {
        let scan = try payment("微信支付成功", "实付 12.80元", "商户名称 晨屿便利",
                               "门店名称 晨屿便利（湖滨店）", "门店位置 杭州湖滨银泰",
                               "商品名称 牛奶250ml×1", "商品说明 牛奶250ml×1", "商品名称 面包")
        XCTAssertEqual(scan.merchant, "晨屿便利")
        XCTAssertEqual(scan.note, "湖滨店 · 杭州湖滨银泰 · 牛奶250ml×1 · 面包")

        let same = try payment("支付宝", "支付成功", "¥18", "商户名称 晨屿便利湖滨店",
                               "门店 湖滨店", "商品说明 晨屿便利湖滨店")
        XCTAssertTrue(same.note.isEmpty)
    }

    func testIgnoresUnlabeledAndPrivateDetails() throws {
        let scan = try payment("支付宝", "支付成功", "¥18", "收款方 王小明",
                               "收货地址 城南花园", "交易地点 31.23,121.47", "门店地址 北街2栋306室",
                               "门店名称 王女士13800000000", "商品说明 订单号ABCD1234", "商品名称 家庭地址",
                               "备注 这里是隐私", "商品名称 牛奶")
        XCTAssertEqual(scan.note, "牛奶")
        XCTAssertTrue(scan.merchant.isEmpty)
    }

    func testTransferContextDoesNotBecomeExpenseOrStorePersonalDetails() throws {
        let scan = try payment("微信转账", "支付成功", "转账金额 18", "交易对方 王小明", "商品说明 个人借款")
        XCTAssertEqual(scan.purpose, .transfer)
        XCTAssertTrue(scan.merchant.isEmpty)
        XCTAssertTrue(scan.note.isEmpty)
        XCTAssertEqual(try payment("对方已收款", "转账金额 18").purpose, .transfer)
        XCTAssertEqual(try payment("转账详情", "交易成功", "实付 18元").purpose, .transfer)
        XCTAssertEqual(try payment("转账已到账", "到账金额 +18元").purpose, .collection)
        XCTAssertThrowsError(try parse([["转账给小林"], ["转账金额 18元"]]))
        XCTAssertThrowsError(try parse([["收款成功"], ["收款金额 -18元"]]))
    }

    func testUnsettledTransferOrRefundIsRejectedEvenWithEarlierSuccess() {
        for status in ["等待对方确认", "待对方领取", "转账已受理", "预计24小时内到账",
                       "退款申请成功", "退款已发起", "已申请退款", "未实际到账", "审核中",
                       "到账失败", "款项将在3个工作日内入账", "待入账"] {
            XCTAssertThrowsError(try parse([["微信支付"], ["支付成功"], ["¥18"], [status]]), status)
        }
        XCTAssertThrowsError(try parse([["转账成功"], ["¥18"], ["对方未收款"]]))
        XCTAssertThrowsError(try parse([["退款成功"], ["退款金额 ¥18"], ["将在24小时后到账"]]))
    }

    func testBrokerTableDoubleRowAndSummary() throws {
        let draft = try parse([
            ["我的持仓"], ["总资产", "证券市值", "资金余额"], ["25,000.00", "22,000", "3000元"],
            ["名称", "持仓", "成本", "市值", "盈亏"],
            ["代码", "可用", "现价", "", "盈亏率"],
            ["平安银行", "1,000", "9.80", "10,500.00", "700"],
            ["000001", "600", "10.50", "", "7.14%"],
            ["沪深300ETF", "2,500", "--", "11,500", "--"],
            ["510300", "0", "4.60", "", "--"]
        ])
        let portfolio = try XCTUnwrap(draft.portfolio)
        XCTAssertNil(draft.payment)
        XCTAssertEqual(portfolio.total, 25_000)
        XCTAssertEqual(portfolio.securitiesValue, 22_000)
        XCTAssertEqual(portfolio.cash, 3_000)
        XCTAssertEqual(portfolio.holdings.map(\.ticker), ["000001", "510300"])
        XCTAssertEqual(portfolio.holdings.map(\.shares), [1000, 2500])
        XCTAssertEqual(portfolio.holdings.first?.costPrice, Decimal(string: "9.80"))
        XCTAssertEqual(portfolio.holdings.first?.price, Decimal(string: "10.50"))
        XCTAssertEqual(portfolio.holdings.last?.marketValue, 11500)
        XCTAssertNil(portfolio.holdings.last?.costPrice)
        XCTAssertTrue(portfolio.warning.isEmpty)
    }

    func testMissingCodeDoesNotInventTickerOrTreatAvailableCashAsBalance() throws {
        let draft = try parse([
            ["我的持仓"], ["可用资金 2000"], ["名称/市值", "持仓/可用", "成本/现价", "盈亏/盈亏率"],
            ["平安银行", "1000", "9.80", "+700"], ["10500", "600", "10.50", "7.14%"]
        ])
        let holding = try XCTUnwrap(draft.portfolio?.holdings.first)
        XCTAssertEqual(holding.name, "平安银行")
        XCTAssertEqual(holding.ticker, "")
        XCTAssertEqual(holding.shares, 1000)
        XCTAssertEqual(holding.marketValue, 10500)
        XCTAssertFalse(holding.warning.isEmpty)
        XCTAssertNil(draft.portfolio?.cash)
    }

    func testRejectsLeveragedOrScaledTablesBeforeReadingOrdinaryShares() throws {
        for label in ["融资融券", "维持担保比例", "期权持仓", "持仓（万股）"] {
            XCTAssertThrowsError(try parse([
                [label], ["我的持仓"], ["名称", "代码", "持仓数量", "最新价", "市值"],
                ["平安银行", "000001", "1000", "10.50", "10500"]
            ])) { error in
                guard case CaptureError.unsupportedPortfolio = error else {
                    return XCTFail("不支持的账户或计量单位应单独提示")
                }
            }
        }
    }

    func testIncompleteMismatchedOrUnrelatedTable() throws {
        let draft = try parse([
            ["持仓"], ["证券市值 22,000"], ["名称", "代码", "持仓数量", "最新价", "市值"],
            ["平安银行", "000001", "1000", "105", "10500"]
        ])
        let portfolio = try XCTUnwrap(draft.portfolio)
        XCTAssertFalse(portfolio.warning.isEmpty)
        XCTAssertFalse(try XCTUnwrap(portfolio.holdings.first).warning.isEmpty)
        XCTAssertThrowsError(try parse([["自选股"], ["名称", "最新价", "涨跌幅"], ["平安银行", "10.5", "+1.0%"]]))
        XCTAssertThrowsError(try parse([["当日委托"], ["证券", "委托数量", "现价"], ["平安银行", "100", "10.5"]]))
    }

    @MainActor
    func testLocalInboxDeduplicatesExpiresAndDeletesDrafts() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let inbox = CaptureInbox(directory: directory)
        var draft = try parse([["微信支付"], ["支付成功"], ["¥12.80"]])
        draft.createdAt = Date().addingTimeInterval(-25 * 3600)
        try await inbox.save(draft)
        let expired = try await inbox.drafts()
        XCTAssertTrue(expired.isEmpty)
        draft.createdAt = Date()
        try await inbox.save(draft)
        var duplicate = draft
        duplicate.id = UUID()
        do {
            try await inbox.save(duplicate)
            XCTFail("重复截图进入了待核对")
        } catch CaptureError.duplicate {}
        let stored = try await inbox.drafts()
        XCTAssertEqual(stored.map(\.id), [draft.id])
        try await inbox.remove(draft.id)
        try await inbox.remove(draft.id)
        let remaining = try await inbox.drafts()
        XCTAssertTrue(remaining.isEmpty)
        try await inbox.save(duplicate)
        try await inbox.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path))
    }
}
