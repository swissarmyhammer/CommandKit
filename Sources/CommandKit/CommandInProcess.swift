import Foundation
import Tagged

/// A command that is being processed in a ``CommandProcessor``, with runtime metadata.
@MainActor
public struct CommandInProcess<CommandType: Command> {
    /// Running on this command processor.
    public let commandProcessor: CommandProcessor
    /// Header metadata about the command while being processed.
    public let header: CommandHeader
    /// The command being processed.
    public let command: CommandType

    /// True if running on the origin ``CommandProcessor`` where the command was initially posted.
    public var onOrigin: Bool {
        commandProcessor.id == header.postedToCommandProcessorID
    }

    /// Is this command originally from the running command processor?
    public var wasCommandStartedLocally: Bool { onOrigin }

    /// Encode as a message for transport.
    public func asMessage(_ codec: TypeNamedCodec) throws -> CommandMessage {
        try .init(commandTypeName: command.typeName, commandData: codec.encode(command), commandHeader: header)
    }
}
