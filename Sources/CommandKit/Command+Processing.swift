import Foundation

extension Command {
    /// Post a command directly to a ``CommandProcessor``
    public func postTo(
        _ commandProcessor: CommandProcessor,
        file: String = #file,
        line: UInt32 = #line,
        disableUndo: Bool = false
    ) {
        commandProcessor.post(self, disableUndo: disableUndo, file: file, line: line)
    }

    /// Invoke a command directly to a  ``CommandProcessor``. `await` this for all handlers to process.
    public func invokeOn(
        _ commandProcessor: CommandProcessor,
        file: String = #file,
        line: UInt32 = #line,
        disableUndo: Bool = false
    ) async {
        await commandProcessor.post(self, disableUndo: disableUndo, file: file, line: line)
    }

    /// Post to the main command processor.
    ///
    /// Posting a command returns immediately. The command is processed asynchronously on a
    /// background `Task` and calling code is not blocked.
    public func post(
        file: String = #file,
        line: UInt32 = #line,
        disableUndo: Bool = false
    ) {
        CommandProcessor.main.post(self, disableUndo: disableUndo, file: file, line: line)
    }

    /// Invoke a command on the main command processor. `await` this for all handlers to process.
    public func invoke(
        file: String = #file,
        line: UInt32 = #line,
        disableUndo: Bool = false
    ) async {
        await CommandProcessor.main.post(self, disableUndo: disableUndo, file: file, line: line)
    }
}
