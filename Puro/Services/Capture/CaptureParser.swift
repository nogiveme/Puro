import Foundation

enum CaptureError: LocalizedError {
    case size, invalidImage, unrecognized, unsettled, currency, ambiguous
    case disabled, duplicate, inboxFull, failed, unsupportedPortfolio

    var errorDescription: String? {
        switch self {
        case .size: "图片过大或为空，请分屏截取清晰图片。"
        case .invalidImage: "无法打开图片，请使用单张静态截图。"
        case .unrecognized: "未识别到可核对的付款或持仓，请截取完整详情页。"
        case .unsettled: "交易未完成或状态不明确，请在到账或支付成功后再试。"
        case .currency: "目前仅识别人民币凭证。"
        case .unsupportedPortfolio: "目前仅支持普通人民币账户的沪深 A 股和场内 ETF 持仓。"
        case .ambiguous: "无法确认实际金额，请选择单笔交易详情。"
        case .disabled: "请先在 Puro 开启快捷指令识别和本机草稿暂存。"
        case .duplicate: "这张图已在 Puro 待核对中。"
        case .inboxFull: "待核对已满，请先处理或删除部分草稿。"
        case .failed: "未能保存草稿，请解锁后在 Puro 内重新选图。"
        }
    }
}

/// Normalized, upright image coordinates with origin at top left.
struct CaptureBox {
    var text: String
    var bounds: CGRect
}

struct CaptureLine {
    var cells: [CaptureBox]
    var text: String { cells.map(\.text).joined() }
}

enum CaptureParser {
    static func parse(_ boxes: [CaptureBox], fingerprint: String) throws -> CaptureDraft {
        guard (1...500).contains(boxes.count) else { throw CaptureError.unrecognized }
        let lines = group(boxes)
        let rows = lines.map(\.text)
        let text = rows.joined(separator: "\n")
        guard !text.hasAny(["验证码", "动态口令", "交易密码", "聊天记录", "按住说话", "撤回了一条消息", "取消发送",
                            "群聊", "发送消息", "以下为新消息", "付款码", "收款码"]) else {
            throw CaptureError.unrecognized
        }
        if text.hasAny(["美元", "港币", "港元", "外币", "US$", "HK$", "USD", "HKD", "EUR", "JPY", "€", "$", "日元"]) {
            throw CaptureError.currency
        }
        if rows.contains(where: { $0.hasAny(["持仓", "持有数量", "持股数量", "股份余额"]) }) {
            if text.hasAny(["信用账户", "融资融券", "融资负债", "融券负债", "维持担保比例",
                            "合约代码", "期权持仓", "港股账户", "美股账户", "持仓(万股)", "数量(万股)"]) {
                throw CaptureError.unsupportedPortfolio
            }
            guard let portfolio = portfolio(lines) else { throw CaptureError.unrecognized }
            return CaptureDraft(fingerprint: fingerprint, portfolio: portfolio)
        }
        let payment = try payment(rows, text: text)
        return CaptureDraft(fingerprint: fingerprint, payment: payment)
    }

    private static func group(_ boxes: [CaptureBox]) -> [CaptureLine] {
        var result: [CaptureLine] = []
        for var box in boxes.sorted(by: { $0.bounds.midY < $1.bounds.midY }) {
            box.text = box.text.precomposedStringWithCompatibilityMapping
                .filter { !$0.isWhitespace }.replacingOccurrences(of: "−", with: "-")
            guard !box.text.isEmpty, box.text.count <= 200 else { continue }
            if let anchor = result.last?.cells.first?.bounds,
               abs(box.bounds.midY - anchor.midY) <= min(box.bounds.height, anchor.height) * 0.55 {
                result[result.count - 1].cells.append(box)
            } else {
                result.append(CaptureLine(cells: [box]))
            }
        }
        for index in result.indices {
            result[index].cells.sort { $0.bounds.minX < $1.bounds.minX }
        }
        return result
    }

    private static func payment(_ rows: [String], text: String) throws -> PaymentScan {
        if text.hasAny(["待付款", "待支付", "尚未付款", "未支付", "支付中", "支付失败", "付款失败", "交易失败",
                        "处理中", "待到账", "待收款", "未到账", "已关闭", "已撤销", "退款中", "退款申请中",
                        "预授权", "冻结中", "解冻", "已取消", "转账失败", "等待对方收款", "转账中",
                        "还款中", "还款失败", "退款失败", "充值失败", "交易关闭", "待确认收款",
                        "到账中", "退款处理中", "未退款", "未还款", "待还款", "已提交申请",
                        "转账已提交", "转账申请", "退款申请成功", "已申请退款", "退款已发起", "等待对方",
                        "待对方", "待领取", "待入账", "未入账", "未收款", "已退还", "转账已退回", "已过期",
                        "转账已受理", "审核中", "到账失败", "延时到账", "到账前", "未实际到账"]) ||
            text.match(#"(?:预计|将在|将于|尚未|等待|审核后|工作日内|小时后)[^\n]{0,25}(?:到账|入账|收款)"#) != nil {
            throw CaptureError.unsettled
        }
        var scan = PaymentScan()
        if text.contains("微信") { scan.channel = .wechat }
        else if text.contains("支付宝") { scan.channel = .alipay }
        else if text.hasAny(["银行流水", "银行交易", "账户明细", "动账通知"]) { scan.channel = .bank }

        let isRefund = text.hasAny(["退款成功", "已退款", "退款已到账", "退款入账成功"]) || rows.contains("退款到账")
        let transferPage = text.hasAny(["转账", "转帐", "零钱充值", "余额充值", "余额提现", "零钱提现", "汇款"])
        if isRefund { scan.purpose = .refund }
        else if text.hasAny(["还款成功", "已还款", "还款到账"]) { scan.purpose = .repayment }
        else if text.hasAny(["对方已收款", "对方已确认收款", "充值成功", "提现成功", "汇款成功"]) { scan.purpose = .transfer }
        else if text.hasAny(["收款成功", "已收款", "转账到账", "转账已到账", "收钱到账", "收到转账"]) { scan.purpose = .collection }
        else if text.hasAny(["转账成功", "转帐成功", "已转账"]) { scan.purpose = .transfer }
        else if text.hasAny(["借款到账", "借款成功"]) { scan.purpose = .borrow }

        let hasDetails = text.hasAny(["账单详情", "交易详情", "支付凭证", "付款详情"])
        let success = rows.contains { row in
            row.match(#"^(?:微信支付|微信|支付宝|当前状态|支付状态|交易状态|付款状态|状态)?:?(?:支付成功|付款成功|已支付|已付款|交易成功|扣款成功)(?:[¥\d+-]|$)"#) != nil
        }
        let negativeDebit = rows.contains { $0.hasPrefix("-") && cents($0) != nil }
        guard scan.purpose != .expense || success || (hasDetails && negativeDebit && text.hasAny(["交易单号", "付款方式", "支付方式"])) else {
            throw CaptureError.unrecognized
        }
        if scan.purpose == .expense && transferPage { scan.purpose = .transfer }
        if scan.purpose == .expense && text.hasAny(["退款详情", "退款金额", "退款状态", "申请退款中"]) {
            throw CaptureError.unsettled
        }
        let amountLabels: [String]
        switch scan.purpose {
        case .refund: amountLabels = ["实际退款", "实退金额", "退款金额", "退款到账金额"]
        case .transfer: amountLabels = ["转账金额", "转帐金额", "充值金额", "提现金额", "汇款金额"]
        case .repayment: amountLabels = ["本次还款金额", "还款金额", "实还金额"]
        case .collection, .borrow: amountLabels = ["收款金额", "到账金额", "借款金额", "转账金额"]
        default: amountLabels = ["实际支付金额", "实际付款", "实际支付", "实付金额", "实付款", "实付", "实际扣款"]
        }
        var amountFields = fields(amountLabels, rows)
        if amountFields.isEmpty && !isRefund {
            amountFields = fields(["实付金额", "实付", "付款金额", "支付金额", "扣款金额", "交易金额"], rows)
        }
        if amountFields.isEmpty {
            amountFields = rows.compactMap { row in
                let amount = row.replacingOccurrences(
                    of: #"^(?:微信支付|支付宝)?(?:支付成功|付款成功|交易成功|还款成功|充值成功|转账成功|收款成功|退款成功|已退款)[:：]?"#,
                    with: "", options: .regularExpression
                )
                guard amount.hasAny(["¥", "元", "-", "+"]) || amount != row || amount.match(#"^\d+\.\d{2}$"#) != nil else { return nil }
                if isRefund, amount.first == "-" { return nil }
                return cents(amount) == nil ? nil : amount
            }
        }
        guard amountFields.count == 1, let amount = amountFields.first, let total = cents(amount) else {
            throw CaptureError.ambiguous
        }
        let incoming = [.collection, .refund, .borrow].contains(scan.purpose)
        guard incoming ? !amount.contains("-") : !amount.contains("+") else { throw CaptureError.ambiguous }
        scan.amountCents = total
        if scan.purpose == .expense || isRefund {
            let merchant = fields(["商户全称", "商户名称", "商家名称", "商家全称", "商户"], rows).first {
                !$0.hasAny(["门店", "地点", "编号"]) && safeDetail($0)
            }
            let payee = fields(["收款方", "付款给", "交易对方"], rows).first(where: businessName)
            // Unlabelled success pages often put the store name just above the amount.
            if let name = merchant ?? payee {
                scan.merchant = name
            } else if let index = rows.firstIndex(of: amount), index > 0, businessName(rows[index - 1]) {
                scan.merchant = rows[index - 1]
            }
            scan.note = purchaseDetails(rows, merchant: scan.merchant)
        }
        let referenceLabels = isRefund ? ["退款单号", "退款交易号", "退款编号"] : ["交易单号", "交易订单号", "交易号", "支付单号"]
        let ids = fields(referenceLabels, rows).filter { $0.match(#"^[0-9A-Za-z_-]{6,64}$"#) != nil }
        if ids.count > 1 { throw CaptureError.ambiguous }
        scan.transactionID = ids.first ?? ""
        let dateKeys = isRefund ? ["退款时间", "到账时间"] : ["交易时间", "支付时间", "付款时间", "转账时间", "还款时间"]
        if let stamp = fields(dateKeys, rows).first { scan.occurredAt = date(stamp) }
        let fundingKeys: [String]
        switch scan.purpose {
        case .refund: fundingKeys = ["退款去向", "退回方式", "退回至", "退款至"]
        case .collection, .borrow: fundingKeys = ["到账账户", "收款账户"]
        default: fundingKeys = ["付款方式", "支付方式", "扣款方式", "扣款账户", "资金来源", "充值方式", "还款方式"]
        }
        let methods = fields(fundingKeys, rows)
        if methods.count > 1 || text.hasAny(["组合支付", "组合付款", "混合支付", "组合扣款", "多渠道支付"]) ||
            methods.first?.hasAny(["+", "、", "和银行卡"]) == true ||
            hasFundingBreakdown(rows, keys: fundingKeys) {
            scan.multipleSources = true
            scan.warning = "可能有多种付款方式，请核对金额和资金来源。"
        } else if let method = methods.first {
            identify(method, scan: &scan)
        }
        return scan
    }

    /// Split-tender receipts can list two amounts under a single 付款方式 header.
    private static func hasFundingBreakdown(_ rows: [String], keys: [String]) -> Bool {
        guard let start = rows.firstIndex(where: { row in keys.contains { row.hasPrefix($0) } }) else { return false }
        let parts = rows[start...].prefix(3).filter { line in
            line.hasAny(["零钱", "余额", "花呗", "储蓄卡", "信用卡", "借记卡", "银行卡"]) &&
            line.match(#"(?:¥\d+(?:\.\d{1,2})?|\d+(?:\.\d{1,2})?元)$"#) != nil
        }
        return parts.count > 1
    }

    private static func businessName(_ value: String) -> Bool {
        safeDetail(value) && value.match(#"^[\p{Han}A-Za-z0-9()·-]+(?:店|超市|便利|餐厅|咖啡|商场|公司|商行|商铺|药房|面馆)\)?$"#) != nil
    }

    /// Only labeled business fields are eligible. Do not take delivery addresses,
    /// contact details, transaction remarks or the device's location as store data.
    private static func purchaseDetails(_ rows: [String], merchant: String) -> String {
        let labels = [
            ["门店名称", "门店名", "消费门店", "交易门店", "商户门店", "分店名称", "门店"],
            ["消费地点", "交易地点", "付款地点", "消费位置", "门店位置", "门店地址", "商户地址", "商家地址"],
            ["商品说明", "商品名称", "商品详情", "商品信息", "商品明细", "商品"]
        ]
        var parts: [String] = []
        for keys in labels {
            for candidate in fields(keys, rows) where parts.count < 5 {
                guard safeDetail(candidate), !candidate.hasPrefix("位置"), !merchant.contains(candidate) else { continue }
                var value = candidate
                if merchant.count >= 2 && value.hasPrefix(merchant) {
                    value = String(value.dropFirst(merchant.count)).trimmingCharacters(in: CharacterSet(charactersIn: "-·()"))
                }
                guard !value.isEmpty, !parts.contains(where: { $0.contains(value) }) else { continue }
                parts.append(value)
            }
        }
        return parts.joined(separator: " · ")
    }

    private static func safeDetail(_ value: String) -> Bool {
        guard (1...50).contains(value.count),
              !value.hasAny(["收货", "配送", "送达", "收件", "地址", "家庭", "住宅", "小区", "单元", "住址",
                             "联系人", "电话", "手机", "经度", "纬度", "坐标", "身份证", "姓名", "账号", "尾号", "备注",
                             "订单号", "交易单号", "商户号", "支付时间", "交易时间", "付款方式", "支付方式",
                             "银行卡", "收款账户", "@", "://", "**"]) else { return false }
        return value.match(#"\d{6,}|\d+\.\d{3,}|\d+\.\d+[,/]\d+\.|\d+(?:栋|室|幢|号楼)|\d+[,-]\d+[,-]\d+"#) == nil
    }

    private static func identify(_ method: String, scan: inout PaymentScan) {
        if method.hasAny(["亲属卡", "代付", "零钱通", "余额宝", "亲情卡"]) {
            scan.funding = .other
            scan.warning = "请核对实际出资人或理财账户。"
        } else if method == "零钱" || method == "微信零钱" {
            scan.funding = .wechatBalance
        } else if method == "支付宝余额" || (["账户余额", "余额"].contains(method) && scan.channel == .alipay) {
            scan.funding = .alipayBalance
        } else if method.hasPrefix("花呗") {
            scan.funding = .huabei
        } else {
            if method.hasAny(["信用卡", "贷记卡"]) { scan.funding = .credit }
            else if method.hasAny(["储蓄卡", "借记卡"]) { scan.funding = .debit }
            scan.bank = method.match(#"^[\p{Han}]{1,10}?(?:银行|农信社)|^(?:招行|工行|农行|建行|交行|中行)"#) ?? ""
            scan.lastFour = method.match(#"(?<!\d)\d{4}(?!\d)"#) ?? ""
        }
    }

    private static func fields(_ keys: [String], _ rows: [String]) -> [String] {
        rows.indices.compactMap { index in
            let row = rows[index]
            guard let label = keys.first(where: { row.hasPrefix($0) }) else { return nil }
            let suffix = String(row.dropFirst(label.count)).trimmingCharacters(in: CharacterSet(charactersIn: ":："))
            if !suffix.isEmpty { return suffix }
            return rows.indices.contains(index + 1) ? rows[index + 1] : nil
        }
    }

    private static func cents(_ value: String) -> Int64? {
        guard value.match(#"^(?:[+-]?(?:¥|人民币)?|¥[+-])(?:[0-9]{1,3}(?:,[0-9]{3}){1,3}|[0-9]{1,10})(?:\.[0-9]{1,2})?元?$"#) != nil else { return nil }
        let number = value.filter { $0.isNumber || $0 == "." }
        guard let amount = Decimal(string: number, locale: Locale(identifier: "en_US_POSIX")), amount > 0 else { return nil }
        return NSDecimalNumber(decimal: amount * 100).int64Value
    }

    private static func date(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
        let standard = value.replacingOccurrences(of: "年", with: "-")
            .replacingOccurrences(of: "月", with: "-")
            .replacingOccurrences(of: "日", with: "")
            .replacingOccurrences(of: "/", with: "-")
        formatter.dateFormat = standard.count == 18 ? "yyyy-MM-ddHH:mm:ss" : "yyyy-MM-ddHH:mm"
        return formatter.date(from: standard)
    }
}

extension String {
    fileprivate func hasAny(_ values: [String]) -> Bool { values.contains { contains($0) } }
    func match(_ expression: String) -> String? {
        range(of: expression, options: .regularExpression).map { String(self[$0]) }
    }
}
