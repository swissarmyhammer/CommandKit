import AsyncAlgorithms
import Foundation
import Observation

/// Submit individual commands for asynchronous processing.
///
/// Individual ``Command`` instances are submitted, and then dispatched to zero or more ``CommandHandler``
/// instances asynchronously, allowing highly parallel processing.
///
/// This means that the order you call ``handle(_:)``  does not matter when you have multiple handlers for a ``Command``.
///
///
@Observable
public class CommandProcessor {
    /// The main command processor, a singleton for convenient use in SwiftUI and RealityKit.
    public static let main = CommandProcessor()

    /// This counter is used for unit tests.
    internal var enqueueCount = 0

    /// Connect to a Foundation UndoManager to enable undo support.
    ///
    /// When `nil`, undo is disabled. You can use this to temporatily switch off undo support for
    /// batch processing.
    public var undoManager: UndoManager?

    /// Protect ``keepAlive`` mutations.
    private let keepAliveLock = NSLock()

    /// Keep track of all handler channels.
    private var keepAlive: [ObjectIdentifier: [Any]] = [:]

    /// Create a new command handling channel that you should end with `sink`.
    ///
    /// This returns immediately. Hang on to the return value if you with to cancel this command in the future.
    ///
    /// You can call `handle` in any order, each resulting ``CommandHandler`` is an independent actor and asynchronous.
    /// For any given call to `handle`, the resulting ``CommandHandler`` is a sequential actor, meaning it will process the commands
    /// in the order that they are supplied with ``post(_:undoCommand:)-9sq0n``.
    ///
    /// So a given command will run:
    /// - parallel across handlers
    /// - serial for a given handler
    ///
    /// - Parameters:
    ///     - forType: the `.Self` for a given command that will be in this channel
    ///
    /// - Returns: a channel of ``Command`` instances.
    @discardableResult
    public func handle<CommandType: Command>(_ forType: CommandType.Type) -> CommandHandler<CommandType> {
        let handler = CommandHandler<CommandType>()
        // a little parallel safety protecting the handler keep alive buffer
        keepAliveLock.withLock {
            var handlers = self.keepAlive[CommandType.typeId] ?? []
            handlers.append(handler)
            // this is registering the channel for multicast on post
            keepAlive[CommandType.typeId] = handlers
        }
        return handler
    }

    /// Post a new command to process, allowing all handlers a chance to act.
    ///
    /// Posting a command is one way from the caller and returns immediately. The actual command
    /// handling execution is asynchonously handled by each ``CommandHandler`` that has been installled
    /// via ``handle(_:)``.
    ///
    /// Undo support works via a `command` and a paired reversing `undoCommand`.  This integrates with the
    /// Foundation supplied `UndoManager` via the ``undoManager`` property -- which you need to set
    /// in order for undo support to work.
    ///
    /// - Parameters:
    ///     - command: the data to drive a single unit of work
    ///     - undoCommand: the data to reverse the work done by `command`
    public func post<CommandType: Command>(_ command: CommandType, file: String = #file, line: UInt32 = #line) {
        Task {
            await self.wrapUndo(.init(command: command, file: file, line: line))
        }
    }

    /// Async version of ``post(_:undoCommand:)-9sq0n``.
    ///
    /// This will return after the `command` is actually enqueued.
    public func post<CommandType: Command>(_ command: CommandType, file: String = #file, line: UInt32 = #line) async {
        await wrapUndo(.init(command: command, file: file, line: line))
    }

    /// Snapshot the list of handlers for a command.
    ///
    /// - Parameters:
    ///     - command: seach for handlers of this command
    ///
    /// - Returns: A snapshot list of handlers ready to process `command`.
    public func handlersFor<CommandType: Command>(_ command: CommandType) -> [CommandHandler<CommandType>] {
        // make a filtered copy inside a lock
        return keepAliveLock.withLock {
            (self.keepAlive[CommandType.typeId] ?? []).compactMap { $0 as? CommandHandler<CommandType> }
        }
    }

    /// Queue up the command to its handlers.
    private func enqueue<CommandType: Command>(_ command: CommandType) async {
        for handler in handlersFor(command) {
            await handler.enqueue(command)
        }
        enqueueCount += 1
    }

    /// Enqueue a single command, handing it off to each installed handler queue.
    ///
    /// This does not return until the ``Command`` is submitted to each potential ``CommandHandler``.
    private func wrapUndo<CommandType: Command>(_ inProcess: CommandInProcess<CommandType>) async {
       // here is actual undo
        if let undoCommand = (inProcess.command as? UndoableCommand)?.undoCommand {
            DispatchQueue.main.sync {
                // undo in a group so we get a nice atomic undo
                undoManager?.beginUndoGrouping()
                undoManager?.registerUndo(withTarget: self) { commandProcessor in
                    // this is the 'redo' which re-runs the original command
                    if let redoCommand = (undoCommand as? UndoableCommand)?.undoCommand {
                        commandProcessor.undoManager?.registerUndo(withTarget: commandProcessor) { commandProcessor in
                            Task {
                                await commandProcessor.enqueue(redoCommand)
                            }
                        }
                    }
                    // queue up undo processing
                    Task {
                        await commandProcessor.enqueue(undoCommand)
                    }
                }
                undoManager?.endUndoGrouping()
            }
        }
        // queue up the initial 'do'
        await enqueue(inProcess.command)
    }
}
