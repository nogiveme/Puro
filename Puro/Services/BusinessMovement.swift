import Foundation

enum BusinessAction: String {
    case lend, borrow, collect, repay, sell

    var title: String {
        switch self {
        case .lend: "借出或垫付"
        case .borrow: "借入"
        case .collect: "收款"
        case .repay: "还款"
        case .sell: "处置"
        }
    }

    var isOutflow: Bool { self == .lend || self == .repay }
    var isOpening: Bool { self == .lend || self == .borrow }
}

struct BusinessError: LocalizedError, Equatable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }

    static let stale = BusinessError("明细已变化，请重新打开核对。")
    static let invalidMoney = BusinessError("请填写有效的人民币金额，最多两位小数。")
}

/// 金额输入和收还款运算全程使用分。旧账本的 Double 只在持久化边界转换。
struct BusinessMovement {
    let action: BusinessAction
    let principal: Int64
    let interest: Int64
    let itemDelta: Int64
    let cashDelta: Int64

    init(action: BusinessAction, outstanding: Int64, principal: Int64, interest: Int64 = 0) throws {
        guard outstanding >= 0, principal >= 0, interest >= 0,
              principal > 0 || action == .sell,
              interest == 0 || action == .collect || action == .repay else {
            throw BusinessError.invalidMoney
        }
        let (total, overflow) = principal.addingReportingOverflow(interest)
        guard !overflow else { throw BusinessError.invalidMoney }
        self.action = action
        self.principal = principal
        self.interest = interest
        switch action {
        case .lend, .borrow:
            guard outstanding == 0 else { throw BusinessError.stale }
            itemDelta = principal
        case .collect, .repay:
            guard principal <= outstanding else {
                throw BusinessError(action == .collect ? "本金不能超过当前待收金额。" : "本金不能超过当前待还金额。")
            }
            itemDelta = -principal
        case .sell:
            itemDelta = -outstanding
        }
        cashDelta = action.isOutflow ? -total : total
    }

    static func adding(_ delta: Int64, to current: Int64) throws -> Int64 {
        let (result, overflow) = current.addingReportingOverflow(delta)
        guard !overflow, current >= 0 else { throw BusinessError.invalidMoney }
        guard result >= 0 else { throw BusinessError("可用金额不足，请核对后再试。") }
        return result
    }

    static func cents(_ input: String) throws -> Int64 {
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let digits = raw.split(separator: ".", omittingEmptySubsequences: false)
        guard !raw.isEmpty, digits.count <= 2, let first = digits.first, !first.isEmpty,
              digits.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }) else {
            throw BusinessError.invalidMoney
        }
        let fraction = digits.count == 2 ? String(digits[1]) : ""
        guard fraction.count <= 2,
              let result = Int64(String(first) + fraction + String(repeating: "0", count: 2 - fraction.count)) else {
            throw BusinessError.invalidMoney
        }
        return result
    }
}
