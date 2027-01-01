import XCTest
import Foundation
@testable import Puro

/// Phase 3：行情报文离线解析测试（不访问网络）。
final class QuoteParserTests: XCTestCase {

    /// 真实腾讯行情报文，2026-12-11 收盘后抓取，GB18030 编码。
    private let tencentRealBase64 = "dl9zaDYwMDUxOT0iMX6589bdw6nMqH42MDA1MTl+MTU0Mi4wMH4xNTI1LjUyfjE1MzguNjh+NDk2ODV+MjYzODZ+MjMyOTl+MTU0MS45OX4xfjE1NDEuOTZ+Mn4xNTQxLjkwfjF+MTU0MS44MH4xfjE1NDEuNjZ+MX4xNTQyLjAwfjE1fjE1NDIuMDN+MX4xNTQyLjUyfjF+MTU0Mi42NH41fjE1NDIuNjV+M35+MjAyNjEyMTExNjE0NTl+MTYuNDh+MS4wOH4xNTUwLjAwfjE1MTAuNjB+MTU0Mi4wMC80OTY4NS83NjMxMTEzMzU4fjQ5Njg1fjc2MzExMX4wLjQwfjIzLjQ2fn4xNTUwLjAwfjE1MTAuNjB+Mi41OH4xOTI3Ni4yNn4xOTI3Ni4yNn43LjExfjE2NzguMDd+MTM3Mi45N34xLjIzfi0xOX4xNTM1LjkxfjIyLjQzfjIzLjQyfn5+LTAuMDl+NzYzMTExLjMzNTh+Nzg2LjQyMDB+NTF+ICAgQX5HUC1BfjE0LjI5fjEuOTJ+My4zN34zMC4yOX4yNi43NH4xNTUwLjAwfjExNTEuMDF+NC43M343LjQ0fjE5Ljk5fjEyNTAwODE2MDF+MTI1MDA4MTYwMX4tNjEuMjl+OC4yMn4xMjUwMDgxNjAxfn5+MTMuMzh+LTAuMTF+fkNOWX4wfl9fX0RfX0ZfX05+MTU0MS41MH4zOX4iOwo="

    private func base64Data(_ value: String) throws -> Data {
        try XCTUnwrap(Data(base64Encoded: value))
    }

    // MARK: 腾讯行情

    func testTencentQuoteRealPayload() throws {
        let raw = try base64Data(tencentRealBase64)
        let text = try XCTUnwrap(TextDecoding.gbkString(from: raw))
        XCTAssertTrue(text.contains("贵州茅台"))

        let quote = try XCTUnwrap(QuoteParser.tencentQuote(from: text, ticker: "600519"))
        XCTAssertEqual(quote.ticker, "600519")
        XCTAssertEqual(quote.name, "贵州茅台")
        XCTAssertEqual(quote.price, 1_542.00, accuracy: 0.001)
        XCTAssertEqual(quote.previousClose, 1_525.52, accuracy: 0.001)
        XCTAssertEqual(quote.changePercent, 1.08, accuracy: 0.001)
        XCTAssertTrue(quote.sparkline.isEmpty)
    }

    func testTencentQuoteRejectsMalformedInput() {
        XCTAssertNil(QuoteParser.tencentQuote(from: "", ticker: "600519"))
        XCTAssertNil(QuoteParser.tencentQuote(from: "v_sh600519=", ticker: "600519"))
        XCTAssertNil(
            QuoteParser.tencentQuote(
                from: "v_sh600519=\"1~贵州茅台~600519~0.00~0.00~0.00\";",
                ticker: "600519"
            )
        )
        XCTAssertNil(QuoteParser.tencentQuote(from: "not a quote", ticker: "600519"))
    }

    // MARK: 东财 K 线

    func testEastmoneyKlineParsesCloses() {
        let json = #"""
        {"rc":0,"rt":17,"svr":1,"data":{"code":"600519","market":1,"name":"贵州茅台","klines":["2026-12-09,1510.00,1523.00,1529.50,1503.10,31394","2026-12-10,1520.00,1525.52,1533.00,1510.80,28976","2026-12-11,1538.68,1542.00,1550.00,1510.60,49685"]}}
        """#
        let closes = QuoteParser.eastmoneyCloses(from: Data(json.utf8))
        XCTAssertEqual(closes, [1_523.00, 1_525.52, 1_542.00])
    }

    func testEastmoneyKlineRejectsMalformedInput() {
        XCTAssertEqual(QuoteParser.eastmoneyCloses(from: Data("not json".utf8)), [])
        XCTAssertEqual(
            QuoteParser.eastmoneyCloses(from: Data(#"{"data":null}"#.utf8)),
            []
        )
        XCTAssertEqual(
            QuoteParser.eastmoneyCloses(from: Data(#"{"data":{"klines":["bad"]}}"#.utf8)),
            []
        )
    }

    // MARK: 腾讯 K 线（东财回退）

    func testTencentKlineParsesCloses() {
        let json = #"""
        {"code":0,"msg":"","data":{"sh600519":{"qfqday":[["2026-12-07","1518.000","1532.880","1532.880","1507.500","43230.000"],["2026-12-08","1535.000","1502.000","1535.000","1502.000","40335.000"],["2026-12-09","1510.000","1523.000","1529.500","1503.100","31394.000"],["2026-12-10","1520.000","1525.520","1533.000","1510.800","28976.000"],["2026-12-11","1538.680","1542.000","1550.000","1510.600","49685.000"]]}}}
        """#
        let closes = QuoteParser.tencentCloses(from: Data(json.utf8))
        XCTAssertEqual(closes.count, 5)
        XCTAssertEqual(closes.first ?? 0, 1_532.88, accuracy: 0.001)
        XCTAssertEqual(closes.last ?? 0, 1_542.00, accuracy: 0.001)
    }

    func testTencentKlineRejectsMalformedInput() {
        XCTAssertEqual(QuoteParser.tencentCloses(from: Data("{}".utf8)), [])
        XCTAssertEqual(
            QuoteParser.tencentCloses(
                from: Data(#"{"data":{"sh600519":{"qfqday":[]}}}"#.utf8)
            ),
            []
        )
    }

    // MARK: 天天基金估值

    func testFundEstimateParsesFields() throws {
        let text = #"jsonpgz({"fundcode":"110011","name":"易方达蓝筹精选混合","jzrq":"2026-12-12","dwjz":"4.1400","gsz":"4.1500","gszzl":"0.24","gztime":"2026-12-13 15:00"});"#
        let quote = try XCTUnwrap(QuoteParser.fundEstimate(from: text, ticker: "110011"))
        XCTAssertEqual(quote.ticker, "110011")
        XCTAssertEqual(quote.name, "易方达蓝筹精选混合")
        XCTAssertEqual(quote.price, 4.15, accuracy: 0.0001)
        XCTAssertEqual(quote.previousClose, 4.14, accuracy: 0.0001)
        XCTAssertEqual(quote.changePercent, 0.24, accuracy: 0.0001)
    }

    func testFundEstimateRejectsMalformedInput() {
        XCTAssertNil(QuoteParser.fundEstimate(from: "", ticker: "110011"))
        XCTAssertNil(QuoteParser.fundEstimate(from: "jsonpgz();", ticker: "110011"))
        XCTAssertNil(
            QuoteParser.fundEstimate(
                from: #"jsonpgz({"fundcode":"110011"});"#,
                ticker: "110011"
            )
        )
    }

    // MARK: 基金净值历史（真实数值，精简字段）

    func testFundHistoryParsesSeriesOldestFirst() {
        let json = #"""
        {"Data":{"LSJZList":[{"FSRQ":"2026-12-11","DWJZ":"4.1487","JZZZL":"-0.34"},{"FSRQ":"2026-12-10","DWJZ":"4.1627","JZZZL":"1.14"},{"FSRQ":"2026-12-09","DWJZ":"4.1158","JZZZL":"0.09"},{"FSRQ":"2026-12-08","DWJZ":"4.1123","JZZZL":"-0.59"},{"FSRQ":"2026-12-07","DWJZ":"4.1365","JZZZL":"2.08"}]},"ErrCode":0,"PageSize":5,"PageIndex":1}
        """#
        let history = QuoteParser.fundHistory(from: Data(json.utf8))
        XCTAssertEqual(history.closes.count, 5)
        XCTAssertEqual(history.closes.first ?? 0, 4.1365, accuracy: 0.0001)
        XCTAssertEqual(history.closes.last ?? 0, 4.1487, accuracy: 0.0001)
        XCTAssertEqual(history.latestNAV ?? 0, 4.1487, accuracy: 0.0001)
        XCTAssertEqual(history.latestChange ?? 0, -0.34, accuracy: 0.0001)
    }

    func testFundHistoryRejectsMalformedInput() {
        let empty = QuoteParser.fundHistory(from: Data("not json".utf8))
        XCTAssertTrue(empty.closes.isEmpty)
        XCTAssertNil(empty.latestNAV)
        XCTAssertNil(empty.latestChange)
    }

    // MARK: 市场代码

    func testMarketSymbolMapping() {
        XCTAssertEqual(MarketSymbol(ticker: "600519").tencentSymbol, "sh600519")
        XCTAssertEqual(MarketSymbol(ticker: "510300").tencentSymbol, "sh510300")
        XCTAssertEqual(MarketSymbol(ticker: "000001").tencentSymbol, "sz000001")
        XCTAssertEqual(MarketSymbol(ticker: "600519").eastmoneySecID, "1.600519")
        XCTAssertEqual(MarketSymbol(ticker: "000001").eastmoneySecID, "0.000001")
        XCTAssertEqual(MarketSymbol(ticker: " 600519 ").tencentSymbol, "sh600519")
    }

    // MARK: 标的搜索

    func testEastmoneySearchParsesStockFundAndETF() {
        let json = #"""
        {"QuotationCodeTable":{"Data":[{"Code":"600519","Name":"贵州茅台","Classify":"AStock","SecurityTypeName":"沪A"},{"Code":"110011","Name":"易方达优质精选混合(QDII)A","Classify":"OTCFUND","SecurityTypeName":"基金"},{"Code":"510300","Name":"沪深300ETF华泰柏瑞","Classify":"Fund","SecurityTypeName":"基金"}]}}
        """#
        let suggestions = QuoteParser.eastmoneySearch(from: Data(json.utf8))
        XCTAssertEqual(suggestions.count, 3)
        XCTAssertEqual(suggestions[0].code, "600519")
        XCTAssertEqual(suggestions[0].name, "贵州茅台")
        XCTAssertEqual(suggestions[0].kind, .stock)
        XCTAssertEqual(suggestions[1].kind, .fund)
        XCTAssertEqual(suggestions[2].kind, .stock) // ETF 走股票行情
    }

    func testETFFeederUsesFundQuotesAndKeepsOriginalIdentity() {
        let json = #"""
        {"QuotationCodeTable":{"Data":[
            {"Code":"012692","Name":"博时中债0-3年国开行债券ETF联接A","Classify":"OTCFUND"},
            {"Code":"020602","Name":"易方达中证红利低波动ETF联接发起式A","Classify":"Fund"},
            {"Code":"510300","Name":"沪深300ETF","Classify":"Fund"}
        ]}}
        """#
        let items = QuoteParser.eastmoneySearch(from: Data(json.utf8))
        XCTAssertEqual(items.map(\.kind), [.fund, .fund, .stock])
        XCTAssertEqual(items.map(\.holdingType), [.fund, .fund, .fund])
        for item in items.prefix(2) {
            let old = AssetAccount(name: item.name, category: .investment, subType: .stock, ticker: item.code)
            old.isExchangeTradedFund = true
            old.investmentAlias = "  自选  "
            XCTAssertEqual(old.holdingDisplayName, "自选")
            XCTAssertTrue(InvestmentFilter.fund.matches(old))
            XCTAssertFalse(InvestmentFilter.stock.matches(old))
            XCTAssertEqual(old.quoteKey, "fund." + item.code)
            old.investmentAlias = " "
            XCTAssertEqual(old.holdingDisplayName, item.name)
        }
        let stock = AssetAccount(name: "贵州茅台", category: .investment, subType: .stock, ticker: "600519")
        stock.investmentAlias = "ETF联接A"
        XCTAssertEqual(stock.subType, .stock)
        XCTAssertTrue(stock.usesExchangeQuotes)
    }

    func testEastmoneySearchDeduplicatesCodeAndKind() {
        let json = #"{"QuotationCodeTable":{"Data":[{"Code":"600519","Name":"贵州茅台","Classify":"AStock","SecurityTypeName":"沪A"},{"Code":"600519","Name":"贵州茅台","Classify":"AStock","SecurityTypeName":"沪A"}]}}"#
        XCTAssertEqual(QuoteParser.eastmoneySearch(from: Data(json.utf8)).count, 1)
    }

    func testEastmoneySearchRejectsMalformedInput() {
        XCTAssertTrue(QuoteParser.eastmoneySearch(from: Data("nope".utf8)).isEmpty)
        XCTAssertTrue(
            QuoteParser.eastmoneySearch(from: Data(#"{"QuotationCodeTable":null}"#.utf8)).isEmpty
        )
        XCTAssertTrue(
            QuoteParser.eastmoneySearch(
                from: Data(#"{"QuotationCodeTable":{"Data":[]}}"#.utf8)
            ).isEmpty
        )
    }
}
