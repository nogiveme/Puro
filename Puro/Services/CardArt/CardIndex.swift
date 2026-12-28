import Foundation
#if canImport(Accelerate)
import Accelerate
#endif

enum CardKind: String, Sendable {
    case debit = "借记卡"
    case credit = "信用卡"

    func includes(_ choice: CardArtChoice) -> Bool {
        choice.isCredit == (self == .credit)
    }
}

struct CardArtChoice: Codable, Sendable, Identifiable, Hashable {
    let artworkID: String
    let productID: String
    let issuer: String
    let name: String
    let organization: String
    let tier: String
    let isCredit: Bool
    let isPortrait: Bool
    var id: String { artworkID + "/" + productID }
}

struct CardArtMatch: Sendable {
    let kindConflict: Bool
    let choices: [CardArtChoice]
    let similarity: Float
    static let none = CardArtMatch(kindConflict: false, choices: [], similarity: 0)
}

enum CardArtFailure: LocalizedError {
    case incompatible, missingArt, model, picture
    case wrongKind(CardKind)
    var errorDescription: String? {
        switch self {
        case .incompatible: "该卡库与当前识别模型不兼容，请使用配套版本"
        case .missingArt: "当前卡库中没有此卡面"
        case .model: "暂时无法加载识别模型，仍可手动查找"
        case .picture: "卡面不够清晰，请露出银行标志和主要图案"
        case .wrongKind(let kind): "此处仅支持\(kind.rawValue)，请核对卡片类型或手动查找。"
        }
    }
}

struct CardArtGroup: Sendable {
    let artworkID: String
    let choices: [CardArtChoice]
}

struct CardCatalog: Sendable {
    let groups: [CardArtGroup]
    let locations: [String: Int]

    init(groups: [CardArtGroup]) throws {
        guard !groups.isEmpty else { throw CardServiceError.invalid }
        var locations: [String: Int] = [:]
        for (i, group) in groups.enumerated() {
            guard locations.updateValue(i, forKey: group.artworkID) == nil,
                  !group.choices.isEmpty, group.choices.count <= 64,
                  Set(group.choices.map(\.productID)).count == group.choices.count,
                  UUID(uuidString: group.artworkID) != nil,
                  group.choices.allSatisfy({
                      $0.artworkID == group.artworkID && UUID(uuidString: $0.productID) != nil &&
                      !$0.issuer.isEmpty && !$0.name.isEmpty &&
                      [$0.name, $0.issuer, $0.tier, $0.organization].allSatisfy { field in
                          field.utf8.count <= 512 && field.rangeOfCharacter(from: .controlCharacters) == nil
                      }
                  }) else { throw CardServiceError.invalid }
        }
        self.groups = groups
        self.locations = locations
    }

    private static let aliases = [
        "中国银行": "中行 BOC", "中国工商银行": "工行 ICBC", "中国建设银行": "建行 CCB",
        "中国农业银行": "农行 ABC", "招商银行": "招行 CMB", "交通银行": "交行 BOCOM",
        "中国邮政储蓄银行": "邮储银行 邮储 PSBC"
    ]

    func search(_ text: String, kind: CardKind, limit: Int) -> [CardArtChoice] {
        guard limit > 0 else { return [] }
        let words = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var result: [CardArtChoice] = []
        for group in groups {
            for product in group.choices where kind.includes(product) {
                let detail = [product.issuer, Self.aliases[product.issuer] ?? "", product.name,
                              product.organization, product.tier,
                              product.isCredit ? "信用卡 贷记卡" : "借记卡 储蓄卡"].joined(separator: " ")
                if words.allSatisfy({ detail.localizedCaseInsensitiveContains($0) }) {
                    result.append(product)
                    if result.count == limit { return result }
                }
            }
        }
        return result
    }
}

struct CardIndex: Sendable {
    static let checkpoint = "pp-shituv2-lcnetv2-base-6253fdc9da6a"
    static let preprocessing = "rgb-bilinear-stretch-224-cw-v1"
    static let dimension = 512
    // Candidate suggestions only. This is not a probability or an auto-accept threshold.
    static let minimumSimilarity: Float = 0.5

    let groups: [CardArtGroup]
    let vectors: [Float]

    init(catalog: CardCatalog, vectors: [Float]) throws {
        groups = catalog.groups
        guard vectors.count == groups.count * Self.dimension else { throw CardServiceError.invalid }
        // Restore unit length after FP16 storage before computing cosine similarities.
        var normalized = vectors
        for i in groups.indices {
            let base = i * Self.dimension
            let range = base..<(base + Self.dimension)
            let norm = sqrt(vectors[range].reduce(Float(0)) { $0 + $1 * $1 })
            guard (0.995...1.005).contains(norm) else { throw CardServiceError.invalid }
            for j in range { normalized[j] /= norm }
        }
        self.vectors = normalized
    }

    static func decodeVectors(_ data: Data) -> [Float] {
        guard data.count.isMultiple(of: 2) else { return [] }
        return data.withUnsafeBytes { bytes in
            var result = [Float]()
            result.reserveCapacity(data.count / 2)
            for i in stride(from: 0, to: data.count, by: 2) {
                let bits = UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt16.self))
                result.append(Float(Float16(bitPattern: bits)))
            }
            return result
        }
    }

    func match(_ queries: [[Float]], kind: CardKind) throws -> CardArtMatch {
        guard !queries.isEmpty, queries.allSatisfy({
            $0.count == Self.dimension && (0.99...1.01).contains($0.reduce(Float(0)) { $0 + $1 * $1 })
        }) else { throw CardArtFailure.picture }

        var best = [Float](repeating: -2, count: groups.count)
        for query in queries {
            try Task.checkCancellation()
            let scores = similarities(query)
            for i in scores.indices { best[i] = max(best[i], scores[i]) }
        }
        // Keep the three highest-scoring distinct designs, breaking ties by catalog order.
        var top: Int?
        var candidates: [Int] = []
        for i in best.indices where best[i] >= Self.minimumSimilarity {
            if best[i] > (top.map { best[$0] } ?? -2) { top = i }
            guard groups[i].choices.contains(where: kind.includes) else { continue }
            let slot = candidates.firstIndex { best[i] > best[$0] } ?? candidates.count
            if slot < 3 {
                candidates.insert(i, at: slot)
                if candidates.count > 3 { candidates.removeLast() }
            }
        }
        guard let top else { return .none }
        guard let first = candidates.first else { throw CardArtFailure.wrongKind(kind) }
        return CardArtMatch(kindConflict: top != first, choices: candidates.flatMap {
            groups[$0].choices.filter(kind.includes)
        }, similarity: best[first])
    }

    private func similarities(_ query: [Float]) -> [Float] {
        var scores = [Float](repeating: 0, count: groups.count)
        #if canImport(Accelerate)
        vectors.withUnsafeBufferPointer { matrix in
            query.withUnsafeBufferPointer { vector in
                vDSP_mmul(matrix.baseAddress!, 1, vector.baseAddress!, 1, &scores, 1,
                          vDSP_Length(groups.count), 1, vDSP_Length(Self.dimension))
            }
        }
        #else
        for i in scores.indices {
            for j in query.indices { scores[i] += vectors[i * Self.dimension + j] * query[j] }
        }
        #endif
        return scores
    }
}
