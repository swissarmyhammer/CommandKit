import Foundation

/// Transports a ``Command`` over networks.
public struct CommandMessage: Codable {
    let commandTypeName: TypeNamed.TypeName
    let commandData: Data
    let commandHeader: CommandHeader

    /// Decode the contained command:
    public func asCommand(_ codec: TypeNamedCodec) throws -> any Command {
        return try codec.decode(typeName: commandTypeName, data: commandData) as! any Command
    }
}
