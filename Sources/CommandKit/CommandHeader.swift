import Foundation

/// The header includes metadata about the command being processed.
///
/// This is useful for debugging as well as multiprocess use cases.
public struct CommandHeader: Codable {
    /// Original posting time for the command.
    public let postedAt: Date
    /// Source origin.
    public let commandSource: SourceLocation
    /// The first command processor that had the command posted.
    public let postedToCommandProcessorID: CommandProcessor.ID
    /// Just execute this command without registering undo logic.
    public let disableUndo: Bool

    init(postedTo: CommandProcessor.ID, file: String = #file, line: UInt32 = #line, disableUndo: Bool = false) {
        postedToCommandProcessorID = postedTo
        postedAt = Date()
        // conditional debug storage -- this will save transmission size
        #if DEBUG
            commandSource = .init(file: file, line: line)
        #else
            commandSource = .init(file: "", line: 0)
        #endif
        self.disableUndo = disableUndo
    }
}
