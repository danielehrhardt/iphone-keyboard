import CryptoKit
import Foundation

/// Words, or words and what they followed, that are recognised when they come again but can't be
/// read: hashes with a key that is random for every installation.
struct Fingerprints: Codable, Equatable, Sendable {
    var values: Set<UInt32> = []

    init() {}

    init(from decoder: Decoder) throws {
        let data = [UInt8](try decoder.singleValueContainer().decode(Data.self))
        values = Set(stride(from: 3, to: data.count, by: 4).map { i in data[(i - 3)...i].reduce(0) { $0 << 8 | UInt32($1) } })
    }

    /// Sorted: not one after the other.
    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(Data(values.sorted().flatMap { v in stride(from: 24, through: 0, by: -8).map { UInt8(truncatingIfNeeded: v >> $0) } }))
    }

    static func newKey() -> Data { SymmetricKey(size: .bits128).withUnsafeBytes { Data($0) } }

    static func value(of text: String, key: Data) -> UInt32 {
        HMAC<SHA256>.authenticationCode(for: Data(text.utf8), using: SymmetricKey(data: key)).prefix(4).reduce(0) { $0 << 8 | UInt32($1) }
    }
}
