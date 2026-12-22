import Foundation

@MainActor
public extension Command {
    /// Post to the main command processor.
    ///
    /// Posting returns immediately; the command is processed in order with every other posted command.
    func post(file: String = #fileID, line: UInt32 = #line, disableUndo: Bool = false) {
        CommandProcessor.main.post(self, disableUndo: disableUndo, file: file, line: line)
    }

    /// Invoke on the main command processor. `await` this for all handlers to process.
    func invoke(file: String = #fileID, line: UInt32 = #line, disableUndo: Bool = false) async {
        await CommandProcessor.main.invoke(self, disableUndo: disableUndo, file: file, line: line)
    }

    /// Post a command directly to a ``CommandProcessor``.
    func postTo(_ commandProcessor: CommandProcessor, file: String = #fileID, line: UInt32 = #line, disableUndo: Bool = false) {
        commandProcessor.post(self, disableUndo: disableUndo, file: file, line: line)
    }

    /// Invoke a command directly on a ``CommandProcessor``. `await` this for all handlers to process.
    func invokeOn(_ commandProcessor: CommandProcessor, file: String = #fileID, line: UInt32 = #line, disableUndo: Bool = false) async {
        await commandProcessor.invoke(self, disableUndo: disableUndo, file: file, line: line)
    }
}
