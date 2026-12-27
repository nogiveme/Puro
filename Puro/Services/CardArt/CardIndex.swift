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
    let automatic: Bool
    let choices: [CardArtChoice]
    static let none = CardArtMatch(automatic: false, choices: [])
}

enum CardArtFailure: LocalizedError {
    case incompatible, missingArt, model, picture
    case wrongKind(CardKind)
    var errorDescription: String? {
        switch self {
        case .incompatible: "该卡库与当前识别模型不兼容，请使用配套版本"
        case .missingArt: "当前卡库中没有此卡面"
        case .model: "暂时无法加载识别模型，仍可手动查找"
        case .picture: "卡面不够清晰，请将银行卡正面完整放入框内"
        case .wrongKind(let kind): "此处仅支持\(kind.rawValue)，请核对卡片类型或手动查找。"
        }
    }
}

struct CardArtGroup: Sendable {
    let artworkID: String
    let choices: [CardArtChoice]
    let review: Bool
}

struct CardThresholds: Decodable, Sendable {
    let minimum: Float
    let automatic: Float
    let margin: Float
    let regionWeight: Float

    // A service release cannot lower the safety floor or enable untested reranking.
    var valid: Bool {
        (0.65...1).contains(minimum) && (max(minimum, 0.96)...1).contains(automatic)
            && (0.25...1).contains(margin) && regionWeight == 0
    }
}

struct CardDescriptor: Sendable {
    let embedding: [Float]
    let regions: [UInt8]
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
    static let checkpoint = "dinov2-s14-224-ae1e99fcefd5-v1"
    static let preprocessing = "rgb-bilinear-center-127-cw-v1"
    static let dimension = 384
    static let regionCount = 160

    let groups: [CardArtGroup]
    let thresholds: CardThresholds
    let vectors: [Float]
    let regions: [UInt8]
    let allowAutomatic: Bool

    init(catalog: CardCatalog, thresholds: CardThresholds, vectors: [Float], regions: [UInt8],
         allowAutomatic: Bool) throws {
        groups = catalog.groups
        guard thresholds.valid, vectors.count == groups.count * Self.dimension,
              regions.count == groups.count * Self.regionCount else { throw CardServiceError.invalid }
        for i in groups.indices {
            let base = i * Self.dimension
            let norm = vectors[base..<(base + Self.dimension)].reduce(Float(0)) { $0 + $1 * $1 }
            guard (0.995...1.005).contains(norm) else { throw CardServiceError.invalid }
        }
        self.thresholds = thresholds
        self.vectors = vectors
        self.regions = regions
        self.allowAutomatic = allowAutomatic
    }

    static func decodeVectors(_ data: Data) -> [Float] {
        data.withUnsafeBytes { bytes in
            var result = [Float]()
            result.reserveCapacity(data.count / 2)
            for i in stride(from: 0, to: data.count, by: 2) {
                let bits = UInt16(littleEndian: bytes.loadUnaligned(fromByteOffset: i, as: UInt16.self))
                result.append(Float(Float16(bitPattern: bits)))
            }
            return result
        }
    }

    func match(_ queries: [CardDescriptor], kind: CardKind) throws -> CardArtMatch {
        guard !queries.isEmpty, queries.allSatisfy({
            $0.embedding.count == Self.dimension && $0.regions.count == Self.regionCount &&
            (0.99...1.01).contains($0.embedding.reduce(0) { $0 + $1 * $1 })
        }) else { throw CardArtFailure.picture }

        // Score both orientations once per distinct artwork.
        var best = [Float](repeating: -2, count: groups.count)
        var rotation = [Int](repeating: 0, count: groups.count)
        for (q, descriptor) in queries.enumerated() {
            try Task.checkCancellation()
            let scores = similarities(descriptor.embedding)
            for i in scores.indices where scores[i] > best[i] {
                best[i] = scores[i]
                rotation[i] = q
            }
        }
        // A clear match from the other tab must not promote a weaker lookalike.
        let nearest = best.indices.sorted { best[$0] > best[$1] }
        guard let top = nearest.first, best[top] >= thresholds.minimum else { return .none }
        guard groups[top].choices.contains(where: kind.includes) else { throw CardArtFailure.wrongKind(kind) }
        let difference = nearest.dropFirst().first.map { best[top] - best[$0] } ?? 0
        let winner = groups[top]
        // A strong visual mismatch can veto an automatic result, never elevate a weak one.
        let local = localEvidence(row: top, query: queries[rotation[top]].regions)
        let automatic = allowAutomatic && !winner.review && winner.choices.count == 1 &&
            best[top] >= thresholds.automatic && difference >= thresholds.margin && local
        if automatic { return CardArtMatch(automatic: true, choices: winner.choices) }
        let candidates = nearest.filter {
            best[$0] >= thresholds.minimum && groups[$0].choices.contains(where: kind.includes)
        }
        return CardArtMatch(automatic: false, choices: candidates.prefix(3).flatMap {
            groups[$0].choices.filter(kind.includes)
        })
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

    private func localEvidence(row: Int, query: [UInt8]) -> Bool {
        var usable = 0
        var agreement = 0
        let base = row * Self.regionCount
        for block in 0..<40 {
            let x = block % 8, y = block / 8, p = 4 * block
            // Omit likely personalized text and chip cells, and clipped highlights.
            if (y >= 3 && x < 6) || (y == 2 && x < 3) { continue }
            if query[p...p+2].min()! > 247 && regions[base+p...base+p+2].min()! < 200 { continue }
            let delta = (0..<3).reduce(0) { $0 + abs(Int(query[p + $1]) - Int(regions[base + p + $1])) }
            let edgeDelta = abs(Int(query[p + 3]) - Int(regions[base + p + 3]))
            usable += 1
            if delta < 165 && edgeDelta < 38 { agreement += 1 }
        }
        return usable >= 12 && agreement * 10 >= usable * 7
    }
}
