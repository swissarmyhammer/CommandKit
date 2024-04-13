
import Foundation

/// Adopt this protocol to define a single unit of work, described as a message.
///
///
/// A ``Command`` is `Codable` and `Sendable` -- commands are inteded to be sent
/// between different machines and devices to allow remote invocation and synchronization of state.
public protocol Command: Codable, Sendable {}

/// Adopt this protocol to provide a command with an undo ability.
public protocol UndoableCommand: Command, Codable, Sendable {
    /// A command that reverses or undoes the overall command.
    ///
    /// This is built from the same stored data as the 'original' command as a property
    /// so that you include all the needed data up front -- that way you don't accidentally
    /// leak in extra runtime state.
    var undoCommand: Command { get }
}

extension Command {
    /// Used for dictionary keys.
    static var typeId: ObjectIdentifier { return ObjectIdentifier(Self.self) }
}

/// A command that is in process, with runtime metadata.
struct CommandInProcess<CommandType: Command>: Identifiable, Codable {
    /// Each command in process has an individual identifier.
    let id: UUID
    /// Original posting time for the command.
    let postedAt: Date
    /// The command being processed.
    let command: CommandType
    /// Source file that generated the command.
    let file: String
    /// Source line that generated the command.
    let line: UInt32

    init(command: CommandType, file: String, line: UInt32) {
        self.id = UUID()
        self.postedAt = Date()
        self.command = command
        
        // conditional debug storage -- this will save transmission size
        #if DEBUG
        self.file = file
        self.line = line
        #else
        self.file = ""
        self.line = 0
        #endif
    }
}
