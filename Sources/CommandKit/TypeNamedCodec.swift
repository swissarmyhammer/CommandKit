import Foundation
import Synchronization
import Tagged

/// Generically encode and decode ``TypeNamed`` types.
///
/// This keeps track of specified generic encoder/decoder pairs, keyed by the `typeName`
/// in order to provide encoding and decoding a family of generic types.
///
/// Registration is thread safe: network transports decode off the main actor.
public final class TypeNamedCodec: Sendable {
    /// Errors we might encounter.
    public enum Errors: Error {
        case NoCodecRegistered(typeName: TypeNamed.TypeName)
        case CouldNotEncode(typeName: TypeNamed.TypeName)
        case CouldNotDecode
    }

    /// ``TypeNamedCodec`` supports types with these protocols.
    public typealias Supported = Codable & Sendable & TypeNamed

    private struct Codec: Sendable {
        let encode: @Sendable (any Supported) throws -> Data
        let decode: @Sendable (Data) throws -> any Supported
    }

    private let codecs = Mutex<[TypeNamed.TypeName: Codec]>([:])

    public init() {}

    /// Register a type for later encoding and decoding.
    public func register<T: Supported>(_ forType: T.Type) {
        codecs.withLock { codecs in
            guard codecs[forType.typeName] == nil else { return }
            codecs[forType.typeName] = Codec(
                // here is 'the magic' -- we know the specified generic
                // so we can use Codable by forcing the cast to what we 'know' via registration
                encode: { instance in try JSONEncoder().encode(instance as! T) },
                // and the inverse of the magic, having captured the specified generic we can restore the type
                decode: { data in try JSONDecoder().decode(T.self, from: data) }
            )
        }
    }

    private func codec(named typeName: TypeNamed.TypeName) -> Codec? {
        codecs.withLock { $0[typeName] }
    }

    /// Encode a supported type as data for transmission.
    public func encode<T: Supported>(_ instance: T) throws -> Data {
        register(T.self)
        guard let data = try? codec(named: instance.typeName)?.encode(instance) else {
            throw Errors.CouldNotEncode(typeName: instance.typeName)
        }
        return data
    }

    /// Decode a supported type from transmitted data, trying every registered type.
    ///
    /// This requires the type that might be in the data to have previously been seen by ``register(_:)`` or ``encode(_:)``.
    public func decode(_ data: Data) throws -> any Supported {
        let all = codecs.withLock { Array($0.values) }
        for codec in all {
            if let supported = try? codec.decode(data) {
                return supported
            }
        }
        throw Errors.CouldNotDecode
    }

    /// Decode a supported type from transmitted data when you know the ``TypeNamed/TypeName``,
    /// likely from a containing message.
    public func decode(typeName: TypeNamed.TypeName, data: Data) throws -> any Supported {
        guard let codec = codec(named: typeName) else {
            throw Errors.NoCodecRegistered(typeName: typeName)
        }
        guard let supported = try? codec.decode(data) else {
            throw Errors.CouldNotDecode
        }
        return supported
    }
}
