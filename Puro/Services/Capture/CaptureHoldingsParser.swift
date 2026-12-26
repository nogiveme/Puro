import Foundation

extension CaptureParser {
    private enum HoldingField: Equatable {
        case identity, shares, price, cost, value, ignored
    }

    /// Each header describes one or more vertically stacked values. Keep ignored
    /// columns as boundaries so profit or sellable shares can't slide into a gap.
    private struct Column {
        var x: CGFloat
        var fields: [HoldingField]
    }

    static func portfolio(_ lines: [CaptureLine]) -> PortfolioScan? {
        guard let start = lines.firstIndex(where: { line in
            let fields = line.cells.flatMap { headerFields($0.text) }
            return fields.contains(.shares) && (fields.contains(.identity) || fields.contains(.price) || fields.contains(.value) || fields.contains(.cost))
        }) else { return nil }

        var columns: [Column] = []
        var dataStart = start
        while dataStart < min(start + 2, lines.count) {
            let row = lines[dataStart]
            let labels = row.cells.filter { !headerFields($0.text).isEmpty }
            guard labels.count >= 2, !row.cells.contains(where: { decimal($0.text) != nil }) else { break }
            for label in labels {
                let fields = headerFields(label.text)
                let x = label.bounds.midX
                if dataStart > start,
                   let index = columns.indices.min(by: { abs(columns[$0].x - x) < abs(columns[$1].x - x) }),
                   abs(columns[index].x - x) < 0.08 {
                    columns[index].fields += fields
                } else {
                    columns.append(Column(x: x, fields: fields))
                }
            }
            dataStart += 1
        }
        guard columns.contains(where: { $0.fields.contains(.shares) }),
              columns.contains(where: { $0.fields.contains(.value) || $0.fields.contains(.price) }) else { return nil }
        if !columns.contains(where: { $0.fields.contains(.identity) }),
           let first = columns.map(\.x).min(), first > 0.18 {
            columns.append(Column(x: first / 3, fields: [.identity]))
        }
        guard columns.contains(where: { $0.fields.contains(.identity) }) else { return nil }
        columns.sort { $0.x < $1.x }
        var portfolio = PortfolioScan()
        for index in 0..<start {
            let cells = lines[index].cells
            for (position, cell) in cells.enumerated() {
                let keys = ["总资产", "资产总额", "资金余额", "现金余额", "证券市值", "股票市值", "总市值"]
                guard let key = keys.first(where: { cell.text.hasPrefix($0) }) else { continue }
                let suffix = String(cell.text.dropFirst(key.count)).trimmingCharacters(in: CharacterSet(charactersIn: ":(元)"))
                var amount = decimal(suffix)
                if suffix.isEmpty, position + 1 < cells.count, let sameLine = decimal(cells[position + 1].text) {
                    amount = sameLine
                } else if suffix.isEmpty, index + 1 < start,
                   let next = lines[index + 1].cells.min(by: {
                       abs($0.bounds.midX - cell.bounds.midX) < abs($1.bounds.midX - cell.bounds.midX)
                   }), abs(next.bounds.midX - cell.bounds.midX) < 0.12 {
                    amount = decimal(next.text)
                }
                guard let amount else { continue }
                switch key {
                case "总资产", "资产总额": portfolio.total = amount
                case "资金余额", "现金余额": portfolio.cash = amount
                default: portfolio.securitiesValue = amount
                }
            }
        }
        let multiLine = columns.contains { $0.fields.count > 1 }
        let marketUnderName = columns.contains { $0.fields == [.identity, .value] }
        var missing = false
        var index = dataStart
        while index < lines.count {
            let first = classified(lines[index], columns: columns)
            index += 1
            let identity = identityText(first, columns: columns)
            guard !identity.isEmpty, !identity.contains("合计"), !identity.contains("总计") else { continue }
            var layers = [first]
            if index < lines.count {
                let next = classified(lines[index], columns: columns)
                let secondID = identityText(next, columns: columns)
                let sameSecurity = secondID.isEmpty || (marketUnderName && decimal(secondID) != nil) ||
                    (secondID.match(#"^(?:SH|SZ)?\d{6}$"#) != nil && identity.match(#"\d{6}"#) == nil)
                if sameSecurity && (multiLine || !secondID.isEmpty) {
                    layers.append(next)
                    index += 1
                }
            }

            let label = marketUnderName ? identity : layers.map { identityText($0, columns: columns) }.joined()
            var item = ScannedHolding()
            item.ticker = label.match(#"(?<!\d)\d{6}(?!\d)"#) ?? ""
            item.name = label.replacingOccurrences(of: #"(?<!\d)(?:SH|SZ)?\d{6}(?!\d)"#, with: "", options: .regularExpression)
            guard item.name.count < 30, !item.name.isEmpty || !item.ticker.isEmpty else { continue }
            for (layer, cells) in layers.enumerated() {
                for (col, values) in cells {
                    let fields = columns[col].fields
                    guard fields.indices.contains(layer), values.count == 1 else { continue }
                    let value = values[0]
                    let number = decimal(value)
                    switch fields[layer] {
                    case .shares: item.shares = number
                    case .price: item.price = number
                    case .cost: item.costPrice = number
                    case .value: item.marketValue = number
                    case .identity, .ignored: break
                    }
                }
            }
            guard item.shares != nil || item.marketValue != nil || item.price != nil else {
                missing = true
                continue
            }
            if item.ticker.isEmpty || item.shares == nil || (item.marketValue == nil && item.price == nil) {
                item.warning = "请补全证券代码、持有数量或估值。"
            }
            if let quantity = item.shares, let price = item.price, let market = item.marketValue,
               abs(quantity * price - market) > quantity * Decimal(5) / 1000 + Decimal(1) / 100 {
                item.warning = "数量与现价相乘不符，请核对市值和单位。"
            }
            portfolio.holdings.append(item)
        }
        guard !portfolio.holdings.isEmpty else { return nil }
        if missing { portfolio.warning = "有行未能读取，请对照原图补全。" }
        if let expected = portfolio.securitiesValue,
           portfolio.holdings.compactMap(\.marketValue).reduce(0, +) != expected {
            portfolio.warning = "已识别市值与证券合计不一致，请核对或补充下一屏。"
        }
        if let total = portfolio.total, let balance = portfolio.cash,
           let securities = portfolio.securitiesValue, balance + securities != total {
            portfolio.warning = "现金与证券市值之和不等于总资产，请核对其他资产或在途资金。"
        }
        return portfolio
    }

    private static func headerFields(_ label: String) -> [HoldingField] {
        let labels = label.replacingOccurrences(of: "(元)", with: "")
            .replacingOccurrences(of: "(股)", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "/|·"))
        return labels.compactMap {
            switch $0 {
            case "名称", "代码", "证券名称", "证券代码", "股票名称", "股票代码", "证券", "股票": .identity
            case "持仓", "持有数量", "持股数量", "持仓数量", "持仓量", "股份余额", "数量": .shares
            case "成本", "成本价", "持仓成本价": .cost
            case "现价", "最新价", "当前价", "市价": .price
            case "市值", "参考市值", "持仓市值", "证券市值": .value
            case "可用", "可卖", "可卖数量", "可用数量", "盈亏", "浮盈", "浮动盈亏", "盈亏率", "盈亏比例",
                 "涨跌幅", "当日盈亏", "今日盈亏", "收益率", "成本金额": .ignored
            default: nil
            }
        }
    }

    private static func classified(_ row: CaptureLine, columns: [Column]) -> [Int: [String]] {
        var result: [Int: [String]] = [:]
        for cell in row.cells {
            let x = cell.bounds.midX
            if let col = columns.indices.min(by: { abs(columns[$0].x - x) < abs(columns[$1].x - x) }),
               abs(columns[col].x - x) < 0.15 {
                result[col, default: []].append(cell.text)
            }
        }
        return result
    }

    private static func identityText(_ cells: [Int: [String]], columns: [Column]) -> String {
        columns.indices.filter { columns[$0].fields.contains(.identity) }
            .flatMap { cells[$0] ?? [] }.joined()
    }

    private static func decimal(_ text: String) -> Decimal? {
        guard text.match(#"^¥?(?:\d{1,3}(?:,\d{3})+|\d{1,12})(?:\.\d{1,6})?(?:股|份|元)?$"#) != nil else { return nil }
        return Decimal(string: text.filter { $0.isNumber || $0 == "." }, locale: Locale(identifier: "en_US_POSIX"))
    }
}
