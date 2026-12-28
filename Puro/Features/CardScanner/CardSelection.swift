import Foundation

/// The only result that leaves the scanner. No capture, account number,
/// vector, score or mutable catalog row is part of the account draft.
struct CardSelection: Identifiable, Hashable, Sendable {
    let artworkID: String
    let productID: String?
    let issuer: String
    let name: String
    let category: AssetCategory

    var id: String { artworkID + "/" + (productID ?? "") }

    func accountName(keeping current: String, previousSuggestion: String?) -> String {
        current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || current == previousSuggestion
            ? name : current
    }

    init(artworkID: String, productID: String?, issuer: String, name: String, category: AssetCategory) {
        self.artworkID = artworkID
        self.productID = productID
        self.issuer = CardIssuer.normalized(issuer)
        self.name = name
        self.category = category
    }

    init(_ product: CardArtChoice) {
        self.init(artworkID: product.artworkID, productID: product.productID, issuer: product.issuer,
                  name: product.name, category: product.isCredit ? .liability : .liquid)
    }
}

enum CardIssuer {
    static func normalized(_ name: String) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        switch trimmed {
        case "中国建设银行": return "建设银行"
        case "中国工商银行": return "工商银行"
        case "中国农业银行": return "农业银行"
        case "中国邮政储蓄银行", "邮政储蓄银行": return "邮储银行"
        default: return trimmed
        }
    }
}

struct CardCandidate: Identifiable, Sendable {
    let id: String
    let products: [CardArtChoice]

    var coverOnly: CardSelection? {
        guard products.count > 1, let first = products.first,
              products.allSatisfy({
                  CardIssuer.normalized($0.issuer) == CardIssuer.normalized(first.issuer)
                      && $0.isCredit == first.isCredit
              }) else { return nil }
        return cover(afterChecking: CardSelection(first))
    }

    /// For shared designs spanning issuers or card kinds, a person must
    /// explicitly identify one of the offered choices before omitting its SKU.
    func cover(afterChecking selection: CardSelection?) -> CardSelection? {
        guard let selection, selection.artworkID == id, products.contains(where: {
            CardIssuer.normalized($0.issuer) == selection.issuer &&
                ($0.isCredit ? AssetCategory.liability : .liquid) == selection.category
        }) else { return nil }
        let type = selection.category == .liability ? "信用卡" : "储蓄卡"
        return CardSelection(artworkID: id, productID: nil, issuer: selection.issuer,
                             name: selection.issuer + type, category: selection.category)
    }

    static func grouped(_ results: [CardArtChoice]) -> [Self] {
        var seen = Set<String>()
        let grouped = Dictionary(grouping: results, by: \.artworkID)
        return results.compactMap {
            guard seen.insert($0.artworkID).inserted,
                  let products = grouped[$0.artworkID] else { return nil }
            return CardCandidate(id: $0.artworkID, products: products)
        }
    }
}

struct CardPurpose: Sendable {
    let issuer: String
    let expected: AssetCategory

    enum Outcome: Equatable {
        case accept, wrongKind, wrongIssuer
    }

    func check(_ selection: CardSelection) -> Outcome {
        if expected != selection.category { return .wrongKind }
        let namedBank = CardIssuer.normalized(issuer)
        if !namedBank.isEmpty, namedBank != selection.issuer {
            return .wrongIssuer
        }
        return .accept
    }
}
