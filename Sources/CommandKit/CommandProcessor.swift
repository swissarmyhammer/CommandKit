import AsyncAlgorithms
import Foundation
import Observation
import os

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
    /// Logger for debugging
    let logger: Logger
    let tag = String.randomEmoji()

    init(name: String = "main") {
        logger = Logger(subsystem: Bundle.main.bundleIdentifier!, category: "CommandProcessor \(name)")
    }

    /// The main command processor, a singleton for convenient use in SwiftUI and RealityKit.
    public static let main = CommandProcessor()

    /// Connect to a Foundation UndoManager to enable undo support.
    ///
    /// When `nil`, undo is disabled. You can use this to temporatily switch off undo support for
    /// batch processing.
    public var undoManager: UndoManager?

    /// Protect ``keepAlive`` mutations.
    private let keepAliveLock = NSLock()

    /// Keep track of all handler channels.
    private var keepAlive: [ObjectIdentifier: [EnqueuesCommands]] = [:]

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
    public func handle<CommandType: Command>(
        _ forType: CommandType.Type,
        file: String = #file,
        line: UInt32 = #line
    ) -> CommandHandler<CommandType> {
        let location = SourceLocation(file: file, line: line)
        logger.info("\(self.tag) handle \(forType) from \(location)")
        let handler = CommandHandler<CommandType>(location)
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

    /// Queue up the command to its handlers.
    private func enqueue<CommandType: Command>(_ inProcess: CommandInProcess<CommandType>, _ commandToRun: any Command) async {
        let handlersFor = keepAliveLock.withLock {
            (self.keepAlive[commandToRun.typeId] ?? []).compactMap { $0 }
        }
        let runName = "\(commandToRun)"
        if inProcess.command is UnloggedCommand {
        } else {
            logger.trace("\(self.tag) enqueue \(runName) from \(inProcess.commandSource) to \(handlersFor.count, align: .right(columns: 4)) handlers")
        }
        for handler in handlersFor {
            await handler.enqueue(.process(command: commandToRun, source: inProcess.commandSource))
        }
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
                                // carry along the same debugging information
                                await commandProcessor.enqueue(inProcess, redoCommand)
                            }
                        }
                    }
                    // queue up undo processing
                    Task {
                        // carry along the same debugging information
                        await commandProcessor.enqueue(inProcess, undoCommand)
                    }
                }
                undoManager?.endUndoGrouping()
            }
        }
        // queue up the initial 'do'
        await enqueue(inProcess, inProcess.command)
    }

    /// Finish off every registered handler.
    ///
    /// When this is complete, all handlers will be removed.
    ///
    /// You can install new handlers with ``handle(_:)``.
    public func finish() async {
        for handlers in keepAlive.values {
            for handler in handlers {
                await handler.enqueue(.finish)
            }
        }
        keepAlive.removeAll()
    }
}
