import Foundation
import Tagged

/// The header includes metadata about the command being processed.
///
/// This is useful for debugging as well as multiprocess use cases.
public struct CommandHeader: Codable, Sendable {
    /// Original posting time for the command.
    public let postedAt: Date
    /// Source origin.
    public let commandSource: SourceLocation
    /// The first command processor that had the command posted.
    public let postedToCommandProcessorID: CommandProcessor.ID
    /// Just execute this command without registering undo logic.
    public let disableUndo: Bool

    public init(postedTo: CommandProcessor.ID, file: String = #fileID, line: UInt32 = #line, disableUndo: Bool = false) {
        postedToCommandProcessorID = postedTo
        postedAt = Date()
        // source locations only travel in debug builds, saving transmission size
        #if DEBUG
            commandSource = .init(file: file, line: line)
        #else
            commandSource = .init(file: "", line: 0)
        #endif
        self.disableUndo = disableUndo
    }
}
