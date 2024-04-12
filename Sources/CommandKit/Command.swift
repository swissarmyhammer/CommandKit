
import Foundation

/// Adopt this protocol to define a single unit of work, described as a message.
///
///
/// A ``Command`` is `Codable` and `Sendable` -- commands are inteded to be sent
/// between different machines and devices to allow remote invocation and synchronization of state.
public protocol Command: Codable, Sendable {
}

extension Command {
    static var oid: ObjectIdentifier {
        get { return ObjectIdentifier(self) }
    }
}

/// Combines a command and its reverse that will undo it.
public struct UndoableCommand {
    let doCommand: Command
    let undoCommand: Command?
}
