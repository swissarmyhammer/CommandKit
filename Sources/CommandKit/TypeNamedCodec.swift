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
        /// More than one registered type can read the data, so there is no telling which it is.
        case Ambiguous(typeNames: [TypeNamed.TypeName])
    }

    /// ``TypeNamedCodec`` supports types with these protocols.
    public typealias Supported = Codable & Sendable & TypeNamed

    private struct Codec: Sendable {
        /// The one type registered under its name.
        let type: ObjectIdentifier
        let fullName: String
        let encode: @Sendable (any Supported) throws -> Data
        let decode: @Sendable (Data) throws -> any Supported
    }

    private let codecs = Mutex<[TypeNamed.TypeName: Codec]>([:])

    public init() {}

    /// Register a type for later encoding and decoding.
    ///
    /// A type name travels between devices and into saved history, so it must name one type.
    /// Registering a second type under a name already taken, say `Dice.Roll` after `Coin.Roll`, stops the app.
    public func register<T: Supported>(_ forType: T.Type) {
        codecs.withLock { codecs in
            if let registered = codecs[forType.typeName] {
                precondition(
                    registered.type == ObjectIdentifier(forType),
                    "\(registered.fullName) and \(String(reflecting: forType)) are both named \(forType.typeName); rename one"
                )
                return
            }
            codecs[forType.typeName] = Codec(
                type: ObjectIdentifier(forType),
                fullName: String(reflecting: forType),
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
    /// Data that more than one registered type can read throws ``Errors/Ambiguous(typeNames:)``: prefer
    /// ``decode(typeName:data:)`` whenever the name is at hand.
    public func decode(_ data: Data) throws -> any Supported {
        let readings = codecs.withLock { Array($0.values) }.compactMap { try? $0.decode(data) }
        guard readings.count < 2 else { throw Errors.Ambiguous(typeNames: readings.map(\.typeName)) }
        guard let supported = readings.first else { throw Errors.CouldNotDecode }
        return supported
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
