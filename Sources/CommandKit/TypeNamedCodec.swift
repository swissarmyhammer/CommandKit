
import Foundation
import Tagged

/// Generically encode and decode ``TypeNamed`` types.
///
/// This keeps track of specified generic encoder/decoder pairs, keyed by the `typeName`
/// in order to provide encoding and decoding a family of generic types.
public class TypeNamedCodec {
    /// Errors we might encounter.
    public enum Errors: Error {
        case NoCodecRegistered(typeName: TypeNamed.TypeName)
        case CouldNotEncode(typeName: TypeNamed.TypeName)
        case CouldNotDecode
    }

    /// ``TypeNamedCodec`` supports types with these protocols.
    ///
    /// Internally, the ``TypeNamedCodec`` is rather loosely typed by the supported protocols
    /// so we can handle any generic specification as long as the generic type is supported.
    public typealias Supported = Codable & TypeNamed

    typealias Encoder = (Supported) throws -> Data

    typealias Decoder = (Data) throws -> Supported

    struct Codec {
        let encoder: Encoder
        let decoder: Decoder
    }

    private var codecs: [TypeNamed.TypeName: Codec] = [:]

    /// Register a type for later encoding and decoding.
    public func register<T: Supported>(_ forType: T.Type) {
        if codecs[forType.typeName] != nil {
            // already registered, no op
        } else {
            codecs[forType.typeName] = .init(
                encoder: { instance in
                    // here is 'the magic' -- we know the specified generic
                    // so we can use Codable by forcing the cast to what we 'know'
                    // via registration
                    try JSONEncoder().encode(instance as! T)
                },
                decoder: { data in
                    // and the inverse of the magic, having captured the specified generic
                    // we can restore the type
                    try JSONDecoder().decode(T.self, from: data) as Supported
                }
            )
        }
    }

    /// Encode a supported type as data for transmission.
    public func encode<T: Supported>(_ instance: T) throws -> Data {
        register(type(of: instance))
        if let data = try? codecs[instance.typeName]?.encoder(instance) {
            return data
        } else {
            throw Errors.CouldNotEncode(typeName: instance.typeName)
        }
    }

    /// Decode a supported type from transmitted data.
    ///
    /// This requires the type that might be in the data to have previously been seen by ``register``or ``encode``.
    public func decode(_ data: Data) throws -> Supported {
        // this is not the worlds fastest algorithm
        // but it is very generic
        for codec in codecs.values {
            if let supported = try? codec.decoder(data) {
                return supported
            }
        }
        // oh no! -- never found a decoder
        throw Errors.CouldNotDecode
    }
    
    /// Decode a supported type from transmitted data.
    ///
    /// This requires you know the ``TypeNamed.TypeName`` ahead of time, likely from a containing message.
    ///
    /// This requires the type that might be in the data to have previously been seen by ``register``or ``encode``.
    public func decode(typeName: TypeNamed.TypeName, data: Data) throws -> Supported {
        if let codec = codecs[typeName] {
            if let supported = try? codec.decoder(data) {
                return supported
            } else {
                throw Errors.CouldNotDecode
            }
        } else {
            throw Errors.NoCodecRegistered(typeName: typeName)
        }
    }
}
