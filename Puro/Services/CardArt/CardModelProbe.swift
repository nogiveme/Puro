import Foundation

/// Calibration signal for the bundled encoder. Never uses a user photo.
enum CardModelProbe {
    static let minimumCosine: Float = 0.999

    static func similarity(_ embedding: [Float]) -> Float? {
        guard let reference = Data(base64Encoded: probe, options: .ignoreUnknownCharacters),
              reference.count == embedding.count * MemoryLayout<Float>.stride else { return nil }
        return reference.withUnsafeBytes { bytes in
            embedding.enumerated().reduce(Float(0)) { sum, pair in
                let value = bytes.loadUnaligned(fromByteOffset: pair.offset * MemoryLayout<Float>.stride,
                                                as: Float.self)
                return sum + value * pair.element
            }
        }
    }

    // Normalized Float32 little-endian ONNX output on arange(...) % 256.
    private static let probe = """
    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
    """
}
