import Foundation
import Observation

/// Submit individual commands for asynchronous processing.
///
/// Individual ``Command`` instances are submitted, and then dispatched to zero or more ``CommandHandler``
/// instances asynchronously, allowing highly parallel processing.
///
/// This means that the order you call ``handle(_:_:)``  does not matter when you have multiple handlers for a ``Command``.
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

    /// Keep track of all handlers in case a caller discards a result from ``handle``.
    private var keepAlive: [any CommandHandler] = []

    /// Install an asynchronous block to handle a specific command.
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
    ///     - forType: the `.Self` for a given command struct hooks ``Command`` to ``CommandHandler``
    ///     - closure: an asynchronous closure where you provide command handling logic
    @discardableResult
    public func handle<CommandType: Command>(_ forType: CommandType.Type, _ closure: @escaping (_: CommandType) async -> Void) -> any CommandHandler {
        let handler: ActiveCommandHandler<CommandType> = .init(closure, cancel)

        // a little parallel safety protecting the handler keep alive buffer
        keepAliveLock.withLock {
            keepAlive.append(handler)
        }

        return handler
    }

    /// Post a new command to process, allowing all handlers a chance to act.
    ///
    /// Posting a command is one way from the caller and returns immediately. The actual command
    /// handling execution is asynchonously handled by each ``CommandHandler`` that has been installled
    /// via ``handle(_:_:)``.
    ///
    /// Undo support works via a `command` and a paired reversing `undoCommand`.  This integrates with the
    /// Foundation supplied `UndoManager` via the ``undoManager`` property -- which you need to set
    /// in order for undo support to work.
    ///
    /// - Parameters:
    ///     - command: the data to drive a single unit of work
    ///     - undoCommand: the data to reverse the work done by `command`
    public func post(_ command: any Command, undoCommand: Command? = nil) {
        Task {
            await self.wrapUndo(.init(doCommand: command, undoCommand: undoCommand))
        }
    }

    /// Async version of ``post(_:undoCommand:)-9sq0n``.
    public func post(_ command: any Command, undoCommand: Command? = nil) async {
        await wrapUndo(.init(doCommand: command, undoCommand: undoCommand))
    }

    /// Await all pending commands to finish processing, remove all handlers, and stop.
    ///
    /// Once called, this ``CommandProcessor`` is in a completely reset state and will not process commands
    /// again unless you make subsequent calls to ``handle(_:_:)``
    public func drainStop() async {
        // snapshot, we'll be mutating
        for handler in keepAlive.map({ $0 }) {
            await handler.drainStop()
        }
    }

    /// Snapshot the list of handlers for a command.
    ///
    /// - Parameters:
    ///     - command: seach for handlers of this command
    ///
    /// - Returns: A snapshot list of handlers ready to process `command`.
    public func handlersFor(_ command: Command) -> [any CommandHandler] {
        // make a filtered copy inside a lock
        return keepAliveLock.withLock {
            self.keepAlive.filter { $0.handles(command) }
        }
    }

    /// Queue up the command to its handlers.
    private func enqueue(_ command: Command) async {
        for handler in handlersFor(command) {
            await handler.enqueue(command)
        }
        enqueueCount += 1
    }

    /// Enqueue a single command, handing it off to each installed handler queue.
    ///
    /// This does not return until the ``Command`` is submitted to each potential ``CommandHandler``.
    private func wrapUndo(_ command: UndoableCommand) async {
        // undo in a group so we get a nice atomic undo
        DispatchQueue.main.sync {
            undoManager?.beginUndoGrouping()
        }
        defer {
            DispatchQueue.main.sync {
                undoManager?.endUndoGrouping()
            }
        }
        // here is actual undo
        if let undoCommand = command.undoCommand {
            DispatchQueue.main.sync {
                undoManager?.registerUndo(withTarget: self) { commandProcessor in
                    // this is the 'redo' which re-runs the original command
                    commandProcessor.undoManager?.registerUndo(withTarget: commandProcessor) { commandProcessor in
                        Task {
                            await commandProcessor.enqueue(command.doCommand)
                        }
                    }
                    // queue up undo processing
                    Task {
                        await commandProcessor.enqueue(undoCommand)
                    }
                }
            }
        }
        // queue up the initial 'do'
        await enqueue(command.doCommand)
    }

    /// Cancel a handler, called back from ``CommandHandler.cancel``.
    private func cancel(_ handler: any CommandHandler) {
        // multiple actors are coming back here, let's lock
        keepAliveLock.withLock {
            keepAlive.removeAll { $0.id == handler.id }
        }
    }
}
