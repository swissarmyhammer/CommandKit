/// Adopt this protocol to provide a command with an undo ability.
///
/// Learn more about undo in `Docs/undo.md`.
public protocol UndoableCommand: Command {
    /// A command that reverses or undoes the original command.
    ///
    /// This is built from the same stored data as the 'original' command as a property
    /// so that you include all the needed data up front -- that way you don't accidentally
    /// leak in extra runtime state.
    var undoCommand: any Command { get }
}
