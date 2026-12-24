import Foundation
import Tagged

/// Transports a ``Command`` over networks.
public struct CommandMessage: Codable, Sendable {
    public let commandTypeName: TypeNamed.TypeName
    public let commandData: Data
    public let commandHeader: CommandHeader

    /// Decode the contained command.
    public func asCommand(_ codec: TypeNamedCodec) throws -> any Command {
        guard let command = try codec.decode(typeName: commandTypeName, data: commandData) as? any Command else {
            throw TypeNamedCodec.Errors.CouldNotDecode
        }
        return command
    }
}

extension CommandMessage {
    /// The message as bytes, the same on every transport that carries bytes.
    func encoded() throws -> Data {
        try JSONEncoder().encode(self)
    }

    /// A message read back from the bytes ``encoded()`` made.
    init(encoded data: Data) throws {
        self = try JSONDecoder().decode(Self.self, from: data)
    }
}

/// An endless sequence of every ``CommandMessage`` that passes through a ``CommandProcessor``.
///
/// Get one with ``CommandProcessor/subscribe()`` to hear everything processed, or with
/// ``CommandProcessor/outgoing()`` to hear what a transport should send.
public typealias CommandMessageChannel = AsyncStream<CommandMessage>
