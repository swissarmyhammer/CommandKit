import Foundation

extension String {
    /// One random face from the emoticon block.
    static func randomEmoji() -> String {
        let scalar = UnicodeScalar(UInt32.random(in: 0x1F601 ... 0x1F64F))
        return scalar.map { String($0) } ?? "🎲"
    }
}
