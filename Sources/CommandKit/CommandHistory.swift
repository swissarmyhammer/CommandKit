import Foundation
import Tagged

/// What a ``CommandProcessor`` can undo and redo, as data you can save with a document.
public struct CommandHistory: Codable, Equatable, Sendable {
    /// Errors we might encounter when restoring.
    public enum Errors: Error {
        /// There is nowhere to restore to: set ``CommandProcessor/undoManager`` first.
        case noUndoManager
        /// The saved command cannot be undone in this version of the app.
        case notUndoable(typeName: TypeNamed.TypeName)
    }

    /// One saved command.
    struct Step: Codable, Equatable {
        let typeName: TypeNamed.TypeName
        let data: Data

        init(_ command: some UndoableCommand, codec: TypeNamedCodec) throws {
            typeName = command.typeName
            data = try codec.encode(command)
        }

        func command(_ codec: TypeNamedCodec) throws -> any UndoableCommand {
            guard let command = try codec.decode(typeName: typeName, data: data) as? any UndoableCommand else {
                throw Errors.notUndoable(typeName: typeName)
            }
            return command
        }
    }

    /// Oldest first; the last is the next to undo.
    let done: [Step]
    /// The last is the next to redo.
    let undone: [Step]
}

/// The commands behind an `UndoManager`, which keeps its own closures to itself.
struct UndoSteps {
    /// Oldest first; the last is the next to undo.
    var done: [any UndoableCommand] = []
    /// The last is the next to redo.
    var undone: [any UndoableCommand] = []

    /// A new command makes a new future, so there is nothing left to redo.
    mutating func did(_ command: any UndoableCommand, limit: Int) {
        undone.removeAll()
        done.append(command)
        if limit > 0 { done.removeFirst(max(0, done.count - limit)) }
    }

    /// The latest step was undone or redone. It moves across, if it can come back.
    mutating func reversed(isUndo: Bool, canReturn: Bool) {
        let step = isUndo ? done.popLast() : undone.popLast()
        guard canReturn, let step else { return }
        if isUndo { undone.append(step) } else { done.append(step) }
    }
}
